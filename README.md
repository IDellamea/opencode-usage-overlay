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
| Hover | Tooltip con el desglose: entrada, salida, razonamiento, caché |

Si lo ocultaste (menú → "Ocultar a la bandeja"), volvé a mostrarlo con doble clic
en el icono de la bandeja del sistema o abriendo `start-overlay.vbs`: el lanzador
detecta la instancia que ya está corriendo y le pide que se muestre (no abre una
segunda).

## De dónde salen los datos

| Dato | Fuente |
|---|---|
| Sesión activa (tokens/costo/modelo) | `GET /api/session?limit=3` del server local, cada 2 s |
| Hoy (tokens/costo/pasos) | `GET /api/experimental/session/stats?from=...&to=...&tools=none`, cada 15 s |
| Límites Go | `GET https://opencode.ai/inference/go/v1/usage`, cada 60 s |

Los límites se leen directo de la API de Go (el endpoint local
`/api/experimental/usage/limits` devuelve `null` si no hay workspace de Console
vinculado). La credencial `opencode-go` se obtiene en tiempo de ejecución desde
`/api/credential` y no se guarda en ningún archivo.

La autenticación contra el server local usa la password de
`~/.config/opencode/service.json` (Basic auth `opencode:<password>`), leída en
tiempo de ejecución.

Coste: 1 request local cada 2 s (~50 ms) y 1 request remoto por minuto. Nada
significativo.

## Privacidad y credenciales

- Este repositorio **no incluye** claves de API, contraseñas ni tokens.
- El widget **no escribe** credenciales en el repositorio ni en archivos de
  configuración: usa las credenciales que ya tiene OpenCode en tu equipo y las
  mantiene en memoria.
- Los archivos `overlay.settings.json` (posición/preferencias) y
  `overlay.state.json` (estado local) se crean solos al ejecutar el widget y
  están ignorados por Git; no forman parte de la descarga.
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

- **Queda en "sin conexión"**: OpenCode no está corriendo, o el puerto cambió.
  El script lo resuelve solo con `opencode api get /api/info` al arrancar.
- **Los medidores Go quedan en "—"**: la credencial `opencode-go` no está activa
  en `/api/credential`, o no hay red. El resto del widget sigue funcionando.
- **No aparece el icono de la bandeja**: ejecutá con `-NoTray` para descartar
  conflictos con el shell.
- **Borrás la carpeta `overlay`**: no afecta a OpenCode; solo se pierde el widget.

## Licencia

MIT. Ver [`LICENSE`](LICENSE).
