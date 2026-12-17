# OpenCode Usage Overlay

Widget flotante, siempre encima, con el uso de OpenCode en tiempo real y el tema
**BITÁCORA v3**, con **dos vistas** intercambiables desde la interfaz: la
**Tarjeta** vertical (460 px) y la **Barra** compacta **dentro de la barra de
tareas de Windows** (560 × ~44 DIP, spec v4c).

La **Tarjeta** usa card petróleo oscuro, barquito (sticker real `assets\barquito.png` 44×44) + `BITÁCORA`, panel
`SESIÓN` | `HOY` con badge `Hermes hoy: N tok`, `PLAN GO` con leyenda `Trabajó
durante X`, y `TRIPULACIÓN` como **tira fija de 7 avatares** (Luffy, Zoro, Nami,
Usopp, Franky, Chopper, Robin) con `● Activo` o `zZ Zzz`.

La **Barra** (spec v4c) conserva la estética v4h (glass azul/petróleo, borde
`#738799`, acentos oro/teal/verde/ámbar, barquito real y avatares reales) pero es
**compacta y vive DENTRO de la barra de tareas de Windows**: 560 × ~44 DIP
(alto de la barra de tareas − 4), apoyada sobre la franja de la barra de tareas
(Topmost), centrada verticalmente y por defecto en el hueco libre a la izquierda
de la bandeja (`left = WorkArea.Right − 560 − margenBandeja`, `margenBandeja`
default 240 DIP). Una sola línea: `[barquito 30 + punto de estado] │
[7 avatares 30: aro verde + punto o atenuado] │ [5h/Sem/Mes mini-barras 90×4 con
% 10 Bold] │ [⇄ 20×20]`. Sin `BITÁCORA` ni pill visibles: el estado, el modelo,
Sesión/Hoy/Hermes hoy van en el tooltip del barquito. El botón **⇄** de ambas
vistas y el menú `Vista ▸ Tarjeta | Barra` alternan al instante y la vista se
recuerda al relanzar.

```
[barquito•] │ (◉ ◉ ○ ○ ○ ○ ○) │ 5h ▬▬ 5.0% · Sem ▬▬▬ 30% · Mes ▬▬▬▬ 74% │ ⇄
  ▲ punto verde/ámbar   activo = aro verde + punto · reposo = aro gris + opacidad 0.55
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
| Arrastrar | Mueve la Tarjeta libremente (posición `cardLeft/cardTop`). En la Barra anclada (`barAnchor=true`) se arrastra **sólo en horizontal** y se recuerda `barLeft`; el vertical queda fijo en la franja de la barra de tareas. Destildando `Anclar sobre la barra de tareas` pasa a posición manual libre (`barAnchor=false`, `barLeft/barTop` clampeados al WorkArea). Al arrancar se reacomoda si quedó fuera del área de trabajo (p. ej. barra de tareas o escalado 125/150 %) |
| Doble clic | Colapsa / expande la Tarjeta (nunca se pierde). En la Barra no hace nada |
| Clic derecho | Menú: `Siempre visible`, `Vista ▸ Tarjeta \| Barra` (tilde en la activa), `Anclar sobre la barra de tareas` (sólo en Barra), `Colapsar / expandir` (deshabilitado en Barra), `Ocultar a la bandeja`, `Copiar resumen`, `Salir` |
| Botón ⇄ (extremo derecho de la franja en Tarjeta y de la Barra) | Control visible para cambiar de vista al instante (`Cambiar a vista barra` en Tarjeta / `Cambiar a vista tarjeta` en Barra); persiste `view` en `overlay.settings.json`. No inicia el arrastre |
| Icono en la bandeja | Doble clic muestra/oculta; menú con las mismas opciones |
| Hover | Tooltip con el desglose de la sesión; en Sesión, Hoy y PLAN GO el tooltip explica de dónde sale cada dato. En cada columna/avatar de la tripulación: `Nombre · Rol — activo (trabajando hace X)` o `— en reposo · Última actividad: …`. En `7 agentes`: la tripulación fija (y otros perfiles activos, si los hay). En la Barra compacta: el barquito lleva `Modelo`, `Estado`, `Sesión`, `Hoy` y `Hermes hoy`; cada avatar su nombre/rol/estado; PLAN GO sus `%` con resets, `Trabajó durante X` y pasos/caché |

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

### Vista Barra (compacta, EN la barra de tareas de Windows, 560 × ~44 DIP, spec v4c)

Segunda vista del mismo widget (`overlay.settings.json` → `"view": "bar"`).
Conserva la estética v4h (glass azul/petróleo `LinearGradientBrush` 90°
`#1B2C3F` → `#151F2C` 55 % → `#0E1823`, borde acero `#738799` de 1 DIP, acentos
oro/teal/verde/ámbar, barquito real y avatares reales) pero es **compacta y vive
DENTRO de la barra de tareas**, apoyada sobre ella (Topmost por encima), en el
**hueco libre a la izquierda de la bandeja**:

- **Medidas**: ancho fijo **560 DIP** (≤ 600, objetivo 560–600); alto =
  **alto real de la barra de tareas − 4 DIP** (≈ 44 DIP con la barra de 48 de
  Windows 11 al 100 %), acotado a 40–60 y centrada verticalmente en la franja.
  Radio **11**, `SizeToContent=Manual`. En 1920 × 1080 al 100/125 % entra
  completo (a 125 % son 700 × 55 px físicos, los mismos DIP).
- **Detección de la barra de tareas** (monitor primario, sin APIs de Shell):
  `SystemParameters.PrimaryScreenWidth/Height` y `WorkArea` (DIP). Se considera
  barra inferior si `WorkArea` ocupa todo el ancho desde `Top≈0` y
  `PrimaryScreenHeight − WorkArea.Bottom` está entre 12 y 160 DIP. Si la barra
  de tareas está oculta (auto-ocultar), arriba o de costado, la Barra **flota
  8 DIP arriba del WorkArea** (misma horizontal), como fallback.
- **Posición**: `top = WorkArea.Bottom + (altoTaskbar − altoBarra)/2`;
  `left = WorkArea.Right − 560 − margenBandeja`, con **`margenBandeja`**
  configurable (default **240 DIP**, número finito 0–1200, normalizado; deja
  libre el chevron/idioma/red/volumen/reloj de la bandeja). En una pantalla de
  1920 al 100 % con barra de 48 DIP: ventana en **x 1120..1680, y 1034..1078**
  (hueco entre el último icono anclado ~x 1065 y la bandeja ~x 1704).
  `barAnchor=true` por defecto (ítem `Anclar sobre la barra de tareas`).
- **Arrastre**: anclada se arrastra **sólo en horizontal**, se recuerda
  `barLeft` y el vertical vuelve a la franja de la barra de tareas; destildar
  `Anclar` la deja en posición manual libre (`barLeft/barTop` clampeados al
  `WorkArea`). Doble clic no hace nada; `Colapsar / expandir` deshabilitado.
- **Topmost y foco**: `Topmost` realzado con `SetWindowPos(HWND_TOPMOST,
  SWP_NOACTIVATE|SWP_NOMOVE|SWP_NOSIZE)` **cada 2 s** (timer, sin spawn) y al
  crear el HWND, para volver por encima de la barra de tareas si un clic sobre
  ella o el menú Inicio la elevaron un instante. Sin robar foco: en vista Barra
  se aplican **`WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW`** (se restauran al volver a
  la Tarjeta) y `ShowActivated=false` al mostrarse en Barra. Rendimiento: sin
  glow, halos ni animaciones en la Barra (sin `DropShadowEffect`/pulso); los
  medidores y avatares se repintan sólo con los datos (≤5 s).
- **Layout en una sola línea** (izq → der), divisores verticales finos 1×26
  `#44586C` (~60 % del alto), paddings 12/10:
  1. **Barquito** `assets\barquito@2x.png` **30×30** con **punto de estado** 9
     DIP abajo-derecha (borde `#0E1823`): verde `#3BD98B` (`en guardia`), ámbar
     `#F5B544` (`¡al abordaje!`), coral `#FF6B6B` (`límite`) o gris azulado
     `#8B9BAC` (`sin conexión`; el barquito además baja a opacidad 0.55). Sin
     texto `BITÁCORA` ni pill visible. Tooltip del barquito: `Modelo`,
     `Estado`, `Sesión`, `Hoy` y `Hermes hoy`.
  2. **Tripulación**: 7 avatares en fila (celdas de 32×32, gap 4; imagen
     `avatars\<slug>.png` a **30 DIP** `HighQuality`), sin nombres visibles.
     **Activo** = aro verde `#3BD98B` de 2 DIP + punto verde de 8 DIP
     abajo-derecha (sin halo). **Reposo** = aro gris `#76889A` de 2 DIP +
     avatar a **opacidad 0.55**. El globito `z²` de 12 DIP se probó y no se lee
     a 30 DIP, por eso se eligió la variante de opacidad (spec v4c). Misma
     lógica de activos (≤5 s, sólo los 7, sin falsos activos; 0 activos = los 7
     atenuados con aro gris). Tooltip por avatar: `Nombre · Rol — activo
     (trabajando hace X)` / `— en reposo · Última actividad: …`.
  3. **PLAN GO compacto**: 3 mini-filas apiladas de 13.5 DIP: label
     `5h`/`Sem`/`Mes` 9.5 `#E3EBF3` (24 DIP), riel **90×4** radio 2 `#374E63`
     con relleno proporcional `max(2, round(90 × min(pct,100)/100, 1))` (0 si
     pct ≤ 0) y `%` **10 Bold** a la derecha (38 DIP). Colores: `5h` teal
     (`#5CE6DA`/`#2DBCB1`), `Sem` verde (`#5AE39A`/`#24C371`), `Mes` ámbar
     (`#F6B93F`/`#ECA92A`); override **70–89,9** → `%` `#F5B544` + relleno
     `#ECA92A`; **≥90** → `%` `#FF7B7B` + relleno `#FF6B6B`; sin dato → `—`
     `#F3F6FA` y sin relleno. `PLAN GO` no es texto visible: tooltip sobre las
     filas con fuente, los 3 `%` + resets (`reinicia 02:53` / día / `30/12`),
     error de Plan Go, `Trabajó durante X` y los pasos/caché de hoy.
  4. **Botón ⇄** 20 × 20 radio 5 al extremo derecho (margen derecho 10): icono
     `#E3BC6B` 14 DIP, hover fondo `#5E7690` + icono `#F2E0B6`, foco borde
     `#EBD5A4` 2 DIP, tooltip `Cambiar a vista tarjeta`; no inicia el arrastre.
     Alterna vía `Set-View`.
- Mismos datos que la Tarjeta y `-Demo` (Sesión/Hoy en tooltips, PLAN GO,
  Hermes hoy, activos ≤ 5 s, 7 fijos, estado global). Sin costo estimado, sin
  `OpenCode` como título, sin emoji (anclas, punto y ⇄ son `Path`/`Ellipse`).

### Botón/menú de cambio de vista y settings

`overlay.settings.json` guarda `"view": "card" | "bar"` (default `"card"`). El
botón **⇄** visible en ambas vistas y el menú contextual `Vista ▸ Tarjeta |
Barra` (tilde en la activa) llaman a la misma rutina `Set-View`: cambia el
contenido y el tamaño al instante (Tarjeta `460 × alto`, Barra `560 × ~44`), aplica
la posición de la vista destino y guarda `view` en el momento (no al cerrar);
no recarga el timer ni los datos y `-Demo` sigue. El botón ⇄ no inicia el
arrastre.

```jsonc
{
  "left": 14, "top": 513,        // alias de la posición de la Tarjeta (compatibilidad)
  "topmost": true, "collapsed": false, "opacity": 0.97,
  "view": "card",                // "card" | "bar"
  "cardLeft": 14, "cardTop": 513,
  "barLeft": null, "barTop": null,  // Barra: horizontal recordado (barLeft); barTop sólo si barAnchor=false
  "barAnchor": true,             // "Anclar sobre la barra de tareas"
  "margenBandeja": 240           // DIP libres a la derecha de la Barra anclada (default 240, 0..1200)
}
```

- **Settings robustos**: al cargar se normalizan tipos: `left/top`,
  `cardLeft/cardTop`, `barLeft/barTop`, `opacity` y `margenBandeja` deben ser
  números finitos (InvariantCulture; cualquier otro tipo/valor cae a su
  default; `margenBandeja` default 240, rango 0..1200); `topmost`, `collapsed` y
  `barAnchor` no booleanos caen a true/false/true; `view` distinto de `bar` cae
  a `card`. JSON inválido no rompe el arranque (se usan los defaults).
- **Posición por vista**: `cardLeft/cardTop` y `barLeft/barTop` se recuerdan por
  separado; al cambiar de vista cada una vuelve a su posición (clampeada al área
  de trabajo si quedó fuera). Migración: si `cardLeft/cardTop` no existen y hay
  `left/top`, se usan esos; al guardar se escriben siempre `left/top` = Tarjeta.
  **Migración v4c**: si el archivo no trae `margenBandeja` (settings de la
  Barra grande 1200×176), se descartan `barLeft/barTop` viejos y la Barra
  vuelve a anclarse al hueco por defecto (`WorkArea.Right − 560 − margenBandeja`).
- **Anclar sobre la barra de tareas** (ítem del menú, checkable, habilitado sólo
  en vista Barra): con `barAnchor=true` la Barra se ubica dentro de la franja de
  la barra de tareas (centrada verticalmente, en el hueco a la izquierda de la
  bandeja: `WorkArea.Right − 560 − margenBandeja`, o `barLeft` si se arrastró);
  el arrastre sólo cambia el horizontal y no desancla. Destildar congela la
  posición actual como manual (`barAnchor=false`) y permite moverla libremente
  (clampeada al WorkArea). Si la barra de tareas está oculta/arriba/de costado,
  la Barra flota 8 DIP arriba del WorkArea. En la Barra, `Colapsar / expandir`
  queda deshabilitado y el doble clic no hace nada; `collapsed` se ignora en la
  Barra y se respeta al volver a la Tarjeta.
- **Topmost**: en vista Barra se reafirma `HWND_TOPMOST` cada 2 s sin activar;
  al hacer clic en la barra de tareas o abrir el menú Inicio el shell puede
  taparla un instante (la barra de tareas activa y el menú Inicio son UI del
  sistema por encima de todo), y en ≤ ~2 s vuelve a quedar arriba al cerrar el
  menú o al volver el foco a una app.
- **Copiar resumen** incluye los `%` de PLAN GO (`Go 5h: …  Semana: …  Mes: …`),
  también desde la Barra. Los tooltips de la Barra cubren los datos que no
  entran (`Modelo`/`Estado`/`Sesión`/`Hoy`/`Hermes hoy` en el barquito, detalle
  por avatar, resets/`Trabajó durante`/pasos y caché en PLAN GO).

### Avatares (`avatars/`)

- Son las **fotos reales de los perfiles de Hermes** de este equipo
  (`%LOCALAPPDATA%\hermes\profiles\<slug>\assets\avatar.png`, 256×256; para
  `default`, `%LOCALAPPDATA%\hermes\assets\avatar.png`), recortadas en círculo y
  reducidas a **PNG RGBA de 128×128 sin aro horneado** (el aro de estado lo pinta
  la app con `Ellipse` encima, igual que antes).
- El repo guarda las miniaturas en `avatars\<slug>.png` (12 archivos: 11 perfiles
  + `generico.png`, ~291 KB en total), **relativas a `overlay.ps1`**: el widget no
  lee `%LOCALAPPDATA%` ni internet en tiempo de ejecución. La Barra las dibuja a
  30 px en la Barra compacta (`HighQuality`; celdas de 32 con aro de 32) y la
  Tarjeta a 34 px.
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
| `assets\` | Emblema: sticker real de Chaco (Going Merry) con transparencia real y borde die-cut blanco, sin metadata: `barquito.png` 128×128 RGBA (Tarjeta 44×44) y `barquito@2x.png` 256×256 RGBA (Barra compacta 30×30); los carga `overlay.ps1` como `BitmapImage` congelado desde `$PSScriptRoot` (~121 KB) |
| `avatars\` | Miniaturas circulares 128×128 (PNG RGBA, sin aro horneado) de los avatares reales de los perfiles Hermes + `generico.png` de fallback; las carga `overlay.ps1` desde su carpeta (~291 KB) |
| `hermes-spend.py` | Helper read-only (Python stdlib) del gasto de Hermes de hoy y perfiles activos; lo invoca `overlay.ps1` cada ~60 s y, en `--crew-activity`, valida nombres/leases/último estado de turno |
| `start-overlay.vbs` | Lanzador sin consola (muestra/expande si ya corre) |
| `watch-opencode.vbs` | Lanzador en modo vigilante (aparece con OpenCode) |
| `autostart.ps1` | Alta/baja del inicio automático |
| `overlay.settings.json` | Posición y preferencias por vista (se crea solo, ignorado por Git): `left`/`top` (alias de la Tarjeta), `topmost`, `collapsed`, `opacity`, `view` (`card` \| `bar`), `cardLeft`/`cardTop`, `barLeft`/`barTop`, `barAnchor`, `margenBandeja` (DIP libres a la derecha de la Barra anclada, default 240) |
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
- **La Barra tapa la bandeja o quiero correrla**: ajustá `margenBandeja`
  (default 240 DIP) en `overlay.settings.json`, o arrastrá la Barra en
  horizontal (se recuerda `barLeft`). Si la barra de tareas está oculta, arriba
  o de costado, la Barra flota 8 DIP sobre el WorkArea (fallback).
- **Un clic en la barra de tareas o abrir el menú Inicio tapa la Barra un
  instante**: la barra de tareas activa y el menú Inicio son UI del shell por
  encima de las ventanas topmost. El widget reafirma `HWND_TOPMOST` cada 2 s
  (`SWP_NOACTIVATE`) y la Barra vuelve arriba en ≤ ~2 s al cerrarse Inicio o al
  volver el foco a una app.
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
