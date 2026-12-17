# OpenCode Usage Overlay

Widget flotante, siempre encima, con el uso de OpenCode en tiempo real y el tema
**BITÁCORA v3**, con **dos vistas** intercambiables desde la interfaz: la
**Tarjeta** vertical (460 px) y la **Barra** horizontal (1200 × 176 DIP).

La **Tarjeta** usa card petróleo oscuro, barquito (sticker real `assets\barquito.png` 44×44) + `BITÁCORA`, panel
`SESIÓN` | `HOY` con badge `Hermes hoy: N tok`, `PLAN GO` con leyenda `Trabajó
durante X`, y `TRIPULACIÓN` como **tira fija de 7 avatares** (Luffy, Zoro, Nami,
Usopp, Franky, Chopper, Robin) con `● Activo` o `zZ Zzz`.

La **Barra** (spec v4h) es una **barra grande glass 1200 × 176 DIP** (radio 26,
gradiente azul/petróleo, borde `#738799`) con 3 bloques separados por divisores:
`[barquito 62 + BITÁCORA 19 + pill ¡al abordaje!/en guardia + modelo] |
[TRIPULACIÓN · 7 AGENTES: tira de 7 avatares de 68 con aro verde/punto o globito
z² + nombres] | [PLAN GO: estado local + 3 filas tipo pill (5 h teal / Sem verde /
Mes ámbar) con % y riel 155×7] + botón ⇄ 32×32 al extremo derecho`. El botón **⇄** de
ambas vistas y el menú `Vista ▸ Tarjeta | Barra` alternan al instante y la vista
se recuerda al relanzar.

```
[barquito BITÁCORA ⚓ ¡al abordaje!  deepseek-v4.1-flash-free] │ TRIPULACIÓN · 7 AGENTES  (◉ ◉ ◉ ◉ ◉ ◉ ◉ nombres) │ PLAN GO   sin actividad local hoy ⚓
                                                                                                                    ┌ 5 h: 10% ▬▬▬▬  ┐
                                                                                                                    ├ Sem: 27% ▬▬▬▬▬ ┤
                                                                                                                    └ Mes: 72% ▬▬▬▬▬ ┘ ⇄
```

![Vista del widget](preview.png)

```
┌────────────────────────────────────────────── 460 DIP ──┐
│ ▁▁▁▁▁▁ ▁▁ (grip 34×4)                             [⇄]  │  franja de arrastre 28
│ [barquito]  BITÁCORA                         ⚓ ¡al abordaje! │
│             opencode/deepseek-v4.1-flash-free          │
│ ┌───────────────────────┬──────────────────────────┐   │
│ │ SESIÓN                │ HOY                      │   │
│ │ 4.6 k  $0.00          │ 12.2 k  $0.00            │   │
│ │ [🧭 Hermes hoy: 13.07 M tok]                      │   │
│ └───────────────────────┴──────────────────────────┘   │
│ PLAN GO                            Trabajó durante 1m 13s │
│ 5 h     ▓▓░░░░░░░░░░   2.0%   🕐 02:53                 │
│ Semana  ▓▓▓▓▓░░░░░░░  24%     📅 dom                   │
│ Mes     ▓▓▓▓▓▓▓▓▓▓░░  70%     📅 30/12                 │
│ ─────────────────────────────────────────────────────  │
│ TRIPULACIÓN                                  7 agentes │
│ ┌────────────────────────────────────────────────────┐ │
│ │ (avatares 34 con aro)  ◉L   ◉Z   ◉N   ◉U  ◉F  ◉C  ◉R │ │
│ │ (pills: ● Activo / zZ Zzz)                         │ │
│ │ Luffy Zoro Nami Usopp Franky Chopper Robin         │ │
│ └────────────────────────────────────────────────────┘ │
│ ⚓ 2 pasos hoy · caché 1.2 k                    ✦      │
└────────────────────────────────────────────────────────┘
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
| Arrastrar | Mueve el widget en ambas vistas; la posición se recuerda **por vista** (`cardLeft/cardTop`, `barLeft/barTop`) y al arrancar se reacomoda si quedó fuera del área de trabajo (p. ej. barra de tareas o escalado 125/150 %). Arrastrar la Barra la pasa a posición manual (`barAnchor=false`) |
| Doble clic | Colapsa / expande la Tarjeta (nunca se pierde). En la Barra no hace nada |
| Clic derecho | Menú: `Siempre visible`, `Vista ▸ Tarjeta \| Barra` (tilde en la activa), `Anclar sobre la barra de tareas` (sólo en Barra), `Colapsar / expandir` (deshabilitado en Barra), `Ocultar a la bandeja`, `Copiar resumen`, `Salir` |
| Botón ⇄ (extremo derecho de la franja en Tarjeta y de la Barra) | Control visible para cambiar de vista al instante (`Cambiar a vista barra` en Tarjeta / `Cambiar a vista tarjeta` en Barra); persiste `view` en `overlay.settings.json`. No inicia el arrastre |
| Icono en la bandeja | Doble clic muestra/oculta; menú con las mismas opciones |
| Hover | Tooltip con el desglose de la sesión; en Sesión, Hoy y PLAN GO el tooltip explica de dónde sale cada dato. En cada columna de la tripulación: `Nombre · Rol — activo (trabajando hace X)` o `— en reposo · Última actividad: …`. En `7 agentes`: la tripulación fija (y otros perfiles activos, si los hay) |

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
| `Trabajó durante X` (leyenda de PLAN GO) y tooltips de rol/estado | `hermes-spend.py --crew-activity` (misma consulta read-only) agrega `leases` de `session_turn_leases` vigentes (`expires_at > ahora`) por perfil: `X = ahora − min(acquired_at)` de los perfiles activos; `lastDesc` trae `sessions.last_activity_description` para el tooltip. Si no hay tripulantes activos o lease vigente, la leyenda se oculta |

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

## Tema visual (BITÁCORA v3, 460 × 517–519 DIP)

El widget usa la **paleta Bitácora nocturna** (spec v3): card petróleo `#0F171F` al 97 %
de opacidad con borde `#2B3947` (radio 20), acentos oro `#E8B44A`, verde menta
`#3BD98B` para lo activo y coral `#FF6B6B` para límite/error, tipografía
`Segoe UI`. Ancho fijo **460 px** (`Width="460"`), alto según contenido (medido
**517–519 px** con el título; nunca supera 560). Entra completo en 1920×1080 al
100/125/150 %; al arrancar se reacomoda dentro del área de trabajo si la
posición guardada quedó fuera (barra de tareas, otro monitor).

- **Franja de arrastre (28 px)**: grip centrado 34×4 y, arriba a la derecha, el
  botón **⇄** 24×24 (`Cambiar a vista barra`; hover fondo `#3B4B5B` + icono
  `#EBD5A4`). El botón no arrastra (`Handled` en `MouseLeftButtonDown`) y la
  franja sigue siendo zona de arrastre. Es el control visible para cambiar de
  vista; comparte rutina con el menú `Vista ▸ Tarjeta | Barra`.
- **Cabecera**: barquito = **sticker real de Chaco** (`assets\barquito.png`, 44×44
  `Image` `Uniform`/`HighQuality`, con borde die-cut blanco y transparencia real;
  ya no es vectorial), `BITÁCORA` 23 Bold oro y debajo `opencode/<modelo>` 13.
  A la derecha el **pill de estado**
  (32 px, radio 16): **`¡al abordaje!`** con ancla y pulso de opacidad + glow
  cuando trabaja OpenCode local o Hermes; **`en guardia`** (punto verde) en
  reposo; **`límite`** y **`sin conexión`** (punto coral) según `límite` del
  plan Go o server local caído.
- **Panel SESIÓN | HOY**: recuadro con borde oro tenue `#8A6E3C` (radio 14) y
  divisor vertical; `SESIÓN` y `HOY` con valor grande (25 Bold) y costo
  (14, `$0.00` si es 0). Debajo de `SESIÓN`, el badge **`Hermes hoy: N tok`**
  con brújula (o `Hermes hoy: sin datos` en gris si el helper no respondió).
  Nunca se muestra el costo estimado de Hermes.
- **PLAN GO**: rótulo + leyenda **`Trabajó durante X`** a la derecha (sólo si
  hay tripulantes activos con lease de turno vigente en `session_turn_leases`;
  formato `45s`, `1m 13s`, `1h 04m`; si no hay dato se oculta sin dejar hueco).
  Tres filas `5 h` / `Semana` / `Mes` con barra de 232×8 (riel `#263441`),
  relleno y `%` en menta (<70 %), ámbar (70–89,9 %) o coral (≥90 %), `%` con un
  decimal si < 10 y entero si ≥ 10. A la derecha, ícono (reloj en `5 h`,
  calendario en `Semana`/`Mes`) + próximo reset: `HH:mm` (`02:53`), día
  (`dom`) o `dd/MM` (`30/12`); sin dato → `—` y se oculta el reset.
- **TRIPULACIÓN**: rótulo + `7 agentes` fijo. **Tira fija de 7 columnas**
  (siempre las 7, en orden Luffy, Zoro, Nami, Usopp, Franky, Chopper, Robin):
  avatar real 34×34 (`avatars\<slug>.png`), aro superpuesto (verde 3 px + halo
  si activo; gris 2 px en reposo), pill de 18 solapada 9 px sobre el avatar
  (`● Activo` verde o `zZ Zzz` gris) y el nombre Capitalizado debajo. Los
  perfiles que no son tripulación (`arqui`, `godot`, `video`, `default`) nunca
  entran en la tira.
- **Pie**: ancla + `N pasos hoy · caché X` (o el error de Plan Go en ámbar, o
  `sin datos de hoy` / `sin actividad local hoy`), y rosa de los vientos
  vectorial a la derecha.

### Vista Barra (horizontal, 1200 × 176 DIP, spec v4h)

Segunda vista del mismo widget (`overlay.settings.json` → `"view": "bar"`).
Ventana fija **1200 × 176 DIP** (`SizeToContent=Manual`), glass azul/petróleo
(`LinearGradientBrush` 90° `#1B2C3F` → `#151F2C` 55 % → `#0E1823`), radio **26**,
borde acero `#738799` de 1 DIP, sombra `DropShadow 30/0/0.55`. Entra en
1920 × 1080 a 100/125/150 %; los bloques miden **320 / 552 / 324** con divisores
`#44586C` de 1×96:

- **Bloque 1 (320)**: `BarEmblem` = `assets\barquito@2x.png` 62×62 (sombra
  `8/1/0.45`) + `BITÁCORA` 19 Bold `#EBD5A4` + **pill de estado** 28 px radio 14
  (`¡al abordaje!` con ancla 13 y glow `#E8B44A` 8/0.30, `en guardia` con punto
  verde, `límite` `#C96A64` y `sin conexión` `#6B7A89` con punto coral; los
  bordes de la Barra usan la paleta v4h) y debajo `BarModel` 11.5 `#AEBDCB`
  (sin prefijo del proveedor, `MaxWidth=212`, `…`; tooltip `Modelo: opencode/<completo>`).
  Tooltip del bloque: `Sesión`, `Hoy` y `Hermes hoy`.
- **Bloque 2 (552)**: título centrado `TRIPULACIÓN · 7 AGENTES` 13 Bold `#E8B44A`;
  **tira fija de 7 columnas de 76 DIP** en orden Luffy, Zoro, Nami, Usopp, Franky,
  Chopper, Robin: imagen 64 (`avatars\<slug>.png` 128×128, `HighQuality`), aro 66
  de 2.5 DIP; **activo** = aro `#3BD98B` + glow 12/0.65 + punto 12 `#3BD98B`
  (borde `#121C27` 2.2) abajo-derecha, sin globito, nombre 12.5 SemiBold
  `#F3F6FA`; **reposo** = aro `#76889A` + globito 25 `#17222F` (borde
  `#76889A` 1.2) con `z²` 10.5 Bold `#C8D3E0` arriba-derecha, nombre `#B6C4D2`.
  Lógica de activos = la de siempre (≤5 s, solo los 7, sin falsos activos);
  0 activos = los 7 con `z²` y pill `en guardia`. Tooltip por celda
  (`Nombre · Rol — activo/en reposo…`) y de la tira (`Get-CrewCountTip`).
- **Bloque 3 (324)**: cabecera `PLAN GO` 13 Bold `#E8B44A` + a la derecha el
  estado local (`sin actividad local hoy` / `N pasos · caché X` sin ` hoy ·` /
  `sin datos de hoy` / error de Plan Go en `#F5B544`; `MaxWidth=168`, `…`,
  tooltip con `TodayNote` completo) y ancla dorada 12. Debajo **3 filas pill de
  256 × 30** (radio 15): `5 h:` **teal** (`#0C1E26`/`#42838A`/`#5CE6DA`/`#2DBCB1`),
  `Sem:` **verde** (`#0B1E1A`/`#42836A`/`#5AE39A`/`#24C371`), `Mes:` **ámbar**
  (`#211B0F`/`#9C7A35`/`#F6B93F`/`#ECA92A`), con `%` 12 Bold, riel `#374E63`
  155×7 (radio 3.5) y relleno `max(2, round(155 × min(pct,100)/100, 1))` (0 si
  pct ≤ 0). Override: **70–89,9** → fondo `#211B0F`, borde `#E8B44A` + glow
  `#ECA92A` 10/0.35 y `%` `#F5B544` (p. ej. `Mes` 72–77 %); **≥ 90** → fondo
  `#241212`, borde `#C2635C`, `%` `#FF7B7B`, relleno `#FF6B6B`; sin dato → fila
  neutral `#0E1A25`/`#4E6379`, `—` y sin relleno. Tooltip de filas y título con
  fuente, los 3 `%` + resets (`reinicia 02:53` / día / `30/12`), error de Plan
  Go y `Trabajó durante X` si hay lease vigente (nada de eso se muestra en la barra).
- **Botón ⇄** 32 × 32 radio 8 al extremo derecho (x 1155, y 72): icono `#E3BC6B`
  20 DIP, hover fondo `#5E7690` + icono `#F2E0B6`, foco borde `#EBD5A4` 2 DIP,
  tooltip `Cambiar a vista tarjeta`; no inicia el arrastre. Alterna vía `Set-View`.
- Mismos datos que la Tarjeta y `-Demo` (Sesión/Hoy en tooltips, PLAN GO,
  Hermes hoy, activos ≤ 5 s, 7 fijos, estado global). Sin costo estimado, sin
  `OpenCode` como título, sin emoji (anclas y ⇄ son `Path`/`Ellipse`).

### Botón/menú de cambio de vista y settings

`overlay.settings.json` guarda `"view": "card" | "bar"` (default `"card"`). El
botón **⇄** visible en ambas vistas y el menú contextual `Vista ▸ Tarjeta |
Barra` (tilde en la activa) llaman a la misma rutina `Set-View`: cambia el
contenido y el tamaño al instante (Tarjeta `460 × alto`, Barra `1200 × 176`), aplica
la posición de la vista destino y guarda `view` en el momento (no al cerrar);
no recarga el timer ni los datos y `-Demo` sigue. El botón ⇄ no inicia el
arrastre.

```jsonc
{
  "left": 14, "top": 513,        // alias de la posición de la Tarjeta (compatibilidad)
  "topmost": true, "collapsed": false, "opacity": 0.97,
  "view": "card",                // "card" | "bar"
  "cardLeft": 14, "cardTop": 513,
  "barLeft": null, "barTop": null,
  "barAnchor": true              // "Anclar sobre la barra de tareas"
}
```

- **Posición por vista**: `cardLeft/cardTop` y `barLeft/barTop` se recuerdan por
  separado; al cambiar de vista cada una vuelve a su posición (clampeada al área
  de trabajo si quedó fuera). Migración: si `cardLeft/cardTop` no existen y hay
  `left/top`, se usan esos; al guardar se escriben siempre `left/top` = Tarjeta.
- **Anclar sobre la barra de tareas** (ítem del menú, checkable, habilitado sólo
  en vista Barra): con `barAnchor=true` la Barra se centra horizontalmente y
  queda a 8 DIP del borde del `WorkArea` (arriba si la barra de tareas está
  arriba; si no, 8 DIP arriba del borde inferior), calculado con
  `SystemParameters.WorkArea` (DIP del monitor primario, sin APIs de Shell).
  Arrastrar la Barra o destildar el ítem pasa a posición manual
  (`barAnchor=false`); destildar congela la posición actual. En la Barra,
  `Colapsar / expandir` queda deshabilitado y el doble clic no hace nada;
  `collapsed` se ignora en la Barra y se respeta al volver a la Tarjeta. Entra
  en 1920 × 1080 al 100/125/150 % (a 150 % usa ~64 % del ancho lógico).
- **Copiar resumen** incluye los `%` de PLAN GO (`Go 5h: …  Semana: …  Mes: …`),
  también desde la Barra. Los tooltips de la Barra cubren los datos que no
  entran (`Sesión`/`Hoy`, resets, `Trabajó durante`, detalle por avatar).

### Avatares (`avatars/`)

- Son las **fotos reales de los perfiles de Hermes** de este equipo
  (`%LOCALAPPDATA%\hermes\profiles\<slug>\assets\avatar.png`, 256×256; para
  `default`, `%LOCALAPPDATA%\hermes\assets\avatar.png`), recortadas en círculo y
  reducidas a **PNG RGBA de 128×128 sin aro horneado** (el aro de estado lo pinta
  la app con `Ellipse` encima, igual que antes).
- El repo guarda las miniaturas en `avatars\<slug>.png` (12 archivos: 11 perfiles
  + `generico.png`, ~291 KB en total), **relativas a `overlay.ps1`**: el widget no
  lee `%LOCALAPPDATA%` ni internet en tiempo de ejecución. La Barra las dibuja a
  64 px (`HighQuality`; 2× para 125/150 %) y la Tarjeta a 34 px.
- `generico.png` es el fallback para un slug desconocido o si faltara el archivo
  de un perfil: la columna nunca queda vacía ni con la imagen rota.
- Tooltip de cada columna: `Luffy · Capitán — activo (trabajando hace 1m 13s)` /
  `Zoro · Desarrollo — en reposo · Última actividad: receiving stream response`
  (la descripción sale de `sessions.last_activity_description`; si está vacía,
  sólo `en reposo`).
- Uso local/privado: las imágenes son los avatares de los perfiles Hermes del
  usuario; no se descargan de terceros. El tema (BITÁCORA, tripulación, barquito)
  está inspirado en One Piece.

## Hermes: actividad y gasto de hoy

La tira **TRIPULACIÓN** (7 columnas fijas), el badge **`Hermes hoy`** del panel
y el pill de estado muestran la actividad de **Hermes** (si Hermes está instalado
en el equipo; si no, el badge dice `Hermes hoy: sin datos` y el resto sigue
igual). El pill muestra **`¡al abordaje!`** cuando hay actividad en el server
local de OpenCode **o** cuando el gateway de Hermes está ocupado o tiene agentes
activos; si no, `en guardia`.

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
  active_sessions > 0`; el número que se informa es `active_agents` del gateway.
- Fallback: si el HTTP no responde (o no hay puerto válido), se lee
  `gateway_state.json` solo si el PID del gateway sigue vivo y
  `gateway_state == "running"` (`active_agents` es entonces el número). Si
  tampoco hay archivo/PID vivo, Hermes queda offline y el tooltip muestra
  `Hermes: sin gateway`.
- Tooltip de la tira/pill: estado del gateway, agentes activos, sesiones
  activas, fuente y hora local de `gateway_updated_at`.

### Nombres de los agentes activos

Solo pueden aparecer como activos los **7 perfiles de la tripulación**
(`luffy-orquestador`, `zoro-dev`, `nami-producto`, `usopp-ux`,
`franky-arquitecto`, `chopper-qa`, `robin-control`); `arqui`, `godot`, `video` y
`default` nunca aparecen en la tira ni en `hermesActiveNames`.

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
Un turno real actualiza `last_activity_at` y el `mtime`, por lo que la columna
pasa a `● Activo` (aro verde) en **≤ 5 s** y se apaga a los ~150 s sin
actividad. La ventana se informa en `hermesActiveWindow` de
`overlay.state.json`.

`hermes-spend.py` sigue corriendo cada ~60 s para tokens/costo y su lista
`active` (la misma query `MAX(coalesce(last_activity_at, started_at))` de
`sessions`, con `--active-window=<seg>`: mínimo 15, máximo 3600) queda como
**fallback**: si el escaneo vivo no puede leer ningún perfil (sin carpeta
`profiles`, bases inaccesibles), los nombres vuelven a ser los del helper
(filtrados a la tripulación). Cuentan también las sesiones `hidden = 1` (el chat
del bot orquestador está oculto en la lista pero trabaja).

La tira de **TRIPULACIÓN** tiene siempre **7 columnas fijas** (Luffy, Zoro,
Nami, Usopp, Franky, Chopper, Robin): un perfil de esa lista está activo si su
slug está en `hermesActiveNames` (aro verde 3 px + halo y pill `● Activo`); si
no, queda en reposo (`zZ Zzz`, aro gris 2 px). El número visible es
`7 agentes` (constante), no el conteo del gateway. Si viene `active` del helper
con perfiles que no son tripulación, no entran en la tira: solo se nombran en
el tooltip de `7 agentes` (`además activos: …`). `hermesActiveNames` en
`overlay.state.json` lista los slugs activos validados y es lo que se pinta;
`hermesAgents` sigue siendo `active_agents` del gateway.

La leyenda **`Trabajó durante X`** de PLAN GO sale de `session_turn_leases` de
los perfiles activos (`hermes-spend.py --crew-activity` agrega `leases`:
`since = MIN(acquired_at)`, `until = MAX(expires_at)` de los leases vigentes
`expires_at > ahora`, más `lastDesc` con `last_activity_description` para los
tooltips). `X = ahora − min(acquired_at)` de los perfiles activos; si no hay
tripulantes activos o ningún lease vigente, la leyenda se oculta. El texto
vigente queda en `workLegend` y el epoch en `workSince` de `overlay.state.json`.

### Gasto de Hermes hoy

- `hermes-spend.py` (sin dependencias: solo stdlib de Python) se ejecuta cada
  ~60 s con el Python de Hermes (`%LOCALAPPDATA%\hermes\tools\python-*\python.exe`;
  si no está, `python` del PATH) en un proceso aparte que no bloquea la UI.
- Abre **solo lectura** (`file:...?mode=ro&immutable=0`, timeout 0.5 s) cada
  `state.db` de `%LOCALAPPDATA%\hermes` (raíz y `profiles\*`\`state.db`) y lee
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
  interfaz. En el badge del panel se ve `Hermes hoy: 8.41 M tok` (o
  `Hermes hoy: sin datos`) y el texto plano equivalente queda en `hermesText` de
  `overlay.state.json`.
- Si el helper falla (no hay Python, falta el archivo, base bloqueada o salida
  inválida), no se muestra el gasto (`Hermes hoy: sin datos`) y el widget sigue.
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
  `sessions` (tokens, costo, actividad), `session_turn_leases` (epochs
  `acquired_at`/`expires_at` de los leases vigentes) y
  `sessions.last_activity_description` (texto de estado del turno); **no** lee
  contenido de mensajes ni prompts, no ejecuta escrituras y no usa la red. El
  escaneo vivo de nombres consulta el `mtime` (metadato) de `state.db` y
  `state.db-wal` y, solo cuando ese `mtime` cambia (o una revalidación acotada
  cada 30 s en los últimos 30 s de la ventana), pide read-only a
  `hermes-spend.py` la fecha `last_activity_at` y el lease del perfil; no lee
  contenido de mensajes ni escribe nada.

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
| `assets\` | Emblema: sticker real de Chaco (Going Merry) con transparencia real y borde die-cut blanco, sin metadata: `barquito.png` 128×128 RGBA (Tarjeta 44×44) y `barquito@2x.png` 256×256 RGBA (Barra 62×62); los carga `overlay.ps1` como `BitmapImage` congelado desde `$PSScriptRoot` (~121 KB) |
| `avatars\` | Miniaturas circulares 128×128 (PNG RGBA, sin aro horneado) de los avatares reales de los perfiles Hermes + `generico.png` de fallback; las carga `overlay.ps1` desde su carpeta (~291 KB) |
| `hermes-spend.py` | Helper read-only (Python stdlib) del gasto de Hermes de hoy y perfiles activos; lo invoca `overlay.ps1` cada ~60 s y, en `--crew-activity`, valida nombres/leases/último estado de turno |
| `start-overlay.vbs` | Lanzador sin consola (muestra/expande si ya corre) |
| `watch-opencode.vbs` | Lanzador en modo vigilante (aparece con OpenCode) |
| `autostart.ps1` | Alta/baja del inicio automático |
| `overlay.settings.json` | Posición y preferencias por vista (se crea solo, ignorado por Git): `left`/`top` (alias de la Tarjeta), `topmost`, `collapsed`, `opacity`, `view` (`card` \| `bar`), `cardLeft`/`cardTop`, `barLeft`/`barTop`, `barAnchor` |
| `overlay.state.json` | Estado para depuración (se crea solo, ignorado por Git): los 26 campos de siempre + `view`, `workLegend` (`Trabajó durante…` vigente) y `workSince` (epoch del lease activo más antiguo o `null`) |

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
- **El badge del panel dice `Hermes hoy: sin datos`**: el helper no pudo
  correr. Mirá el tooltip de ese badge (dice el motivo: `sin python`, `falta
  hermes-spend.py`, `helper sin datos`…), que exista el Python de Hermes en
  `%LOCALAPPDATA%\hermes\tools\` y que `hermes-spend.py` esté junto a
  `overlay.ps1`. Si Hermes no está instalado en el equipo, es lo esperado.
- **El tooltip dice `Hermes: sin gateway`**: el gateway de Hermes no está
  corriendo (o no dejó `gateway_state.json` con un PID vivo). El widget sigue
  mostrando OpenCode normalmente; la tira queda toda en reposo (`zZ Zzz`)
  salvo que el escaneo local tenga actividad validada.
- **`Trabajó durante X` no aparece**: no hay ningún tripulante activo (ventana
  de 150 s) o ninguno tiene un lease vigente en `session_turn_leases`. Es el
  comportamiento esperado (la leyenda se oculta, no se inventa un valor).
- **Una columna muestra el avatar genérico (Jolly Roger)**: falta
  `avatars\<slug>.png` para ese slug; se usa `generico.png` como fallback. Si
  querés su foto real, agregá la miniatura al archivo de `avatars\`.
- **`7 agentes` no es el conteo del gateway**: es la tripulación fija (7
  perfiles). Quienes están `● Activo` son los que tienen `last_activity_at`
  reciente (≤150 s) validada read-only contra `sessions` cuando cambia el mtime
  de `state.db-wal`/`state.db`; `hermesAgents` y `hermesActiveNames` en el
  state siguen siendo los del gateway y los slugs validados.
- **Borrás la carpeta del widget**: no afecta a OpenCode; solo se pierde el widget.

## Licencia

MIT. Ver [`LICENSE`](LICENSE).
