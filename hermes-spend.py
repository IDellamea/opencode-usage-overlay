#!/usr/bin/env python3
"""Agregado read-only del gasto de Hermes de hoy (tokens/costo) y de los
perfiles con actividad reciente (para mostrar los agentes activos).

Lo invoca overlay.ps1 cada ~60 s con el Python de Hermes. Abre cada state.db
(raiz y profiles/*/state.db) en modo read-only (URI mode=ro) con timeout corto,
solo lee columnas numericas/fechas de la tabla `sessions` y devuelve UNA linea
JSON por stdout. No escribe en ninguna base, no abre mensajes ni prompts.

Criterio de "hoy" (documentado tambien en README.md):
  - sesiones con `coalesce(last_activity_at, started_at) >= medianoche local`
  - `archived = 0` (se excluyen los segmentos archivados por compresion)
  - NO se descartan las sesiones `hidden = 1`: son consumo real (p. ej. el chat
    del bot orquestador esta oculto en la lista pero gasta tokens)
  - tokens = input_tokens + output_tokens + reasoning_tokens
    (cache_read_tokens se informa aparte, sin sumar)
  - costo_estimado = sum(estimated_cost_usd); actual = sum(actual_cost_usd)
    (dato interno: el widget NO lo muestra en pantalla)
  - "profiles" = cantidad de bases de perfil con al menos una sesion contada

Agentes activos ("active"):
  - perfiles cuyo `MAX(coalesce(last_activity_at, started_at))` cae dentro de
    la ventana de ACTIVEWIN_S segundos (150 s por defecto, ajustable con
    --active-window=<seg>), ordenados del mas reciente al mas viejo
  - slug = nombre del directorio del perfil; la base raiz se informa 'default'
  - incluye sesiones hidden (el chat del orquestador esta oculto y trabaja)

Uso:  <python> hermes-spend.py [--home=<dir hermes>] [--active-window=<seg>]
Salida: {"ok": true, "day": "YYYY-MM-DD", "since": <epoch>, "tokens": N,
         "cacheRead": N, "costUsd": F, "actualCostUsd": F, "sessions": N,
         "profiles": N, "dbFiles": N, "activeWindowS": 150,
         "active": ["perfil", ...]}  (o {"ok": false, "error": "..."})

Modo validacion rapida (lo usa overlay.ps1 solo cuando cambia el mtime de un
candidato a activo; no agrega el gasto del dia):
  <python> hermes-spend.py --crew-activity [--only=slug1,slug2,...]
Salida: {"ok": true, "activeWindowS": 150, "lastActivity": {"perfil": <epoch|null>, ...},
         "lastDesc": {"perfil": "..."}, "leases": {"perfil": {"since": <epoch>,
         "until": <epoch>} | null}, "workSince": <epoch|null>,
         "workUntil": <epoch|null>, "models": {"perfil": "modelo"}, "errors": N}
  "models" = sessions.model de la sesion mas reciente del perfil (archived=0,
  solo texto ASCII imprimible, max 80 chars); lo usa el widget para mostrar los
  modelos realmente en uso de la tripulacion activa.

Modo modelos de la ultima hora (fallback cuando no hay tripulantes activos en
la ventana de 150 s; overlay.ps1 lo lanza en segundo plano cada ~60 s):
  <python> hermes-spend.py --crew-models [--active-window=3600] [--only=slug1,...]
Salida: {"ok": true, "window": 3600, "models": {"perfil": {"model": "modelo",
         "last": <epoch>}}, "errors": N}
  Solo la ultima sesion con modelo no vacio y coalesce(last_activity_at,
  started_at) dentro de la ventana (archived=0, incluye hidden); read-only.
  "lastActivity" = MAX(coalesce(last_activity_at, started_at)) por perfil
  (archived=0, incluye hidden), solo lectura. El widget compara ese epoch
  contra la ventana activa: un toque de mantenimiento en state.db no cambia
  last_activity_at, un turno real si.
  "lastDesc" = last_activity_description de la sesion mas reciente del perfil
  (solo texto de estado del turno; vacio si no hay).
  "leases" = de session_turn_leases del perfil: since=MIN(acquired_at),
  until=MAX(expires_at) de los leases VIGENTES (expires_at > ahora) o null.
  "workSince"/"workUntil" = min(since)/max(until) entre los perfiles
  consultados: base de la leyenda "Trabajo durante X" del widget (oculta si
  no hay lease vigente).

El Hermes home es %LOCALAPPDATA%\\hermes (no se usa HERMES_HOME: el widget
agrega TODOS los perfiles, no solo el activo). --home solo sirve para pruebas.
"""
import datetime
import json
import os
import sqlite3
import sys
import time

TIMEOUT_S = 0.5
ACTIVE_WIN_S = 150

SQL = (
    "SELECT COUNT(*), "
    "COALESCE(SUM(COALESCE(input_tokens,0) + COALESCE(output_tokens,0) + COALESCE(reasoning_tokens,0)), 0), "
    "COALESCE(SUM(COALESCE(cache_read_tokens,0)), 0), "
    "COALESCE(SUM(COALESCE(estimated_cost_usd,0)), 0), "
    "COALESCE(SUM(COALESCE(actual_cost_usd,0)), 0) "
    "FROM sessions "
    "WHERE COALESCE(last_activity_at, started_at) >= ? AND COALESCE(archived, 0) = 0"
)

SQL_ACTIVE = (
    "SELECT MAX(COALESCE(last_activity_at, started_at)) FROM sessions "
    "WHERE COALESCE(last_activity_at, started_at) >= ? AND COALESCE(archived, 0) = 0 "
    "AND COALESCE(hidden, 0) IN (0, 1)"
)

SQL_LAST = (
    "SELECT MAX(COALESCE(last_activity_at, started_at)) FROM sessions "
    "WHERE COALESCE(archived, 0) = 0"
)

SQL_DESC = (
    "SELECT last_activity_description FROM sessions "
    "WHERE COALESCE(archived, 0) = 0 "
    "ORDER BY COALESCE(last_activity_at, started_at) DESC LIMIT 1"
)

SQL_LEASES = (
    "SELECT MIN(acquired_at), MAX(expires_at) FROM session_turn_leases "
    "WHERE expires_at > ?"
)

SQL_MODEL = (
    "SELECT model FROM sessions "
    "WHERE COALESCE(archived, 0) = 0 AND TRIM(COALESCE(model, '')) <> '' "
    "ORDER BY COALESCE(last_activity_at, started_at) DESC LIMIT 1"
)

SQL_MODEL_WIN = (
    "SELECT model, COALESCE(last_activity_at, started_at) FROM sessions "
    "WHERE COALESCE(archived, 0) = 0 AND TRIM(COALESCE(model, '')) <> '' "
    "AND COALESCE(last_activity_at, started_at) >= ? "
    "ORDER BY COALESCE(last_activity_at, started_at) DESC LIMIT 1"
)


def clean_model(value):
    """Texto de modelo seguro para mostrar: ASCII imprimible, sin controles, <= 80."""
    if not value:
        return ""
    txt = "".join(ch for ch in str(value) if 32 <= ord(ch) < 127)
    return txt.strip()[:80]


def hermes_home():
    for arg in sys.argv[1:]:
        if arg.startswith("--home="):
            return arg.split("=", 1)[1]
    local = os.environ.get("LOCALAPPDATA") or os.path.expanduser("~")
    return os.path.join(local, "hermes")


def active_window():
    win = ACTIVE_WIN_S
    for arg in sys.argv[1:]:
        if arg.startswith("--active-window="):
            try:
                win = int(arg.split("=", 1)[1])
            except ValueError:
                win = ACTIVE_WIN_S
    if win < 15:
        win = 15
    if win > 3600:
        win = 3600
    return win


def db_entries(home):
    """Devuelve [(slug, ruta)]; la base raiz se informa como 'default'."""
    out = []
    root = os.path.join(home, "state.db")
    if os.path.isfile(root):
        out.append(("default", root))
    pdir = os.path.join(home, "profiles")
    try:
        names = sorted(os.listdir(pdir))
    except OSError:
        names = []
    for name in names:
        db = os.path.join(pdir, name, "state.db")
        if os.path.isfile(db):
            out.append((name, db))
    return out


def ro_uri(path):
    p = path.replace("\\", "/")
    if not p.startswith("/"):
        p = "/" + p
    return "file:" + p + "?mode=ro&immutable=0"


def since_local_midnight():
    now = datetime.datetime.now()
    midnight = datetime.datetime.combine(now.date(), datetime.time.min)
    return midnight.timestamp()


def only_slugs():
    for arg in sys.argv[1:]:
        if arg.startswith("--only="):
            raw = arg.split("=", 1)[1]
            return [s.strip() for s in raw.split(",") if s.strip()]
    return None


def main_crew_activity(home):
    """Validacion read-only y rapida: ultima actividad por perfil (sin sumar gasto)."""
    only = only_slugs()
    entries = db_entries(home)
    if only is not None:
        wanted = set(only)
        entries = [(slug, db) for slug, db in entries if slug in wanted]
    win = active_window()
    now = time.time()
    last_activity = {}
    last_desc = {}
    leases = {}
    models = {}
    errors = 0
    work_since = None
    work_until = None
    for slug, db in entries:
        conn = None
        try:
            conn = sqlite3.connect(ro_uri(db), uri=True, timeout=TIMEOUT_S)
            row = conn.execute(SQL_LAST).fetchone()
            last_activity[slug] = float(row[0]) if row and row[0] is not None else None
            drow = conn.execute(SQL_DESC).fetchone()
            last_desc[slug] = (str(drow[0]) if drow and drow[0] else "")[:200]
            try:
                mrow = conn.execute(SQL_MODEL).fetchone()
                if mrow and mrow[0]:
                    models[slug] = clean_model(mrow[0])
            except Exception:
                pass
            lrow = None
            try:
                lrow = conn.execute(SQL_LEASES, (now,)).fetchone()
            except Exception:
                lrow = None
            lease = None
            if lrow and lrow[0] is not None and lrow[1] is not None:
                lease = {"since": float(lrow[0]), "until": float(lrow[1])}
                if work_since is None or lease["since"] < work_since:
                    work_since = lease["since"]
                if work_until is None or lease["until"] > work_until:
                    work_until = lease["until"]
            leases[slug] = lease
        except Exception:
            errors += 1
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass
    ok = len(entries) > 0 and errors < len(entries)
    out = {
        "ok": bool(ok),
        "activeWindowS": int(win),
        "lastActivity": last_activity,
        "lastDesc": last_desc,
        "leases": leases,
        "workSince": work_since,
        "workUntil": work_until,
        "models": models,
        "errors": int(errors),
    }
    if not ok:
        out["error"] = "sin bases legibles" if not entries else "ninguna base respondio"
    sys.stdout.write(json.dumps(out, separators=(",", ":")) + "\n")


def main_crew_models(home):
    """Modelo de la ultima sesion con modelo por perfil dentro de la ventana (read-only)."""
    only = only_slugs()
    entries = db_entries(home)
    if only is not None:
        wanted = set(only)
        entries = [(slug, db) for slug, db in entries if slug in wanted]
    win = active_window()
    cutoff = time.time() - win
    models = {}
    errors = 0
    for slug, db in entries:
        conn = None
        try:
            conn = sqlite3.connect(ro_uri(db), uri=True, timeout=TIMEOUT_S)
            row = conn.execute(SQL_MODEL_WIN, (cutoff,)).fetchone()
            if row and row[0] and row[1] is not None:
                models[slug] = {"model": clean_model(row[0]), "last": float(row[1])}
        except Exception:
            errors += 1
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass
    ok = len(entries) > 0 and errors < len(entries)
    out = {"ok": bool(ok), "window": int(win), "models": models, "errors": int(errors)}
    if not ok:
        out["error"] = "sin bases legibles" if not entries else "ninguna base respondio"
    sys.stdout.write(json.dumps(out, separators=(",", ":")) + "\n")


def main():
    home = hermes_home()
    since = since_local_midnight()
    win = active_window()
    active_since = time.time() - win
    entries = db_entries(home)
    dbs = [p for _, p in entries]
    tokens = 0
    cache_read = 0
    cost = 0.0
    actual = 0.0
    sessions = 0
    profiles = 0
    errors = 0
    active = []
    for slug, db in entries:
        conn = None
        try:
            conn = sqlite3.connect(ro_uri(db), uri=True, timeout=TIMEOUT_S)
            row = conn.execute(SQL, (since,)).fetchone()
            n = int(row[0] or 0)
            if n > 0:
                profiles += 1
                sessions += n
                tokens += int(row[1] or 0)
                cache_read += int(row[2] or 0)
                cost += float(row[3] or 0.0)
                actual += float(row[4] or 0.0)
            arow = conn.execute(SQL_ACTIVE, (active_since,)).fetchone()
            last = float(arow[0]) if arow and arow[0] is not None else None
            if last is not None and last >= active_since:
                active.append((last, slug))
        except Exception:
            errors += 1
        finally:
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass
    active.sort(key=lambda item: item[0], reverse=True)
    active_names = []
    seen = set()
    for _, slug in active:
        if slug not in seen:
            seen.add(slug)
            active_names.append(slug)
    ok = len(dbs) > 0 and (profiles > 0 or errors < len(dbs))
    today = datetime.date.today().isoformat()
    out = {
        "ok": bool(ok),
        "day": today,
        "since": int(since),
        "tokens": int(tokens),
        "cacheRead": int(cache_read),
        "costUsd": round(cost, 6),
        "actualCostUsd": round(actual, 6),
        "sessions": int(sessions),
        "profiles": int(profiles),
        "dbFiles": len(dbs),
        "errors": int(errors),
        "activeWindowS": int(win),
        "active": active_names,
    }
    if not ok:
        out["error"] = "sin bases legibles" if not dbs else "ninguna base respondio"
    sys.stdout.write(json.dumps(out, separators=(",", ":")) + "\n")


if __name__ == "__main__":
    try:
        if "--crew-activity" in sys.argv[1:]:
            main_crew_activity(hermes_home())
        elif "--crew-models" in sys.argv[1:]:
            main_crew_models(hermes_home())
        else:
            main()
    except Exception as exc:  # nunca tirar stacktrace a la salida del widget
        sys.stdout.write(json.dumps({"ok": False, "error": str(exc)[:200]}) + "\n")
