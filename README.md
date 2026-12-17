# OpenCode Usage Overlay

Widget flotante, siempre encima, con el uso de OpenCode en tiempo real y el tema
**BITÁCORA** (bitácora de a bordo): encabezado con emblema del sombrero de paja,
pill de estado (`¡al abordaje!` / `en guardia`), `Sesión`/`Hoy`, `PLAN GO` y la
sección `TRIPULACIÓN` con chips de los perfiles de Hermes activos (miniatura
circular + alias).

![Vista del widget](preview.png)

```
[emblema] BITÁCORA                          ● ¡al abordaje!
opencode/deepseek-v4.1-flash-free
Sesión                    472.2 k              $0.00
Hoy                       456.4 k              $0.00
──────────────────────────────────────────────────────
PLAN GO
5 h     ▓▓▓░░░░░░░░  42%   ↻ 14:36
Semana  ▓▓▓▓▓░░░░░░  68%   ↻ sáb
Mes     ▓▓▓▓▓▓▓▓▓░░  91%   ↻ 25/11
──────────────────────────────────────────────────────
TRIPULACIÓN                    Hermes hoy 8.41 M tok
(◉ luffy) (◉ zoro) (◉ robin)
2 pasos hoy · caché 1.2 k
```

Sin dependencias externas: es WPF sobre Windows PowerShell 5.1 (viene con Windows 10/11).

## Requisitos

- Windows 10/11 con Windows PowerShell 5.1.
- OpenCode instalado y con sesión iniciada (app de escritorio o CLI/TUI).
- El widget se conecta al servidor local de OpenCode y lee las credenciales
  desde la configuración local de OpenCode; no necesita que configures claves
  en este proyecto.

## Descargar e iniciar

Descargá el repositorio (botón **Code → Download ZIP**) o clonalo:

```powershell
git clone https://github.com/nicoovejero-coder/opencode-usage-overlay.git
cd opencode-usage-overlay
```

Después, doble clic en **`start-overlay.vbs`** (no abre consola). Si ya hay una
instancia corriendo, la muestra/expande en vez de abrir otra.

También podés lanzarlo desde una terminal:

```powershell
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File overlay.ps1
```

### Seguir a OpenCode automáticamente

`watch-opencode.vbs` arranca el widget en modo vigilante: **aparece cuando hay un
cliente de OpenCode abierto y se oculta cuando lo cerrás**. Detecta tanto la app
de escritorio (`OpenCode.exe`) como la TUI (`opencode`), e ignora el servicio de
fondo (`opencode serve --service`).

```powershell
# instalarlo en el inicio de Windows (una sola vez)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File autostart.ps1

# probarlo ahora
wscript.exe watch-opencode.vbs
```

Para probar el aspecto con datos falsos (sin conectarse a OpenCode):

```powershell
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File overlay.ps1 -Demo
```

## Controles

| Acción | Qué hace |
|---|---|
| Arrastrar | Mueve el widget (la posición se guarda) |
| Doble clic | Colapsa / expande (nunca se pierde) |
| Clic derecho | Menú: siempre visible, colapsar, ocultar a la bandeja, copiar resumen, salir |
| Icono en la bandeja | Doble clic muestra/oculta; menú con las mismas opciones |
| Hover | Tooltip con el desglose de la sesión; en Sesión, Hoy y PLAN GO el tooltip explica de dónde sale cada dato |

Si lo ocultaste (menú → "Ocultar a la bandeja"), volvé a mostrarlo con doble clic
en el icono de la bandeja del sistema o abriendo `start-overlay.vbs`: el lanzador
detecta la instancia que ya está corriendo y le pide que se muestre (no abre una
segunda).

## De dónde salen los datos

| Dato | Fuente |
|---|---|
| Sesión activa (tokens/costo/modelo) | `GET /api/session?limit=3` del server local, cada 2 s |
| Hoy (tokens/costo/pasos) | `GET /api/experimental/session/stats?from=...&to=...&tools=none`, cada 15 s |
| Límites Go | `GET /api/experimental/usage/limits` del server local, cada 60 s (fuente preferida) |
| Actividad de Hermes (gateway, agentes) | `GET /api/status` del gateway local de Hermes (loopback, sin auth), cada 5 s; fallback `%LOCALAPPDATA%\hermes\gateway_state.json` |
| Gasto de Hermes hoy (tokens) y perfiles activos (fallback) | `hermes-spend.py` read-only sobre `%LOCALAPPDATA%\hermes\state.db` y `profiles\*\state.db`, cada 60 s |
| Nombres de la tripulación activa | Escaneo de `mtime` de `profiles\<slug>\state.db-wal` (y `state.db`) de los 7 perfiles de la tripulación dentro de `overlay.ps1` cada ~1 s, sin spawn; ante cambio de `mtime` se valida read-only contra `sessions` (`hermes-spend.py --crew-activity`); el `active` del helper queda de fallback |

`Sesión` y `Hoy` salen del **server local** de OpenCode. El uso que va por
API (por ejemplo Hermes con `OPENCODE_GO_API_KEY` directo contra `opencode.ai`)
no lo registra el server local y no aparece en esos dos renglones; los
tooltips de `Sesión`, `Hoy` y `PLAN GO` lo aclaran en la interfaz.

Los límites del plan Go se leen primero del **server local**
(`data.go.rolling/weekly/monthly`, sin key y sin salir a internet: el widget
convierte `resetsAt` de epoch ms a ISO internamente). Si ese endpoint no
devuelve datos (404, sin workspace o `data.go` null), la cadena sigue con la
credencial `opencode-go` activa de `/api/credential` → API de Go
(`https://opencode.ai/inference/go/v1/usage`), y después con la variable de
entorno `OPENCODE_GO_API_KEY` → API de Go. Si ninguna fuente responde, el
bloque PLAN GO lo muestra en el pie y en el tooltip: `Plan Go: consultando…`,
`este workspace no tiene plan Go`, `sin credencial` (solo en este caso sugiere
`/connect → OpenCode Go` o definir `OPENCODE_GO_API_KEY`), `credencial
rechazada`, `sin conexión con opencode.ai` o `endpoint local no disponible`.

La autenticación contra el server local usa la password de
`~/.config/opencode/service.json` (Basic auth `opencode:<password>`), leída en
tiempo de ejecución. El widget solo acepta como destino del header `Authorization`
una URL `http(s)` loopback (`127.0.0.1`, `localhost` o `[::1]`) con puerto
numérico y sin userinfo/path/query/fragment; cualquier otro valor se descarta
y queda el default `http://127.0.0.1:28894`.

Coste: 1 request local cada 2 s (~50 ms), el de hoy cada 15 s y el de límites
cada 60 s (~0.2 s). Solo se consulta `opencode.ai` si la fuente local no
devolvió límites y hay credencial `opencode-go` o `OPENCODE_GO_API_KEY`.

## Tema visual (BITÁCORA / TRIPULACIÓN)

El widget usa una paleta cálida oscura (fondo `#16110D` al 98 %, doble marco
dorado `#9C7A34` / `#33F2C14E` al 20 %, acentos ámbar `#F5B544`, verde `#34C98B`
y coral `#F0665C`) con ancho fijo de **332 px** y alto según contenido
(**288 px** con una fila de chips, **324 px** con dos).

- **Cabecera**: emblema vectorial del sombrero de paja/Jolly Roger (26 px) +
  rótulo `BITÁCORA`; a la derecha el pill de estado: `¡al abordaje!` (punto ámbar
  con pulso y glow) cuando trabaja OpenCode local o Hermes, `en guardia` (punto
  verde) en reposo, `límite` y `sin conexión` en rojo. La línea de abajo sigue
  siendo el modelo (`opencode/<modelo>`).
- **Sesión / Hoy** con tokens y costo, y **PLAN GO** con las 3 barras (verde
  <70 %, ámbar 70–89,9 %, coral ≥90 %), `%` y próximo reset. El pie muestra los
  pasos/caché del día o el estado de PLAN GO, y el costo estimado de Hermes sigue
  **sin mostrarse**.
- **TRIPULACIÓN**: a la izquierda el rótulo y a la derecha `Hermes hoy N M tok`
  (o `Hermes hoy sin datos`). Debajo, un chip por perfil activo con la
  **miniatura circular real de su avatar** (24 px, aro dorado fino) y su alias
  (`luffy`, `zoro`, `nami`, …; el slug completo va en el tooltip). Con más de 7
  activos se muestran 7 chips + `+N` y la fila hace wrap (máximo 2 filas); con 0
  activos se ve un chip tenue con el avatar genérico (Jolly Roger) + `sin
  actividad` + `en los últimos 150 s`; sin gateway, `Hermes sin gateway`.

### Avatares (`avatars/`)

- Son las **fotos reales de los perfiles de Hermes** de este equipo
  (`%LOCALAPPDATA%\hermes\profiles\<slug>\assets\avatar.png`, 256×256; para
  `default`, `%LOCALAPPDATA%\hermes\assets\avatar.png`), recortadas en círculo y
  reducidas a **PNG RGBA de 48×48** con un aro `#B98A2E` de 2 px horneado.
- El repo guarda las miniaturas en `avatars\<slug>.png` (12 archivos: 11 perfiles
  + `generico.png`, ~65 KB en total), **relativas a `overlay.ps1`**: el widget no
  lee `%LOCALAPPDATA%` ni internet en tiempo de ejecución.
- `generico.png` es el fallback (avatar Jolly Roger) para un slug desconocido
  (perfil nuevo) o si faltara el archivo de un perfil: el chip nunca queda vacío
  ni con la imagen rota.
- El alias visible al lado de la miniatura es el que identifica al agente; el
  tooltip de cada chip muestra `Hermes: <slug> activo en los últimos 150 s`.
- Uso local/privado: las imágenes son los avatares de los perfiles Hermes del
  usuario; no se descargan de terceros. El tema (BITÁCORA, tripulación, sombrero
  de paja) está inspirado en One Piece.

## Hermes: actividad y gasto de hoy

El bloque **TRIPULACIÓN** y el pill de estado muestran la actividad de **Hermes**
(si Hermes está instalado en el equipo; si no, la fila dice `Hermes hoy sin datos`
y el resto sigue igual). El pill muestra **`¡al abordaje!`** cuando hay actividad
en el server local de OpenCode **o** cuando el gateway de Hermes está ocupado o
tiene agentes activos; si no, `en guardia`.

### Actividad del gateway (agentes activos)

- Fuente preferida: `GET http://127.0.0.1:<puerto>/api/status` del gateway local
  de Hermes, sin autenticación, sin cookies y sin headers extra (solo loopback;
  el destino se valida con la misma regla loopback que `BaseUrl`).
- El puerto es dinámico: se descubre desde el PID de
  `%LOCALAPPDATA%\hermes\gateway_state.json` (`netstat -ano -p TCP` y, si no
  está, `Get-NetTCPConnection -State Listen -OwningProcess <pid>`), quedándonos
  solo con direcciones loopback (`127.0.0.1`, `::1`). Se prueba cada candidato
  con `/api/status` (timeout 500 ms, 200 + JSON con `gateway_running`) y el
  puerto elegido se cachea; se redescubre cada ~60 s o ante un fallo.
- Consulta cada ~5 s. `Hermes busy = gateway_busy -o active_agents > 0 -o
  active_sessions > 0`; el número que se muestra es `active_agents` del gateway.
- Fallback: si el HTTP no responde (o no hay puerto válido), se lee
  `gateway_state.json` solo si el PID del gateway sigue vivo y
  `gateway_state == "running"` (`active_agents` es entonces el número). Si
  tampoco hay archivo/PID vivo, Hermes queda offline y el tooltip muestra
  `Hermes: sin gateway` (el bloque TRIPULACIÓN muestra un chip tenue con el
  avatar genérico y `Hermes sin gateway`).
- Tooltip (fila TRIPULACIÓN, chips, pill de estado y widget): estado del gateway,
  agentes activos, sesiones activas, fuente y hora local de `gateway_updated_at`.

### Nombres de los agentes activos

Solo se muestran los **7 perfiles de la tripulación** (`luffy-orquestador`,
`zoro-dev`, `nami-producto`, `usopp-ux`, `franky-arquitecto`, `chopper-qa`,
`robin-control`); `arqui`, `godot`, `video` y `default` nunca aparecen.

Los **nombres** salen de un escaneo barato de metadatos que hace el propio
`overlay.ps1` cada ~1 s, **sin spawnear Python**: recorre los
`profiles\<slug>\state.db` y su `state.db-wal` de la tripulación (la lista se
cachea y se relee cada ~60 s). El `mtime` solo **dispara** la validación: cuando
`max(mtime(state.db-wal), mtime(state.db))` de un candidato cambia (o falta
validar), se consulta en **solo lectura** la tabla `sessions`
(`MAX(coalesce(last_activity_at, started_at))` vía
`hermes-spend.py --crew-activity --only=<candidatos>`) y el perfil se publica
únicamente si su `last_activity_at` cae dentro de la ventana de **150 s**,
ordenados del más reciente al más viejo. Así, las escrituras de mantenimiento
de Hermes (housekeeping horario, checkpoints del gateway) que tocan
`state.db`/`state.db-wal` sin un turno **no** marcan activo a nadie. La consulta
solo se lanza ante cambio de `mtime` (reintento acotado si falla; sin candidatos
nuevos no se spawnea nada) y la caché de validación expira sola a los 150 s. Al
acercarse la expiración (últimos 30 s de la ventana) se revalida como máximo
**una vez cada 30 s** —nunca en cada tick—, y solo si el perfil sigue dentro de
la ventana; si el `mtime` vuelve a cambiar (un turno real), se valida de
inmediato.
Un turno real actualiza `last_activity_at` y el `mtime`, por lo que el chip
aparece en **≤ 5 s**. La ventana se informa en `hermesActiveWindow` de
`overlay.state.json`.

`hermes-spend.py` sigue corriendo cada ~60 s para tokens/costo y su lista
`active` (la misma query `MAX(coalesce(last_activity_at, started_at))` de
`sessions`, con `--active-window=<seg>`: mínimo 15, máximo 3600) queda como
**fallback**: si el escaneo vivo no puede leer ningún perfil (sin carpeta
`profiles`, bases inaccesibles), los nombres vuelven a ser los del helper
(filtrados a la tripulación). Cuentan también las sesiones `hidden = 1` (el chat
del bot orquestador está oculto en la lista pero trabaja).

Cada perfil activo se muestra como un **chip** en `TRIPULACIÓN`: la miniatura
circular de su avatar (`avatars\<slug>.png`) y el alias corto (el slug sin el
sufijo desde el primer `-`: `luffy-orquestador` → `luffy`, `zoro-dev` → `zoro`,
`robin-control` → `robin`, `usopp-ux` → `usopp`), en el orden de la lista. Se
muestran hasta 7 chips; si hay más, el 8.º ítem es `+N` (con los alias ocultos en
su tooltip) y la fila hace wrap en una segunda línea. El tooltip de cada chip
lleva el slug completo (`Hermes: luffy-orquestador activo en los últimos 150 s`) y
el tooltip de la fila/pill lleva la **lista completa de slugs** y el umbral usado.
El texto `Hermes N: …` usa como número la **cantidad de nombres validados**
cuando hay nombres (nunca menos nombres que el número, y nunca `Hermes 0:` si
hay nombres); `hermesAgents` en `overlay.state.json` sigue siendo
`active_agents` del gateway. Si no hay nombres disponibles pero el gateway
informa agentes, queda el chip tenue `Hermes N activo(s)`. Para un perfil que
arranca un turno, el chip aparece en ≤ 5 s; sin actividad, desaparece a los
~150 s.

### Gasto de Hermes hoy

- `hermes-spend.py` (sin dependencias: solo stdlib de Python) se ejecuta cada
  ~60 s con el Python de Hermes (`%LOCALAPPDATA%\hermes\tools\python-*\python.exe`;
  si no está, `python` del PATH) en un proceso aparte que no bloquea la UI.
- Abre **solo lectura** (`file:...?mode=ro&immutable=0`, timeout 0.5 s) cada
  `state.db` de `%LOCALAPPDATA%\hermes` (raíz y `profiles\*\state.db`) y lee
  únicamente agregados numéricos de la tabla `sessions`; no escribe, no abre
  mensajes ni prompts.
- Criterio de **"hoy"**: sesiones con `coalesce(last_activity_at, started_at)`
  mayor o igual a la medianoche **local** del equipo y `archived = 0`. No se
  descartan las sesiones `hidden = 1` (son consumo real). `tokens = input +
  output + reasoning`; la caché leída se informa aparte en el tooltip, sin
  sumarse. `profiles` = cantidad de bases con al menos una sesión contada.
- Límites del criterio: es un corte por **sesión completa** (la tabla no tiene
  consumo por mensaje): una sesión que arrancó ayer y siguió hoy suma todos sus
  tokens a "hoy". No incluye el uso auxiliar (títulos/compresión) que solo está
  en `session_model_usage`. Como el helper corre cada 60 s, el número tiene
  hasta ~60 s de atraso.
- El costo estimado (`estimated_cost_usd`) se calcula y queda como dato interno
  en `overlay.state.json` (`hermesTodayCostUsd`), pero **no se muestra** en la
  interfaz. En la fila `TRIPULACIÓN` se ve `Hermes hoy 8.41 M tok` (y el texto
  plano equivalente queda en `hermesText` de `overlay.state.json`).
- Si el helper falla (no hay Python, falta el archivo, base bloqueada o salida
  inválida), no se muestra el gasto (`Hermes hoy sin datos`) y el widget sigue.
- No confundir con `hermes insights --days 1`: ese reporte mira **un solo
  perfil** (el activo), usa una ventana móvil de 24 h por `started_at`, suma la
  caché dentro del total y toma `session_model_usage`; el widget agrega **todos
  los perfiles**, corta en la medianoche local, excluye la caché del total y
  usa la tabla `sessions`.

## Privacidad y credenciales

- Este repositorio **no incluye** claves de API, contraseñas ni tokens.
- El widget **no escribe** credenciales en el repositorio ni en archivos de
  configuración: usa las credenciales que ya tiene OpenCode en tu equipo y las
  mantiene en memoria.
- La credencial `opencode-go` o la variable `OPENCODE_GO_API_KEY` se usan solo
  en memoria para consultar la API de Go: nunca se escriben a disco, ni a
  `overlay.settings.json`/`overlay.state.json`, ni se incluyen en mensajes de
  error; se descartan ante 401/403.
- Los archivos `overlay.settings.json` (posición/preferencias) y
  `overlay.state.json` (estado local) se crean solos al ejecutar el widget y
  están ignorados por Git; no forman parte de la descarga. El state incluye
  `goSource`/`goState` y el bloque `hermes*` (`hermesOnline`, `hermesBusy`,
  `hermesAgents`, `hermesSource`, `hermesActiveNames`, `hermesTodayTokens`,
  `hermesTodayCostUsd`, `hermesTodayProfiles`, …) para diagnóstico, sin
  credenciales ni contenido de conversaciones.
- El widget no envía datos a ningún servidor propio: solo consulta el servidor
  local de OpenCode y la API de límites de OpenCode. Las fuentes de Hermes son
  **locales**: `GET /api/status` de `127.0.0.1` (sin auth, sin cookies, sin
  token), `gateway_state.json` como fallback y los `state.db` en solo lectura.
  Nada de Hermes sale de la máquina.
- `hermes-spend.py` solo lee agregados numéricos y fechas de la tabla
  `sessions` (tokens, costo, actividad); **no** lee contenido de mensajes ni
  prompts, no ejecuta escrituras y no usa la red. El escaneo vivo de nombres
  consulta el `mtime` (metadato) de `state.db` y `state.db-wal` y, solo cuando
  ese `mtime` cambia (o una revalidación acotada cada 30 s en los últimos 30 s
  de la ventana), pide read-only a `hermes-spend.py` la fecha
  `last_activity_at` de `sessions` de ese perfil; no lee contenido de mensajes
  ni escribe nada.

## Inicio automático con Windows

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File autostart.ps1
```

Crea un acceso directo en `shell:startup` que lanza `watch-opencode.vbs` en modo
vigilante. Para quitarlo:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File autostart.ps1 -Remove
```

## Archivos

| Archivo | Para qué |
|---|---|
| `overlay.ps1` | La app |
| `avatars\` | Miniaturas circulares 48×48 (PNG RGBA) de los avatares reales de los perfiles Hermes + `generico.png` de fallback; las carga `overlay.ps1` desde su carpeta |
| `hermes-spend.py` | Helper read-only (Python stdlib) del gasto de Hermes de hoy y perfiles activos; lo invoca `overlay.ps1` cada ~60 s |
| `start-overlay.vbs` | Lanzador sin consola (muestra/expande si ya corre) |
| `watch-opencode.vbs` | Lanzador en modo vigilante (aparece con OpenCode) |
| `autostart.ps1` | Alta/baja del inicio automático |
| `overlay.settings.json` | Posición y preferencias (se crea solo, ignorado por Git) |
| `overlay.state.json` | Estado para depuración (se crea solo, ignorado por Git) |
| `preview.png` | Vista de ejemplo del widget |

## Problemas comunes

- **Queda en "sin conexión"**: OpenCode no está corriendo, falta
  `~/.config/opencode/service.json` o el puerto cambió. Al arrancar, el widget
  valida la URL loopback que informa el server (`opencode api get /api/info` si
  el CLI está en PATH, o `/api/info` por HTTP) y relee `service.json` como
  máximo cada 15 s. Si el CLI no está en PATH, el subtítulo lo indica y se usa
  el sondeo HTTP.
- **Los medidores Go quedan en "—"**: mirá el pie del widget y el tooltip de
  PLAN GO; ahí dice el motivo (`consultando`, `este workspace no tiene plan Go`,
  `sin credencial`, `credencial rechazada`, `sin conexión con opencode.ai` o
  `endpoint local no disponible`). El pedido de `/connect → OpenCode Go` solo
  aparece cuando no hay ninguna fuente; si la key vino por variable de entorno,
  nunca se sugiere `/connect`. El resto del widget sigue funcionando.
- **No aparece el icono de la bandeja**: ejecutá con `-NoTray` para descartar
  conflictos con el shell.
- **El bloque TRIPULACIÓN dice `Hermes hoy sin datos`**: el helper no pudo
  correr. Mirá el tooltip de ese texto (dice el motivo: `sin python`, `falta
  hermes-spend.py`, `helper sin datos`…), que exista el Python de Hermes en
  `%LOCALAPPDATA%\hermes\tools\` y que `hermes-spend.py` esté junto a
  `overlay.ps1`. Si Hermes no está instalado en el equipo, es lo esperado.
- **El tooltip dice `Hermes: sin gateway`** (o el chip tenue dice `Hermes sin
  gateway`): el gateway de Hermes no está corriendo (o no dejó
  `gateway_state.json` con un PID vivo). El widget sigue mostrando OpenCode
  normalmente.
- **Un chip muestra el avatar genérico (Jolly Roger) para un perfil nuevo**: no
  hay `avatars\<slug>.png` para ese slug; se usa `generico.png` como fallback.
  Si querés su foto real, agregá la miniatura al archivo de `avatars\`.
- **Los nombres no coinciden con el número**: el número es `active_agents` del
  gateway; los nombres son perfiles de la tripulación con `last_activity_at`
  reciente (≤150 s) validada read-only contra `sessions` cuando cambia el mtime
  de `state.db-wal`/`state.db`. Si hay nombres, el texto usa la cantidad de
  nombres como número; `hermesAgents` en el state sigue siendo el del gateway.
- **Borrás la carpeta del widget**: no afecta a OpenCode; solo se pierde el widget.

## Licencia

MIT. Ver [`LICENSE`](LICENSE).
