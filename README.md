# OpenCode Usage Overlay

Widget flotante, siempre encima, con el uso de OpenCode en tiempo real:

![Vista del widget](preview.png)

```
Sesión   472.2 k   $0.00     ← tokens (entrada+salida+razonamiento) de la sesión activa
Hoy      456.4 k   $0.00     ← acumulado del día

PLAN GO
5 h      ▓▓▓░░░░░░  42%   ↻ 14:36
Semana   ▓▓▓▓▓░░░░  68%   ↻ sáb
Mes      ▓▓▓▓▓▓▓▓▓  91%   ↻ 25/11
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
  `goSource`/`goState` para diagnóstico, sin credenciales.
- El widget no envía datos a ningún servidor propio: solo consulta el servidor
  local de OpenCode y la API de límites de OpenCode.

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
- **Borrás la carpeta del widget**: no afecta a OpenCode; solo se pierde el widget.

## Licencia

MIT. Ver [`LICENSE`](LICENSE).
