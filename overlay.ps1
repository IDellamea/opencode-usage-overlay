#requires -Version 5.1
<#
  OpenCode Usage Overlay — tema BITÁCORA v3 (spec v3, tarjeta 460 × ~519 DIP)
  ------------------------------------------------------------------------
  Widget flotante siempre-encima con el uso en tiempo real:
    - tokens y costo de la sesión activa y de hoy (panel SESIÓN | HOY)
    - badge "Hermes hoy: N tok" (sin costo estimado de Hermes)
    - medidores del plan Go (5 h / semana / mes) con % y próximo reset
      + leyenda "Trabajó durante X" (leases de turno de la tripulación)
    - TRIPULACIÓN: tira fija de 7 avatares (● Activo / zZ Zzz)
    - dos vistas: Tarjeta 460 x ~517 (spec v3) y Barra COMPACTA EN la barra de
      tareas de Windows (spec v4c, 600 x ~44 DIP: alto de la barra de tareas - 4,
      en el hueco libre a la izquierda de la bandeja, Topmost reafirmado)
    - botón ⇄ visible en ambas vistas (y menú Vista ▸ Tarjeta | Barra); persiste
      "view" y la posición por vista; la Barra anclada arrastra sólo el horizontal
    - emblema = sticker real de Chaco (assets\barquito.png 44x44 en Tarjeta, @2x 30x30 en Barra)

  Sin dependencias: WPF sobre Windows PowerShell.
  Lanzar con start-overlay.vbs (sin consola) o:
    powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File overlay.ps1
#>
param(
  [switch]$Debug,
  [switch]$NoTray,
  [switch]$Demo,
  [switch]$Watch
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- one instance
$script:Mutex = New-Object System.Threading.Mutex($false, 'Local\OpenCodeUsageOverlay')
if (-not $script:Mutex.WaitOne(0)) {
  # ya hay una instancia: pedirle que se muestre y salir
  try {
    $ev = [System.Threading.EventWaitHandle]::OpenExisting('Local\OpenCodeUsageOverlay.Show')
    [void]$ev.Set()
  } catch { }
  exit 0
}

# evento para "mostrate" desde un segundo lanzamiento
$script:ShowEvent = $null
try {
  $script:ShowEvent = [System.Threading.EventWaitHandle]::new(
    $false,
    [System.Threading.EventResetMode]::ManualReset,
    'Local\OpenCodeUsageOverlay.Show')
} catch { }

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Drawing
if (-not $NoTray) { Add-Type -AssemblyName System.Windows.Forms }

try {
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class OcNative {
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
}
'@
  [void][OcNative]::SetProcessDpiAwarenessContext([IntPtr]-4) # PER_MONITOR_AWARE_V2
  $script:HasNative = $true
} catch { $script:HasNative = $false }

# ---------------------------------------------------------------- paths / settings
$script:ConfigDir     = Join-Path $env:USERPROFILE '.config\opencode'
$script:SettingsPath  = Join-Path $PSScriptRoot 'overlay.settings.json'
$script:StatePath     = Join-Path $PSScriptRoot 'overlay.state.json'
$script:DefaultBaseUrl = 'http://127.0.0.1:28894'
$script:BaseUrl       = $script:DefaultBaseUrl
$script:Auth          = $null
$script:OpenCodeExe   = $null
$script:OpenCodeChecked = $false
$script:OpenCodeCliNote = ''
$script:LastServiceRead = [DateTime]::MinValue
$script:ServerNote    = ''

$script:Settings = [ordered]@{
  left      = $null
  top       = $null
  topmost   = $true
  collapsed = $false
  opacity   = 0.97
  view      = 'card'
  cardLeft  = $null
  cardTop   = $null
  barLeft   = $null
  barTop    = $null
  barAnchor = $true
  margenBandeja = 240.0
  plan      = 'go'
}
# D-1: número finito desde settings (InvariantCulture); cualquier otro tipo/valor -> $null
function Get-SettingNumber($v) {
  if ($null -eq $v) { return $null }
  if ($v -is [bool]) { return $null }
  $d = 0.0
  if ($v -is [string]) {
    if (-not [double]::TryParse($v, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $null }
  } elseif ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [single] -or $v -is [decimal]) {
    try { $d = [double]$v } catch { return $null }
  } else {
    return $null
  }
  if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $null }
  return $d
}
if (Test-Path $script:SettingsPath) {
  try {
    $saved = Get-Content $script:SettingsPath -Raw | ConvertFrom-Json
    foreach ($k in @($script:Settings.Keys)) {
      if ($null -ne $saved.$k) { $script:Settings[$k] = $saved.$k }
    }
    # migración v4c: los settings anteriores (sin "margenBandeja") guardaban barLeft/barTop de la barra
    # grande 1200x176; la Barra compacta vuelve a anclarse por defecto al hueco de la barra de tareas.
    if (-not ($saved.PSObject.Properties.Name -contains 'margenBandeja')) {
      $script:Settings.barLeft = $null
      $script:Settings.barTop = $null
    }
  } catch { }
}
# normalización de tipos (D-1): un valor con tipo inválido cae a su default y nunca rompe el arranque
foreach ($k in @('left','top','cardLeft','cardTop','barLeft','barTop')) {
  $script:Settings[$k] = Get-SettingNumber $script:Settings[$k]
}
if (-not ($script:Settings.topmost -is [bool]))   { $script:Settings.topmost = $true }
if (-not ($script:Settings.collapsed -is [bool])) { $script:Settings.collapsed = $false }
if (-not ($script:Settings.barAnchor -is [bool])) { $script:Settings.barAnchor = $true }
$op = Get-SettingNumber $script:Settings.opacity
if ($null -eq $op -or $op -lt 0 -or $op -gt 1) { $op = 0.97 }
$script:Settings.opacity = $op
# margenBandeja (DIP a la derecha de la Barra, para no tapar la bandeja): número finito 0..1200, default 240
$mb = Get-SettingNumber $script:Settings.margenBandeja
if ($null -eq $mb -or $mb -lt 0 -or $mb -gt 1200) { $mb = 240.0 }
$script:Settings.margenBandeja = $mb
# migración: instalaciones viejas solo tienen left/top (= posición de la Tarjeta, spec v3h §10.3)
if ($null -eq $script:Settings.cardLeft -and $null -ne $script:Settings.left) { $script:Settings.cardLeft = $script:Settings.left }
if ($null -eq $script:Settings.cardTop  -and $null -ne $script:Settings.top)  { $script:Settings.cardTop  = $script:Settings.top }
if ([string]$script:Settings.view -ne 'bar') { $script:Settings.view = 'card' }
# plan elegido (selector Go/Claude/ChatGPT): se normaliza a minúsculas; cualquier otro tipo/valor -> 'go'
$plRaw = $script:Settings.plan
if (-not ($plRaw -is [string])) { $plRaw = 'go' }
$plRaw = $plRaw.Trim().ToLowerInvariant()
if (@('go', 'claude', 'chatgpt') -notcontains $plRaw) { $plRaw = 'go' }
$script:Settings.plan = $plRaw

function Save-Settings {
  try {
    # left/top se mantienen como alias de la posición de la Tarjeta (compatibilidad)
    if ($null -ne $script:Settings.cardLeft) {
      $script:Settings.left = $script:Settings.cardLeft
      $script:Settings.top  = $script:Settings.cardTop
    }
    $script:Settings | ConvertTo-Json -Depth 4 | Set-Content $script:SettingsPath -Encoding UTF8
  } catch { }
}

# ---------------------------------------------------------------- server / auth
# Acepta SOLO URLs loopback http(s) con puerto numérico, sin userinfo/path/query/fragment.
# Se usa como destino del header Authorization (Basic con la password de service.json).
function Test-LoopbackBaseUrl([string]$u) {
  if (-not $u) { return $null }
  $m = [regex]::Match($u, '^(https?)://(127\.0\.0\.1|localhost|\[::1\]):(\d{1,5})/?$')
  if (-not $m.Success) { return $null }
  $port = 0
  if (-not [int]::TryParse($m.Groups[3].Value, [ref]$port)) { return $null }
  if ($port -lt 1 -or $port -gt 65535) { return $null }
  return "$($m.Groups[1].Value)://$($m.Groups[2].Value):$port"
}

function Find-OpenCodeCli {
  if ($script:OpenCodeChecked) { return $script:OpenCodeExe }
  $script:OpenCodeChecked = $true
  try {
    $cmd = Get-Command opencode -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and $cmd.Source) { $script:OpenCodeExe = [string]$cmd.Source }
  } catch { }
  if (-not $script:OpenCodeExe) { $script:OpenCodeCliNote = 'opencode CLI no está en PATH' }
  return $script:OpenCodeExe
}

function Read-ServiceAuth {
  $script:LastServiceRead = Get-Date
  try {
    $svc = Get-Content (Join-Path $script:ConfigDir 'service.json') -Raw -ErrorAction Stop | ConvertFrom-Json
    if ($svc.password) {
      $script:Auth = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("opencode:$($svc.password)"))
      $script:ServerNote = ''
    } else {
      $script:Auth = $null
      $script:ServerNote = 'service.json sin password'
    }
  } catch {
    $script:Auth = $null
    $script:ServerNote = 'falta service.json'
  }
}

function Set-ServerFromInfo($info) {
  if ($null -eq $info) { return $false }
  $urls = @($info.urls)
  if ($urls.Count -lt 1) { return $false }
  $valid = Test-LoopbackBaseUrl ([string]$urls[0])
  if (-not $valid) { return $false }
  $script:BaseUrl = $valid
  return $true
}

function Resolve-Server {
  Read-ServiceAuth
  $resolved = $false
  $exe = Find-OpenCodeCli
  if ($exe) {
    try {
      $info = & $exe api get /api/info 2>$null | Out-String | ConvertFrom-Json
      $resolved = Set-ServerFromInfo $info
    } catch { }
  }
  # si no hay CLI en PATH (o falló), leer /api/info por HTTP contra la URL loopback actual
  if (-not $resolved -and $script:Auth) {
    try {
      $info = Invoke-RestMethod -Uri ($script:BaseUrl + '/api/info') -Headers @{ Authorization = $script:Auth } -TimeoutSec 4
      [void](Set-ServerFromInfo $info)
    } catch { }
  }
}
Resolve-Server

function Invoke-OC {
  param([string]$Path, [int]$Timeout = 8)
  if (-not $script:Auth) { throw 'sin credencial local' }
  Invoke-RestMethod -Uri ($script:BaseUrl + $Path) -Headers @{ Authorization = $script:Auth } -TimeoutSec $Timeout
}

# ---------------------------------------------------------------- formatting
$inv = [Globalization.CultureInfo]::InvariantCulture
function Fmt-Tokens([double]$n) {
  if ($n -ge 1e9)      { return [string]::Format($inv, '{0:N2} B', $n / 1e9) }
  elseif ($n -ge 1e6)  { return [string]::Format($inv, '{0:N2} M', $n / 1e6) }
  elseif ($n -ge 1e3)  { return [string]::Format($inv, '{0:N1} k', $n / 1e3) }
  else                 { return [string]::Format($inv, '{0:N0}', $n) }
}
function Fmt-Usd([double]$n) {
  if ($n -le 0) { return '$0.00' }
  if ($n -lt 0.01) { return '<$0.01' }
  return [string]::Format($inv, '${0:N2}', $n)
}
function Fmt-Reset([string]$iso, [string]$kind) {
  # sin prefijo: HH:mm (5 h) · día ("dom") · dd/MM · dd/MM HH:mm (spec v3 §6)
  try {
    $d = [DateTimeOffset]::Parse($iso, $inv).ToLocalTime()
    switch ($kind) {
      'rolling' { return $d.ToString('HH:mm', $inv) }
      'weekly'  { $days = @('dom','lun','mar','mié','jue','vie','sáb'); return $days[[int]$d.DayOfWeek] }
      'monthly' { return $d.ToString('dd/MM', $inv) }
      default   { return $d.ToString('dd/MM HH:mm', $inv) }
    }
  } catch { return '' }
}
function Get-BarColor([double]$pct) {
  # relleno de barra y glow (spec v3 §5.7): <70 menta · 70-89,9 ámbar · >=90 coral
  if ($pct -ge 90) { return [Windows.Media.Color]::FromRgb(0xFF, 0x6B, 0x6B) }
  if ($pct -ge 70) { return [Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44) }
  return [Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B)
}
function Get-PctColor([double]$pct) {
  if ($pct -ge 90) { return [Windows.Media.Color]::FromRgb(0xFF, 0x6B, 0x6B) }
  if ($pct -ge 70) { return [Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44) }
  return [Windows.Media.Color]::FromRgb(0x56, 0xE4, 0xA6)
}
function Fmt-Pct([double]$pct) {
  if ($pct -lt 0) { $pct = 0 } elseif ($pct -gt 100) { $pct = 100 }
  if ($pct -lt 10) { return [string]::Format($inv, '{0:N1}%', $pct) }
  return [string]::Format($inv, '{0:N0}%', $pct)
}
function Brush([Windows.Media.Color]$c) { return [Windows.Media.SolidColorBrush]::new($c) }
function HexColor([string]$h) {
  $h = $h.TrimStart('#')
  return [Windows.Media.Color]::FromRgb(
    [Convert]::ToByte($h.Substring(0, 2), 16),
    [Convert]::ToByte($h.Substring(2, 2), 16),
    [Convert]::ToByte($h.Substring(4, 2), 16))
}
# Emblema (sticker real de Chaco, spec v4h §6.1): assets\barquito.png / barquito@2x.png desde $PSScriptRoot, congelado
$script:AssetsDir = Join-Path $PSScriptRoot 'assets'
$script:EmblemCache = @{}
function Get-EmblemBitmap([string]$name) {
  if ($script:EmblemCache.ContainsKey($name)) { return $script:EmblemCache[$name] }
  $p = Join-Path $script:AssetsDir $name
  $bmp = $null
  if (Test-Path -LiteralPath $p) {
    try {
      $bmp = New-Object Windows.Media.Imaging.BitmapImage
      $fs = [System.IO.File]::OpenRead($p)
      try {
        $bmp.BeginInit()
        $bmp.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.CreateOptions = [Windows.Media.Imaging.BitmapCreateOptions]::IgnoreColorProfile
        $bmp.StreamSource = $fs
        $bmp.EndInit()
      } finally { $fs.Close() }
      $bmp.Freeze()
    } catch { $bmp = $null }
  }
  $script:EmblemCache[$name] = $bmp
  return $bmp
}

# ---------------------------------------------------------------- XAML (spec v3 · tarjeta 460 DIP)
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="BITÁCORA"
        Width="460"
        SizeToContent="Height"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        ShowInTaskbar="False"
        ResizeMode="NoResize"
        Topmost="True"
        UseLayoutRounding="True"
        SnapsToDevicePixels="True"
        FontFamily="Segoe UI">
  <Grid x:Name="Host">
  <Border x:Name="Root" CornerRadius="20" Background="#0F171F" BorderBrush="#2B3947" BorderThickness="1">
    <Border.Effect>
      <DropShadowEffect BlurRadius="30" ShadowDepth="0" Opacity="0.50" Color="#FF000000"/>
    </Border.Effect>
    <StackPanel>
      <Border Height="54" CornerRadius="19,19,0,0" Background="#0B1218" BorderBrush="#22303C" BorderThickness="0,0,0,1">
        <Grid>
          <Border Width="34" Height="4" CornerRadius="2" Background="#3B4B5B" VerticalAlignment="Center" HorizontalAlignment="Center"/>
          <StackPanel Orientation="Vertical" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,11,0">
            <Border x:Name="PlanSwitch" Width="24" Height="24" CornerRadius="7" Background="Transparent"
                    Margin="0,0,0,2" ToolTip="Cambiar plan: Go → Claude → ChatGPT" Cursor="Hand">
              <Viewbox Width="15" Height="15" HorizontalAlignment="Center" VerticalAlignment="Center">
                <Canvas x:Name="PlanIconCanvas" Width="16" Height="16">
                  <Path Data="M 8,2.4 L 13.3,5.2 L 8,8.0 L 2.7,5.2 Z" Stroke="#E3BC6B" StrokeThickness="1.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                  <Path Data="M 2.7,8.1 L 8,10.9 L 13.3,8.1" Stroke="#E3BC6B" StrokeThickness="1.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                  <Path Data="M 2.7,10.9 L 8,13.7 L 13.3,10.9" Stroke="#E3BC6B" StrokeThickness="1.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                </Canvas>
              </Viewbox>
            </Border>
            <Border x:Name="ViewSwitch" Width="24" Height="24" CornerRadius="7" Background="Transparent"
                    ToolTip="Cambiar a vista barra" Cursor="Hand">
              <Viewbox Width="16" Height="16" HorizontalAlignment="Center" VerticalAlignment="Center">
                <Canvas x:Name="ViewIconCanvas" Width="16" Height="16">
                  <Path Data="M 2.4,5.6 L 12.6,5.6" Stroke="#E3BC6B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                  <Path Data="M 10.2,3.2 L 12.9,5.6 L 10.2,8.0" Stroke="#E3BC6B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                  <Path Data="M 13.6,10.4 L 3.4,10.4" Stroke="#E3BC6B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                  <Path Data="M 5.8,8.0 L 3.1,10.4 L 5.8,12.8" Stroke="#E3BC6B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                </Canvas>
              </Viewbox>
            </Border>
          </StackPanel>
        </Grid>
      </Border>
      <StackPanel x:Name="Details" Margin="20,14,20,12">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <Image x:Name="Emblem" Width="44" Height="44" VerticalAlignment="Center" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="10,0,10,0">
            <TextBlock x:Name="TitleText" Text="BITÁCORA" FontFamily="Segoe UI" FontSize="23" FontWeight="Bold" Foreground="#E8B44A" HorizontalAlignment="Left"/>
            <TextBlock x:Name="ModelText" Text="conectando…" FontFamily="Segoe UI" FontSize="13" Foreground="#AEBDCB" Margin="1,1,0,0" TextTrimming="CharacterEllipsis"/>
            <WrapPanel x:Name="ActiveModelsPanel" Orientation="Horizontal" Margin="1,4,0,0" Visibility="Collapsed"/>
          </StackPanel>
          <Border x:Name="StatusPill" Grid.Column="2" CornerRadius="16" Height="32" Background="#18212A" BorderBrush="#5C6B7A" BorderThickness="1" VerticalAlignment="Center" Padding="12,0,14,0">
            <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
              <Viewbox x:Name="StatusAnchorBox" Width="15" Height="15" VerticalAlignment="Center" Visibility="Collapsed">
                <Canvas Width="16" Height="16">
                  <Ellipse Canvas.Left="5.9" Canvas.Top="1.1" Width="4.2" Height="4.2" Stroke="#F7E3B0" StrokeThickness="1.4"/>
                  <Path Data="M 8,5.2 L 8,13.6" Stroke="#F7E3B0" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                  <Path Data="M 4.6,6.5 L 11.4,6.5" Stroke="#F7E3B0" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                  <Path Data="M 2.5,10.3 C 2.9,12.8 5.1,14.5 8,14.5 C 10.9,14.5 13.1,12.8 13.5,10.3" Stroke="#F7E3B0" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                  <Path Data="M 2.5,10.3 L 1.2,9.4 M 13.5,10.3 L 14.8,9.4" Stroke="#F7E3B0" StrokeThickness="1.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                </Canvas>
              </Viewbox>
              <Ellipse x:Name="StatusDot" Width="7" Height="7" Fill="#3BD98B" VerticalAlignment="Center" Margin="0,0,7,0"/>
              <TextBlock x:Name="StatusText" Text="—" FontSize="13" FontWeight="SemiBold" Foreground="#F0F4F8" VerticalAlignment="Center"/>
            </StackPanel>
          </Border>
        </Grid>

        <Border x:Name="StatsPanel" Margin="0,14,0,0" CornerRadius="14" Background="#141D26" BorderBrush="#8A6E3C" BorderThickness="1" Padding="16,10,16,10">
          <Grid>
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="1"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <StackPanel Grid.Column="0">
              <TextBlock x:Name="LabelSession" Text="SESIÓN" FontSize="11.5" FontWeight="SemiBold" Foreground="#E3BC6B"/>
              <StackPanel Orientation="Horizontal" Margin="0,1,0,0">
                <TextBlock x:Name="SessionTokens" Text="—" FontFamily="Segoe UI" FontSize="25" FontWeight="Bold" Foreground="#F3F6FA"/>
                <TextBlock x:Name="SessionCost" Text="—" FontFamily="Segoe UI" FontSize="14" Foreground="#8B9BAC" VerticalAlignment="Bottom" Margin="8,0,0,4"/>
              </StackPanel>
              <Border x:Name="HermesBadge" HorizontalAlignment="Left" Margin="0,8,0,0" CornerRadius="11" Height="24" Background="#1C2631" BorderBrush="#6E5B37" BorderThickness="1" Padding="7,0,11,0">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                  <Viewbox Width="14" Height="14" VerticalAlignment="Center">
                    <Canvas Width="14" Height="14">
                      <Ellipse Canvas.Left="1.2" Canvas.Top="1.2" Width="11.6" Height="11.6" Stroke="#EBD5A4" StrokeThickness="1.25"/>
                      <Path Data="M 9.8,4.2 L 8.4,8.0 L 6.0,5.6 Z" Fill="#EBD5A4"/>
                      <Ellipse Canvas.Left="6.2" Canvas.Top="6.2" Width="1.6" Height="1.6" Fill="#EBD5A4"/>
                    </Canvas>
                  </Viewbox>
                  <TextBlock x:Name="HermesBadgeText" Text="Hermes hoy: sin datos" FontSize="12" Foreground="#8B9BAC" VerticalAlignment="Center" Margin="6,0,0,0"/>
                </StackPanel>
              </Border>
            </StackPanel>
            <Border Grid.Column="1" Width="1" Background="#6F5A33" Margin="0,5,0,5"/>
            <Grid Grid.Column="2" Margin="16,0,0,0">
              <StackPanel>
                <TextBlock x:Name="LabelToday" Text="HOY" FontSize="11.5" FontWeight="SemiBold" Foreground="#E3BC6B"/>
                <StackPanel Orientation="Horizontal" Margin="0,1,0,0">
                  <TextBlock x:Name="TodayTokens" Text="—" FontFamily="Segoe UI" FontSize="25" FontWeight="Bold" Foreground="#F3F6FA"/>
                  <TextBlock x:Name="TodayCost" Text="—" FontFamily="Segoe UI" FontSize="14" Foreground="#8B9BAC" VerticalAlignment="Bottom" Margin="8,0,0,4"/>
                </StackPanel>
              </StackPanel>
            </Grid>
          </Grid>
        </Border>

        <Grid Margin="0,15,0,0">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock x:Name="GoTitle" Text="PLAN GO" FontSize="13" FontWeight="Bold" Foreground="#E8B44A" VerticalAlignment="Center"/>
          <TextBlock x:Name="WorkLegend" Grid.Column="1" Text="" FontSize="12.5" Foreground="#AEBDCB" VerticalAlignment="Center" Visibility="Collapsed" ToolTip="Tiempo del turno activo más antiguo de la tripulación (lease de Hermes)"/>
        </Grid>
        <StackPanel x:Name="Meters" Margin="0,9,0,0">
          <Grid x:Name="MeterRow0" Margin="0,0,0,9">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="58"/><ColumnDefinition Width="*"/><ColumnDefinition Width="52"/><ColumnDefinition Width="66"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="MeterLbl0" Text="5 h" FontSize="13" Foreground="#F3F6FA" VerticalAlignment="Center"/>
            <Border x:Name="TrackRolling" Grid.Column="1" Height="8" CornerRadius="4" Background="#263441" VerticalAlignment="Center" Margin="0,0,10,0">
              <Border x:Name="BarRolling" Width="0" Height="8" CornerRadius="4" HorizontalAlignment="Left" Background="#3BD98B">
                <Border.Effect><DropShadowEffect BlurRadius="7" ShadowDepth="0" Opacity="0.5" Color="#FF3BD98B"/></Border.Effect>
              </Border>
            </Border>
            <TextBlock x:Name="PctRolling" Grid.Column="2" Text="—" FontSize="13" FontWeight="Bold" Foreground="#56E4A6" VerticalAlignment="Center" TextAlignment="Right"/>
            <StackPanel x:Name="ResetBoxRolling" Grid.Column="3" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
              <Viewbox Width="12" Height="12" VerticalAlignment="Center">
                <Canvas Width="12" Height="12">
                  <Ellipse Canvas.Left="1.1" Canvas.Top="1.1" Width="9.8" Height="9.8" Stroke="#8B9BAC" StrokeThickness="1.2"/>
                  <Path Data="M 6,3.5 L 6,6.2 L 8.0,7.5" Stroke="#8B9BAC" StrokeThickness="1.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                </Canvas>
              </Viewbox>
              <TextBlock x:Name="ResetRolling" Text="" FontSize="12" Foreground="#8B9BAC" VerticalAlignment="Center" Margin="5,0,0,0"/>
            </StackPanel>
          </Grid>
          <Grid x:Name="MeterRow1" Margin="0,0,0,9">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="58"/><ColumnDefinition Width="*"/><ColumnDefinition Width="52"/><ColumnDefinition Width="66"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="MeterLbl1" Text="Semana" FontSize="13" Foreground="#F3F6FA" VerticalAlignment="Center"/>
            <Border x:Name="TrackWeekly" Grid.Column="1" Height="8" CornerRadius="4" Background="#263441" VerticalAlignment="Center" Margin="0,0,10,0">
              <Border x:Name="BarWeekly" Width="0" Height="8" CornerRadius="4" HorizontalAlignment="Left" Background="#3BD98B">
                <Border.Effect><DropShadowEffect BlurRadius="7" ShadowDepth="0" Opacity="0.5" Color="#FF3BD98B"/></Border.Effect>
              </Border>
            </Border>
            <TextBlock x:Name="PctWeekly" Grid.Column="2" Text="—" FontSize="13" FontWeight="Bold" Foreground="#56E4A6" VerticalAlignment="Center" TextAlignment="Right"/>
            <StackPanel x:Name="ResetBoxWeekly" Grid.Column="3" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
              <Viewbox Width="12" Height="12" VerticalAlignment="Center">
                <Canvas Width="12" Height="12">
                  <Path Data="M 2.4,2.7 L 9.6,2.7 C 10.2,2.7 10.7,3.2 10.7,3.8 L 10.7,9.6 C 10.7,10.2 10.2,10.7 9.6,10.7 L 2.4,10.7 C 1.8,10.7 1.3,10.2 1.3,9.6 L 1.3,3.8 C 1.3,3.2 1.8,2.7 2.4,2.7 Z" Stroke="#8B9BAC" StrokeThickness="1.15" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                  <Path Data="M 1.5,5.1 L 10.5,5.1" Stroke="#8B9BAC" StrokeThickness="1.1" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                  <Path Data="M 3.8,1.4 L 3.8,3.4 M 8.2,1.4 L 8.2,3.4" Stroke="#8B9BAC" StrokeThickness="1.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                </Canvas>
              </Viewbox>
              <TextBlock x:Name="ResetWeekly" Text="" FontSize="12" Foreground="#8B9BAC" VerticalAlignment="Center" Margin="5,0,0,0"/>
            </StackPanel>
          </Grid>
          <Grid x:Name="MeterRow2">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="58"/><ColumnDefinition Width="*"/><ColumnDefinition Width="52"/><ColumnDefinition Width="66"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="MeterLbl2" Text="Mes" FontSize="13" Foreground="#F3F6FA" VerticalAlignment="Center"/>
            <Border x:Name="TrackMonthly" Grid.Column="1" Height="8" CornerRadius="4" Background="#263441" VerticalAlignment="Center" Margin="0,0,10,0">
              <Border x:Name="BarMonthly" Width="0" Height="8" CornerRadius="4" HorizontalAlignment="Left" Background="#3BD98B">
                <Border.Effect><DropShadowEffect BlurRadius="7" ShadowDepth="0" Opacity="0.5" Color="#FF3BD98B"/></Border.Effect>
              </Border>
            </Border>
            <TextBlock x:Name="PctMonthly" Grid.Column="2" Text="—" FontSize="13" FontWeight="Bold" Foreground="#56E4A6" VerticalAlignment="Center" TextAlignment="Right"/>
            <StackPanel x:Name="ResetBoxMonthly" Grid.Column="3" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
              <Viewbox Width="12" Height="12" VerticalAlignment="Center">
                <Canvas Width="12" Height="12">
                  <Path Data="M 2.4,2.7 L 9.6,2.7 C 10.2,2.7 10.7,3.2 10.7,3.8 L 10.7,9.6 C 10.7,10.2 10.2,10.7 9.6,10.7 L 2.4,10.7 C 1.8,10.7 1.3,10.2 1.3,9.6 L 1.3,3.8 C 1.3,3.2 1.8,2.7 2.4,2.7 Z" Stroke="#8B9BAC" StrokeThickness="1.15" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
                  <Path Data="M 1.5,5.1 L 10.5,5.1" Stroke="#8B9BAC" StrokeThickness="1.1" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                  <Path Data="M 3.8,1.4 L 3.8,3.4 M 8.2,1.4 L 8.2,3.4" Stroke="#8B9BAC" StrokeThickness="1.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                </Canvas>
              </Viewbox>
              <TextBlock x:Name="ResetMonthly" Text="" FontSize="12" Foreground="#8B9BAC" VerticalAlignment="Center" Margin="5,0,0,0"/>
            </StackPanel>
          </Grid>
        </StackPanel>

        <Border Height="1" Background="#22303C" Margin="0,13,0,0"/>

        <Grid Margin="0,14,0,0">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock Text="TRIPULACIÓN" FontSize="13" FontWeight="Bold" Foreground="#E8B44A" VerticalAlignment="Center"/>
          <TextBlock x:Name="CrewCount" Grid.Column="1" Text="7 agentes" FontSize="12.5" Foreground="#AEBDCB" VerticalAlignment="Center"/>
        </Grid>
        <Border x:Name="CrewStrip" Margin="0,9,0,0" CornerRadius="14" Background="#141D26" BorderBrush="#22303C" BorderThickness="1" Padding="8,8,8,9">
          <Grid x:Name="CrewGrid">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
          </Grid>
        </Border>

        <Border Height="1" Background="#22303C" Margin="0,13,0,0"/>
        <Grid Margin="0,9,0,0">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <Viewbox Width="14" Height="14" VerticalAlignment="Center">
              <Canvas Width="16" Height="16">
                <Ellipse Canvas.Left="5.9" Canvas.Top="1.1" Width="4.2" Height="4.2" Stroke="#B9A16B" StrokeThickness="1.4"/>
                <Path Data="M 8,5.2 L 8,13.6" Stroke="#B9A16B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                <Path Data="M 4.6,6.5 L 11.4,6.5" Stroke="#B9A16B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                <Path Data="M 2.5,10.3 C 2.9,12.8 5.1,14.5 8,14.5 C 10.9,14.5 13.1,12.8 13.5,10.3" Stroke="#B9A16B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                <Path Data="M 2.5,10.3 L 1.2,9.4 M 13.5,10.3 L 14.8,9.4" Stroke="#B9A16B" StrokeThickness="1.4" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
              </Canvas>
            </Viewbox>
            <TextBlock x:Name="Footnote" Text=" " FontSize="12.5" Foreground="#8B9BAC" VerticalAlignment="Center" Margin="7,0,0,0" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
          <Viewbox Grid.Column="1" Width="16" Height="16" VerticalAlignment="Center">
            <Canvas Width="16" Height="16">
              <Ellipse Canvas.Left="1.1" Canvas.Top="1.1" Width="13.8" Height="13.8" Stroke="#B9A16B" StrokeThickness="1.1"/>
              <Path Data="M 8,2.2 L 9.2,6.8 L 13.8,8 L 9.2,9.2 L 8,13.8 L 6.8,9.2 L 2.2,8 L 6.8,6.8 Z" Fill="#B9A16B"/>
              <Path Data="M 8,4.9 L 8.8,7.2 L 11.1,8 L 8.8,8.8 L 8,11.1 L 7.2,8.8 L 4.9,8 L 7.2,7.2 Z" Fill="#0F171F"/>
            </Canvas>
          </Viewbox>
        </Grid>
      </StackPanel>
    </StackPanel>
  </Border>
  <Border x:Name="BarRoot" Width="600" Height="44" CornerRadius="11" BorderBrush="#738799" BorderThickness="1" Visibility="Collapsed">
    <Border.Background>
      <LinearGradientBrush StartPoint="0.5,0" EndPoint="0.5,1">
        <GradientStop Color="#1B2C3F" Offset="0"/>
        <GradientStop Color="#151F2C" Offset="0.55"/>
        <GradientStop Color="#0E1823" Offset="1"/>
      </LinearGradientBrush>
    </Border.Background>
    <Grid>
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="Auto"/>
        <ColumnDefinition Width="Auto"/>
        <ColumnDefinition Width="Auto"/>
        <ColumnDefinition Width="Auto"/>
        <ColumnDefinition Width="Auto"/>
        <ColumnDefinition Width="Auto"/>
        <ColumnDefinition Width="*"/>
        <ColumnDefinition Width="Auto"/>
      </Grid.ColumnDefinitions>
      <Grid x:Name="BarBrand" Grid.Column="0" Width="32" Height="32" Margin="12,0,0,0" Background="Transparent" VerticalAlignment="Center">
        <Image x:Name="BarEmblem" Width="30" Height="30" Stretch="Uniform" HorizontalAlignment="Left" VerticalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality"/>
        <Ellipse x:Name="BarStatusDot" Width="9" Height="9" Fill="#3BD98B" Stroke="#0E1823" StrokeThickness="1.4" HorizontalAlignment="Left" VerticalAlignment="Bottom" Margin="21,0,0,1"/>
      </Grid>
      <Border Grid.Column="1" Width="1" Height="26" Background="#44586C" Margin="10,0,10,0" VerticalAlignment="Center"/>
      <StackPanel x:Name="BarCrewRow" Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center"/>
      <Border Grid.Column="3" Width="1" Height="26" Background="#44586C" Margin="10,0,10,0" VerticalAlignment="Center"/>
      <Grid x:Name="BarPlan" Grid.Column="4" VerticalAlignment="Center" Background="Transparent">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <TextBlock x:Name="BarPlanInitial" Grid.Column="0" Text="G" FontFamily="Segoe UI" FontSize="10" FontWeight="Bold" Foreground="#E8B44A" VerticalAlignment="Center" Margin="0,0,6,0"/>
        <StackPanel Grid.Column="1" VerticalAlignment="Center">
          <Grid x:Name="BarRow0" Height="13.5">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="24"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="BarLbl0" Text="5h" FontFamily="Segoe UI" FontSize="9.5" Foreground="#E3EBF3" VerticalAlignment="Center"/>
            <Border x:Name="BarTrack0" Grid.Column="1" Width="90" Height="4" CornerRadius="2" Background="#374E63" VerticalAlignment="Center" Margin="0,0,6,0">
              <Border x:Name="BarFill0" Width="0" Height="4" CornerRadius="2" HorizontalAlignment="Left" Background="#2DBCB1"/>
            </Border>
            <TextBlock x:Name="BarPct0" Grid.Column="2" Width="38" Text="—" FontFamily="Segoe UI" FontSize="10" FontWeight="Bold" Foreground="#5CE6DA" VerticalAlignment="Center" TextAlignment="Right"/>
          </Grid>
          <Grid x:Name="BarRow1" Height="13.5">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="24"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="BarLbl1" Text="Sem" FontFamily="Segoe UI" FontSize="9.5" Foreground="#E3EBF3" VerticalAlignment="Center"/>
            <Border x:Name="BarTrack1" Grid.Column="1" Width="90" Height="4" CornerRadius="2" Background="#374E63" VerticalAlignment="Center" Margin="0,0,6,0">
              <Border x:Name="BarFill1" Width="0" Height="4" CornerRadius="2" HorizontalAlignment="Left" Background="#24C371"/>
            </Border>
            <TextBlock x:Name="BarPct1" Grid.Column="2" Width="38" Text="—" FontFamily="Segoe UI" FontSize="10" FontWeight="Bold" Foreground="#5AE39A" VerticalAlignment="Center" TextAlignment="Right"/>
          </Grid>
          <Grid x:Name="BarRow2" Height="13.5">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="24"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="BarLbl2" Text="Mes" FontFamily="Segoe UI" FontSize="9.5" Foreground="#E3EBF3" VerticalAlignment="Center"/>
            <Border x:Name="BarTrack2" Grid.Column="1" Width="90" Height="4" CornerRadius="2" Background="#374E63" VerticalAlignment="Center" Margin="0,0,6,0">
              <Border x:Name="BarFill2" Width="0" Height="4" CornerRadius="2" HorizontalAlignment="Left" Background="#ECA92A"/>
            </Border>
            <TextBlock x:Name="BarPct2" Grid.Column="2" Width="38" Text="—" FontFamily="Segoe UI" FontSize="10" FontWeight="Bold" Foreground="#F6B93F" VerticalAlignment="Center" TextAlignment="Right"/>
          </Grid>
        </StackPanel>
      </Grid>
      <Border Grid.Column="5" Width="1" Height="26" Background="#44586C" Margin="10,0,10,0" VerticalAlignment="Center"/>
      <StackPanel Grid.Column="7" Orientation="Horizontal" VerticalAlignment="Center" HorizontalAlignment="Right" Margin="0,0,10,0">
        <Border x:Name="BarPlanSwitch" Width="20" Height="20" CornerRadius="5" Background="Transparent" BorderThickness="0" Margin="0,0,2,0" VerticalAlignment="Center" ToolTip="Cambiar plan: Go → Claude → ChatGPT" Cursor="Hand">
          <Viewbox Width="13" Height="13" HorizontalAlignment="Center" VerticalAlignment="Center">
            <Canvas x:Name="BarPlanIconCanvas" Width="16" Height="16">
              <Path Data="M 8,2.4 L 13.3,5.2 L 8,8.0 L 2.7,5.2 Z" Stroke="#E3BC6B" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
              <Path Data="M 2.7,8.1 L 8,10.9 L 13.3,8.1" Stroke="#E3BC6B" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
              <Path Data="M 2.7,10.9 L 8,13.7 L 13.3,10.9" Stroke="#E3BC6B" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
            </Canvas>
          </Viewbox>
        </Border>
        <Border x:Name="BarViewSwitch" Width="20" Height="20" CornerRadius="5" Background="Transparent" BorderThickness="0" VerticalAlignment="Center" ToolTip="Cambiar a vista tarjeta" Cursor="Hand">
          <Viewbox Width="14" Height="14" HorizontalAlignment="Center" VerticalAlignment="Center">
            <Canvas x:Name="BarViewIconCanvas" Width="16" Height="16">
              <Path Data="M 2.4,5.6 L 12.6,5.6" Stroke="#E3BC6B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
              <Path Data="M 10.2,3.2 L 12.9,5.6 L 10.2,8.0" Stroke="#E3BC6B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
              <Path Data="M 13.6,10.4 L 3.4,10.4" Stroke="#E3BC6B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
              <Path Data="M 5.8,8.0 L 3.1,10.4 L 5.8,12.8" Stroke="#E3BC6B" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
            </Canvas>
          </Viewbox>
        </Border>
      </StackPanel>
    </Grid>
  </Border>
  </Grid>
</Window>
'@

$win = [Windows.Markup.XamlReader]::Parse($xaml)

# ---------------------------------------------------------------- elements
$Root            = $win.FindName('Root')
$Details         = $win.FindName('Details')
$Emblem          = $win.FindName('Emblem')
$ModelText       = $win.FindName('ModelText')
$ViewSwitch      = $win.FindName('ViewSwitch')
$ViewIconCanvas  = $win.FindName('ViewIconCanvas')
$StatusPill      = $win.FindName('StatusPill')
$StatusAnchorBox = $win.FindName('StatusAnchorBox')
$StatusDot       = $win.FindName('StatusDot')
$StatusText      = $win.FindName('StatusText')
$StatsPanel      = $win.FindName('StatsPanel')
$LabelSession    = $win.FindName('LabelSession')
$SessionTokens   = $win.FindName('SessionTokens')
$SessionCost     = $win.FindName('SessionCost')
$LabelToday      = $win.FindName('LabelToday')
$TodayTokens     = $win.FindName('TodayTokens')
$TodayCost       = $win.FindName('TodayCost')
$HermesBadge     = $win.FindName('HermesBadge')
$HermesBadgeText = $win.FindName('HermesBadgeText')
$GoTitle         = $win.FindName('GoTitle')
$WorkLegend      = $win.FindName('WorkLegend')
$Meters          = $win.FindName('Meters')
$CrewCount       = $win.FindName('CrewCount')
$CrewStrip       = $win.FindName('CrewStrip')
$CrewGrid        = $win.FindName('CrewGrid')
$Footnote        = $win.FindName('Footnote')

# Vista Barra compacta (spec v4c, 600 x ~44 DIP dentro de la barra de tareas): elementos
$BarRoot           = $win.FindName('BarRoot')
$BarEmblem         = $win.FindName('BarEmblem')
$BarBrand          = $win.FindName('BarBrand')
$BarStatusDot      = $win.FindName('BarStatusDot')
$BarCrewRow        = $win.FindName('BarCrewRow')
$BarPlan           = $win.FindName('BarPlan')
$BarViewSwitch     = $win.FindName('BarViewSwitch')
$BarViewIconCanvas = $win.FindName('BarViewIconCanvas')
# Selector de plan (Go / Claude / ChatGPT) y modelos activos de la tripulación
$PlanSwitch        = $win.FindName('PlanSwitch')
$PlanIconCanvas    = $win.FindName('PlanIconCanvas')
$BarPlanSwitch     = $win.FindName('BarPlanSwitch')
$BarPlanIconCanvas = $win.FindName('BarPlanIconCanvas')
$BarPlanInitial    = $win.FindName('BarPlanInitial')
$ActiveModelsPanel = $win.FindName('ActiveModelsPanel')
$script:MeterRows     = @($win.FindName('MeterRow0'), $win.FindName('MeterRow1'), $win.FindName('MeterRow2'))
$script:MeterLabelEls = @($win.FindName('MeterLbl0'), $win.FindName('MeterLbl1'), $win.FindName('MeterLbl2'))
$script:BarRows       = @($win.FindName('BarRow0'), $win.FindName('BarRow1'), $win.FindName('BarRow2'))
$script:BarLabelEls   = @($win.FindName('BarLbl0'), $win.FindName('BarLbl1'), $win.FindName('BarLbl2'))
$script:BarPcts   = @{ rolling = $win.FindName('BarPct0'); weekly = $win.FindName('BarPct1'); monthly = $win.FindName('BarPct2') }
$script:BarFills  = @{ rolling = $win.FindName('BarFill0'); weekly = $win.FindName('BarFill1'); monthly = $win.FindName('BarFill2') }
$script:BarTracks = @{ rolling = $win.FindName('BarTrack0'); weekly = $win.FindName('BarTrack1'); monthly = $win.FindName('BarTrack2') }
# Emblema = sticker real de Chaco (spec v4h §6.1): Tarjeta 44 (barquito.png), Barra 30 (barquito@2x.png)
$Emblem.Source = Get-EmblemBitmap 'barquito.png'
$BarEmblem.Source = Get-EmblemBitmap 'barquito@2x.png'
$script:ModelFull = ''
$script:StatusLabel = ''

# Rótulos de fuente (mejora #3): qué mide cada bloque y qué NO incluye
$tipSession = 'Sesiones registradas por el server local de OpenCode. El uso por API (p. ej. Hermes con OPENCODE_GO_API_KEY) no aparece acá.'
$tipToday   = 'Acumulado del día en el server local de OpenCode (00:00 local -> ahora). El uso por API (p. ej. Hermes con OPENCODE_GO_API_KEY) no se incluye.'
$tipGo      = 'Límites del plan elegido. Go: server local de OpenCode / API de Go · Claude: hermes usage --json --provider anthropic · ChatGPT: hermes usage --json --provider openai-codex.'
foreach ($el in @($LabelSession, $SessionTokens, $SessionCost)) { $el.ToolTip = $tipSession }
foreach ($el in @($LabelToday, $TodayTokens, $TodayCost)) { $el.ToolTip = $tipToday }
foreach ($el in @($GoTitle, $Meters)) { $el.ToolTip = $tipGo }

$script:Bars   = @{ rolling = $win.FindName('BarRolling'); weekly = $win.FindName('BarWeekly'); monthly = $win.FindName('BarMonthly') }
$script:Tracks = @{ rolling = $win.FindName('TrackRolling'); weekly = $win.FindName('TrackWeekly'); monthly = $win.FindName('TrackMonthly') }
$script:Pcts   = @{ rolling = $win.FindName('PctRolling'); weekly = $win.FindName('PctWeekly'); monthly = $win.FindName('PctMonthly') }
$script:Resets = @{ rolling = $win.FindName('ResetRolling'); weekly = $win.FindName('ResetWeekly'); monthly = $win.FindName('ResetMonthly') }
$script:ResetBoxes = @{ rolling = $win.FindName('ResetBoxRolling'); weekly = $win.FindName('ResetBoxWeekly'); monthly = $win.FindName('ResetBoxMonthly') }

# Vistas: Tarjeta (460x519, spec v3) | Barra compacta en la barra de tareas (600x~44, spec v4c).
# Única rutina de cambio: Set-View (la llaman el botón ⇄ de cada vista y el menú "Vista").
$script:BarViewAvailable = $true
$script:View = if ([string]$script:Settings.view -eq 'bar') { 'bar' } else { 'card' }
$ViewSwitch.ToolTip = if ($script:View -eq 'bar') { 'Cambiar a vista tarjeta' } else { 'Cambiar a vista barra' }
$BarViewSwitch.ToolTip = 'Cambiar a vista tarjeta'

$win.Topmost = [bool]$script:Settings.topmost
$win.Opacity = [double]$script:Settings.opacity
if ([bool]$script:Settings.collapsed -and $script:View -eq 'card') { $Details.Visibility = [Windows.Visibility]::Collapsed }

# posición y tamaño: los aplica Apply-InitialView (después de definir las funciones de vista)
$win.WindowStartupLocation = 'Manual'
# con SizeToContent la altura real recién se conoce al cargar: reacomodar dentro del área de trabajo
$win.Add_Loaded({ try { Sync-PositionToActual } catch { } })

# ---------------------------------------------------------------- animations
function Start-Pulse($element, [double]$low = 0.25) {
  $a = [Windows.Media.Animation.DoubleAnimation]::new()
  $a.From = 1.0; $a.To = $low
  $a.Duration = [Windows.Duration]::new([TimeSpan]::FromMilliseconds(750))
  $a.AutoReverse = $true
  $a.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
  $element.BeginAnimation([Windows.UIElement]::OpacityProperty, $a)
}
function Stop-Pulse($element) {
  $element.BeginAnimation([Windows.UIElement]::OpacityProperty, $null)
  $element.Opacity = 1
}

# ---------------------------------------------------------------- state
$script:Go        = $null
$script:GoKey     = $null
$script:GoTask    = $null
$script:GoClient  = $null
$script:GoApiSource = $null
$script:GoSource  = 'none'       # local | credential | env | none
$script:GoState   = 'loading'    # loading | ok | no-plan | no-cred | rejected | net-error | unsupported
$script:GoShort   = ''
$script:GoShortLong = ''
$script:TodayNote = ' '
$script:LastGo    = [DateTime]::MinValue
$script:GoFails   = 0
$script:Busy      = $false
$script:Online    = $false
$script:Limited   = $false
$script:Tick      = 0
$script:LastLocal = [DateTime]::MinValue
$script:LastToday = [DateTime]::MinValue
$script:CurSessionId     = $null
$script:CurSessionTokens = 0
$script:CurSessionCost   = 0
$script:OpenCodeWasOpen  = $true
$script:TodayBaseTokens  = 0
$script:TodayBaseCost    = 0
$script:TodayBaseId      = $null
$script:TodayBaseSessionTokens = 0
$script:TodayBaseSessionCost   = 0
$script:RootTipBase = ''

# Hermes: actividad del gateway (loopback) y gasto del dia (state.db read-only)
$script:HermesHome       = Join-Path $env:LOCALAPPDATA 'hermes'
$script:HermesStatePath  = Join-Path $script:HermesHome 'gateway_state.json'
$script:HermesSpendPath  = Join-Path $PSScriptRoot 'hermes-spend.py'
$script:HermesUrl        = $null
$script:HermesPortsAt    = [DateTime]::MinValue
$script:HermesLastPoll   = [DateTime]::MinValue
$script:HermesOnline     = $false
$script:HermesBusy       = $false
$script:HermesAgents     = 0
$script:HermesSessions   = 0
$script:HermesStateName  = ''
$script:HermesSource     = 'none'   # http | state | none
$script:HermesUpdatedAt  = $null
$script:HermesTodayTokens    = 0.0
$script:HermesTodayCache     = 0.0
$script:HermesTodayCostUsd   = 0.0
$script:HermesTodaySessions  = 0
$script:HermesTodayProfiles  = 0
$script:HermesActiveNames    = @()
$script:HermesActiveWindow   = 150
$script:HermesOtherActive    = @()   # perfiles no-tripulación activos según el helper (solo tooltip de "7 agentes")
$script:HermesCrewLease      = @{}   # slug -> @{ since; until } lease de turno vigente (session_turn_leases)
$script:HermesCrewDesc       = @{}   # slug -> last_activity_description (solo tooltip)
$script:HermesWorkLegendText = ''    # "Trabajó durante X" vigente ('' = oculta)
$script:HermesHelperActive   = @()   # ultimo 'active' informado por hermes-spend.py (cross-check / fallback)
$script:HermesLiveOk         = $false # escaneo de mtime (WAL) legible: manda sobre el helper
$script:HermesLiveIntervalS  = 1      # cada cuantos segundos se escanean los mtime (latencia <= 5 s)
$script:HermesLastLive       = [DateTime]::MinValue
$script:HermesProfiles       = @()   # cache de profiles\<slug>\state.db (solo tripulacion)
$script:HermesProfilesAt     = [DateTime]::MinValue
$script:HermesProfilesReloadS = 60
# Tripulacion (unica que puede aparecer en hermesActiveNames): arqui, godot, video y default nunca.
$script:CrewSlugs = @('luffy-orquestador', 'zoro-dev', 'nami-producto', 'usopp-ux', 'franky-arquitecto', 'chopper-qa', 'robin-control')
# Validacion contra sessions: el mtime solo dispara la consulta; el nombre solo se publica
# si MAX(coalesce(last_activity_at, started_at)) cae dentro de la ventana activa (150 s).
$script:HermesCrewLast       = @{}   # slug -> @{ sig; last; ok; fails; at }
$script:HermesCrewModel      = @{}   # slug -> sessions.model de la ultima validacion (--crew-activity)
$script:HermesModelMap       = @{}   # slug -> @{ model; last } de --crew-models (ultima hora, fallback)
$script:HermesModelsProc     = $null
$script:HermesModelsStarted  = [DateTime]::MinValue
$script:HermesLastModelsTry  = [DateTime]::MinValue
$script:HermesModelsEveryS   = 60
$script:ActiveModels         = @()
$script:ActiveModelsSig      = ''
$script:HermesCrewSigs       = @{}   # slug -> sig de mtime que se esta validando
$script:HermesCrewProc       = $null
$script:HermesCrewProcTargets = @{}  # slug -> sig de mtime consultado
$script:HermesCrewStarted    = [DateTime]::MinValue
$script:HermesSpendOk    = $false
$script:HermesSpendNote  = ''
$script:HermesText       = ''
$script:HermesSpendProc  = $null
$script:HermesSpendStarted   = [DateTime]::MinValue
$script:HermesLastSpendTry   = [DateTime]::MinValue
$script:HermesPython         = $null
$script:HermesPythonChecked  = $false

# ---------------------------------------------------------------- ui helpers
function Get-OfflineReason {
  if ($script:ServerNote) { return $script:ServerNote }
  if ($script:OpenCodeCliNote) { return $script:OpenCodeCliNote }
  return 'OpenCode no responde'
}
function Set-StatusPill([string]$state) {
  # Pill de la Tarjeta (spec v3 §5.5): 4 estados, ícono (ancla / punto), texto, pulso y glow (sin cambios).
  if ($state -ne 'trabajando') {
    Stop-Pulse $StatusAnchorBox
    $StatusAnchorBox.Visibility = [Windows.Visibility]::Collapsed
    $StatusDot.Visibility = [Windows.Visibility]::Visible
    $StatusText.Margin = New-Object Windows.Thickness(0)
    $StatusPill.Effect = $null
  }
  switch ($state) {
    'trabajando' {
      $StatusPill.Background = Brush ([Windows.Media.Color]::FromRgb(0x2B, 0x24, 0x16))
      $StatusPill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0xE8, 0xB4, 0x4A))
      $StatusText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xF7, 0xE3, 0xB0))
      $StatusText.Text = '¡al abordaje!'
      $StatusText.Margin = New-Object Windows.Thickness(7, 0, 0, 0)
      $StatusDot.Visibility = [Windows.Visibility]::Collapsed
      $StatusAnchorBox.Visibility = [Windows.Visibility]::Visible
      $glow = New-Object Windows.Media.Effects.DropShadowEffect
      $glow.BlurRadius = 10
      $glow.ShadowDepth = 0
      $glow.Opacity = 0.30
      $glow.Color = [Windows.Media.Color]::FromRgb(0xE8, 0xB4, 0x4A)
      $StatusPill.Effect = $glow
      Start-Pulse $StatusAnchorBox 0.4
    }
    'limite' {
      $StatusPill.Background = Brush ([Windows.Media.Color]::FromRgb(0x2E, 0x1A, 0x1A))
      $StatusPill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0xB8, 0x54, 0x4E))
      $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0xFF, 0x6B, 0x6B))
      $StatusText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xFF, 0xD8, 0xD4))
      $StatusText.Text = 'límite'
    }
    'offline' {
      $StatusPill.Background = Brush ([Windows.Media.Color]::FromRgb(0x1A, 0x22, 0x2B))
      $StatusPill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x4E, 0x5C, 0x6B))
      $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0xFF, 0x6B, 0x6B))
      $StatusText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xB4, 0xC0, 0xCD))
      $StatusText.Text = 'sin conexión'
    }
    default {
      $StatusPill.Background = Brush ([Windows.Media.Color]::FromRgb(0x18, 0x21, 0x2A))
      $StatusPill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x5C, 0x6B, 0x7A))
      $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B))
      $StatusText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xF0, 0xF4, 0xF8))
      $StatusText.Text = 'en guardia'
    }
  }
  Set-StatusBadge $state
}
function Set-StatusBadge([string]$state) {
  # Barra compacta (spec v4c): sin pill ni texto; punto de estado sobre el barquito y texto en el tooltip.
  # verde en guardia · ámbar ¡al abordaje! · coral límite · gris azulado sin conexión
  $label = 'en guardia'
  $col = [Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B)
  switch ($state) {
    'trabajando' { $label = '¡al abordaje!'; $col = [Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44) }
    'limite'     { $label = 'límite';         $col = [Windows.Media.Color]::FromRgb(0xFF, 0x6B, 0x6B) }
    'offline'    { $label = 'sin conexión';   $col = [Windows.Media.Color]::FromRgb(0x8B, 0x9B, 0xAC) }
  }
  $script:StatusLabel = $label
  if ($BarStatusDot) { $BarStatusDot.Fill = Brush $col }
  Update-BarBrandTip
}
function Set-Online([bool]$on) {
  $script:Online = $on
  if (-not $on) {
    $Emblem.Opacity = 0.55
    $BarEmblem.Opacity = 0.55
    $reason = Get-OfflineReason
    $ModelText.Text = $reason
    if ($SessionTokens.Text -ne '—') {
      $SessionTokens.Text = '—'; $SessionCost.Text = '—'
      $TodayTokens.Text = '—'; $TodayCost.Text = '—'
    }
    Set-StatusPill 'offline'
    Update-BarBrandTip
  } else {
    $Emblem.Opacity = 1.0
    $BarEmblem.Opacity = 1.0
  }
}
function Set-Status {
  if (-not $script:Online) { return }
  $Emblem.Opacity = 1.0
  if ($script:Limited) {
    Set-StatusPill 'limite'
  } elseif ($script:Busy -or $script:HermesBusy) {
    Set-StatusPill 'trabajando'
  } else {
    Set-StatusPill 'listo'
  }
}
function Get-GoStateTexts {
  # Devuelve @(texto corto para Footnote, texto largo para tooltip)
  switch ($script:GoState) {
    'loading'   { return @('Plan Go: consultando…', 'Plan Go: consultando los límites Go…') }
    'no-plan'   { return @('Plan Go: este workspace no tiene plan Go', 'Plan Go: este workspace de OpenCode no tiene plan Go.') }
    'no-cred'   {
      if ($script:GoSource -eq 'none') {
        return @('Plan Go: sin credencial', 'Plan Go: sin credencial — en OpenCode: /connect → OpenCode Go, o definí OPENCODE_GO_API_KEY')
      }
      return @('Plan Go: sin credencial', 'Plan Go: sin credencial para consultar los límites Go.')
    }
    'rejected'  {
      $src = 'credencial'
      if ($script:GoSource -eq 'credential') { $src = 'credencial opencode-go' }
      elseif ($script:GoSource -eq 'env') { $src = 'OPENCODE_GO_API_KEY' }
      return @('Plan Go: credencial rechazada', "Plan Go: credencial rechazada ($src) — 401/403")
    }
    'net-error' { return @('Plan Go: sin conexión con opencode.ai', 'Plan Go: sin conexión con opencode.ai (2 o más fallos)') }
    'unsupported' { return @('Plan Go: endpoint local no disponible', 'Plan Go: endpoint local no disponible — /api/experimental/usage/limits devolvió 404 (versión de OpenCode)') }
    default     { return @('', '') }
  }
}
function Update-Footnote {
  if ($script:GoShort) {
    $Footnote.Text = $script:GoShort
    $Footnote.ToolTip = if ($script:GoShortLong) { $script:GoShortLong } else { $null }
    $Footnote.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44))
  } else {
    $Footnote.Text = $script:TodayNote
    $Footnote.ToolTip = $null
    $Footnote.Foreground = Brush ([Windows.Media.Color]::FromRgb(0x8B, 0x9B, 0xAC))
  }
}
function Update-BarPlanTip {
  # Tooltip del bloque de límites de la Barra compacta (PLAN GO / PLAN CLAUDE / PLAN CHATGPT):
  # ventanas reales del plan elegido con resets, "Trabajó durante X" y pasos/caché
  $tip = ((Get-PlanTipLines) -join [Environment]::NewLine)
  if ($script:HermesWorkLegendText) { $tip = $tip + [Environment]::NewLine + $script:HermesWorkLegendText }
  $tn = [string]$script:TodayNote
  if ($tn -and $tn.Trim()) { $tip = $tip + [Environment]::NewLine + $tn.Replace(' hoy ·', ' ·') }
  $BarPlan.ToolTip = $tip
  if ($BarPlanInitial) { $BarPlanInitial.ToolTip = $tip }
  foreach ($k in @('rolling', 'weekly', 'monthly')) {
    if ($script:BarPcts[$k])   { $script:BarPcts[$k].ToolTip = $tip }
    if ($script:BarTracks[$k]) { $script:BarTracks[$k].ToolTip = $tip }
    if ($script:BarFills[$k])  { $script:BarFills[$k].ToolTip = $tip }
  }
  foreach ($el in @($script:BarRows)) { if ($null -ne $el) { $el.ToolTip = $tip } }
  foreach ($el in @($script:BarLabelEls)) { if ($null -ne $el) { $el.ToolTip = $tip } }
}
function Update-BarBrandTip {
  # Tooltip del barquito en la Barra compacta: modelo, estado, Sesión / Hoy y Hermes hoy
  $h = if ($script:HermesText) { [string]$script:HermesText } else { 'Hermes hoy: sin datos' }
  $model = if ($script:ModelFull) { [string]$script:ModelFull } else { 'sin datos' }
  $st = if ($script:StatusLabel) { [string]$script:StatusLabel } else { '—' }
  $lines = @("Modelo: $model")
  $am = Get-ActiveModelsTipText
  if ($am) { $lines += "Modelos activos: $am" }
  $lines += @(
    "Estado: $st",
    "Sesión: $($SessionTokens.Text) ($($SessionCost.Text))",
    "Hoy: $($TodayTokens.Text) ($($TodayCost.Text))",
    $h
  )
  $tip = $lines -join [Environment]::NewLine
  $BarBrand.ToolTip = $tip
  $BarEmblem.ToolTip = $tip
  $BarStatusDot.ToolTip = $tip
}
function Set-BarToolTipPlacement {
  # Fix D-1: los ToolTips de la Barra se abren por ENCIMA del borde superior de la barra
  # (ToolTipService.Placement=Top + VerticalOffset = -(top del elemento en la Barra + 6)):
  # el popup deja de superponerse con la Barra, así la reafirmación Topmost cada 2 s
  # (Set-BarTopmost) ya no lo tapa. ShowDuration 15 s: queda visible mientras el mouse siga
  # encima del bloque (tiempo suficiente para leerlo, >=5 s). La Tarjeta no se toca.
  $els = @($BarBrand, $BarEmblem, $BarStatusDot, $BarPlan, $BarPlanInitial, $BarPlanSwitch, $BarViewSwitch, $BarCrewRow,
           $script:BarPcts['rolling'], $script:BarPcts['weekly'], $script:BarPcts['monthly'],
           $script:BarTracks['rolling'], $script:BarTracks['weekly'], $script:BarTracks['monthly'],
           $script:BarFills['rolling'], $script:BarFills['weekly'], $script:BarFills['monthly'])
  $els += @($script:BarRows) + @($script:BarLabelEls)
  foreach ($c in @($script:BarCrewCells)) { $els += @($c.cell, $c.img, $c.dot) }
  foreach ($el in $els) {
    if ($null -eq $el) { continue }
    $voff = -48.0
    try {
      $p = $el.TranslatePoint([Windows.Point]::new(0, 0), $BarRoot)
      if ($p.Y -ge 0 -and $p.Y -le 60) { $voff = -([double]$p.Y + 6.0) }
    } catch { }
    try {
      [Windows.Controls.ToolTipService]::SetPlacement($el, [Windows.Controls.Primitives.PlacementMode]::Top)
      [Windows.Controls.ToolTipService]::SetVerticalOffset($el, $voff)
      [Windows.Controls.ToolTipService]::SetShowDuration($el, 15000)
    } catch { }
  }
}
# ---------------------------------------------------------------- planes (OpenCode Go / Claude / ChatGPT)
# Selector de plan: botón (arriba de ⇄ en la Tarjeta, al lado de ⇄ en la Barra) y menú "Plan".
# Límites: Go = server local de OpenCode / API de Go (como siempre); Claude = `hermes usage --json
# --provider anthropic`; ChatGPT = `hermes usage --json --provider openai-codex`. Los dos últimos
# corren en segundo plano (Process asíncrono, sin bloquear la UI), con caché: plan visible cada
# ~120 s, el oculto cada ~10 min (se consulta una vez al arrancar y ante timeout ~20 s -> "sin datos").
$script:PlanOrder     = @('go', 'claude', 'chatgpt')
$script:PlanNames     = @{ go = 'OpenCode Go'; claude = 'Claude'; chatgpt = 'ChatGPT' }
$script:PlanTitles    = @{ go = 'PLAN GO'; claude = 'PLAN CLAUDE'; chatgpt = 'PLAN CHATGPT' }
$script:PlanInitials  = @{ go = 'G'; claude = 'C'; chatgpt = 'GPT' }
$script:PlanProviders = @{ claude = 'anthropic'; chatgpt = 'openai-codex' }
$script:PlanKinds     = @('rolling', 'weekly', 'monthly')
$script:PlanVisibleEveryS = 120
$script:PlanHiddenEveryS  = 600
$script:PlanTimeoutS      = 20
$script:Plan = [string]$script:Settings.plan
if ($script:PlanOrder -notcontains $script:Plan) { $script:Plan = 'go' }
$script:PlanRows  = @()
$script:PlanState = 'nodata'
$script:PlanName  = ''
$script:HermesUsage = @{
  claude  = @{ state = 'idle'; windows = @(); planName = ''; msg = ''; lastTry = [DateTime]::MinValue; lastOk = [DateTime]::MinValue; proc = $null; started = [DateTime]::MinValue }
  chatgpt = @{ state = 'idle'; windows = @(); planName = ''; msg = ''; lastTry = [DateTime]::MinValue; lastOk = [DateTime]::MinValue; proc = $null; started = [DateTime]::MinValue }
}
$script:HermesExe = $null
$script:HermesExeChecked = $false

function Find-HermesExe {
  # Ruta absoluta de hermes.exe (una sola vez): %LOCALAPPDATA%\hermes\hermes-agent\.hermes\bin\hermes.exe,
  # o Get-Command como fallback. Nunca se ejecuta nada de acá sin ruta absoluta resuelta.
  if ($script:HermesExeChecked) { return $script:HermesExe }
  $script:HermesExeChecked = $true
  try {
    $cand = Join-Path $env:LOCALAPPDATA 'hermes\hermes-agent\.hermes\bin\hermes.exe'
    if (Test-Path -LiteralPath $cand) { $script:HermesExe = $cand; return $script:HermesExe }
    $cmd = Get-Command hermes.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and $cmd.Source) { $script:HermesExe = [string]$cmd.Source }
  } catch { }
  return $script:HermesExe
}

# --- modelos -> plan (por NOMBRE de modelo; billing_provider puede estar mal etiquetado) ---------
#   claude-*/opus/sonnet/haiku        -> Claude
#   gpt-*/codex/chatgpt/o1/o3/o4      -> ChatGPT
#   deepseek/kimi/glm/minimax/...     -> OpenCode Go
function Get-ModelPlan([string]$model) {
  $m = ([string]$model).Trim().ToLowerInvariant()
  if (-not $m) { return 'go' }
  $i = $m.LastIndexOf('/')
  if ($i -ge 0 -and $i -lt ($m.Length - 1)) { $m = $m.Substring($i + 1) }
  $m = [regex]::Replace($m, '\[[^\]]*\]', '')
  if ($m -match '^(claude|opus|sonnet|haiku)([-_.]|$)' -or $m -match '-(claude|opus|sonnet|haiku)([-_.]|$)') { return 'claude' }
  if ($m -match '^(gpt|chatgpt|codex|o1|o3|o4)([-_.]|$)' -or $m -match '-(gpt|chatgpt|codex)([-_.]|$)') { return 'chatgpt' }
  return 'go'
}
function Get-ModelClean([string]$model) {
  $m = [string]$model
  if (-not $m) { return '' }
  $m = [regex]::Replace($m, '[^\x20-\x7E]', '').Trim()
  if ($m.Length -gt 80) { $m = $m.Substring(0, 80) }
  return $m
}
function Get-ModelShort([string]$model) {
  # texto corto para pills: sin prefijo de proveedor (proveedor/...), sin sufijos de contexto ([1m] etc.)
  $m = (Get-ModelClean $model).ToLowerInvariant()
  if (-not $m) { return '' }
  $i = $m.LastIndexOf('/')
  if ($i -ge 0 -and $i -lt ($m.Length - 1)) { $m = $m.Substring($i + 1) }
  $m = [regex]::Replace($m, '\[[^\]]*\]', '')
  $m = [regex]::Replace($m, '[^a-z0-9._:+@-]', '')
  if ($m.Length -gt 32) { $m = $m.Substring(0, 32) }
  return $m
}

function Get-PlanRowDefs {
  # filas por defecto del plan elegido (para placeholders "—" y estado "sin datos")
  switch ($script:Plan) {
    'claude' {
      return @(
        @{ labelLong = 'Sesión'; labelShort = 'Ses'; kind = 'rolling'; meter = $null },
        @{ labelLong = 'Semana'; labelShort = 'Sem'; kind = 'weekly';  meter = $null }
      )
    }
    'chatgpt' {
      return @(
        @{ labelLong = 'Sesión'; labelShort = 'Ses'; kind = 'rolling'; meter = $null }
      )
    }
    default {
      return @(
        @{ labelLong = '5 h';    labelShort = '5h';  kind = 'rolling'; meter = $null },
        @{ labelLong = 'Semana'; labelShort = 'Sem'; kind = 'weekly';  meter = $null },
        @{ labelLong = 'Mes';    labelShort = 'Mes'; kind = 'monthly'; meter = $null }
      )
    }
  }
}

function Get-PlanView {
  # Vista lógica del plan activo: estado + filas (labelLong/labelShort/kind/meter)
  $p = $script:Plan
  if ($p -eq 'go') {
    if ($script:GoState -eq 'ok' -and $null -ne $script:Go) {
      $rows = @(
        @{ labelLong = '5 h';    labelShort = '5h';  kind = 'rolling'; meter = $script:Go.rolling },
        @{ labelLong = 'Semana'; labelShort = 'Sem'; kind = 'weekly';  meter = $script:Go.weekly },
        @{ labelLong = 'Mes';    labelShort = 'Mes'; kind = 'monthly'; meter = $script:Go.monthly }
      )
      return @{ state = 'ok'; rows = $rows; planName = ''; msg = '' }
    }
    return @{ state = 'nodata'; rows = @(Get-PlanRowDefs); planName = ''; msg = '' }
  }
  $u = $script:HermesUsage[$p]
  if ($null -ne $u -and $u.state -eq 'ok' -and @($u.windows).Count -gt 0) {
    $rows = @()
    foreach ($w in @($u.windows)) {
      if ($rows.Count -ge 3) { break }
      $rows += @{ labelLong = [string]$w.labelLong; labelShort = [string]$w.labelShort; kind = [string]$w.kind; meter = $w }
    }
    return @{ state = 'ok'; rows = $rows; planName = [string]$u.planName; msg = '' }
  }
  $rows = @(Get-PlanRowDefs)
  $st = if ($null -ne $u) { [string]$u.state } else { 'idle' }
  if ($st -ne 'loading' -and $st -ne 'idle') { $st = 'nodata' }
  $msg = if ($null -ne $u) { [string]$u.msg } else { '' }
  return @{ state = $st; rows = $rows; planName = ''; msg = $msg }
}

function Get-PlanTipLines {
  # Líneas del tooltip del bloque de límites: plan + fuente, ventanas reales con reset, plan de cuenta
  $p = $script:Plan
  $name = [string]$script:PlanNames[$p]
  $prov = [string]$script:PlanProviders[$p]
  $src = if ($p -eq 'go') { 'server local de OpenCode / API de Go' } else { "hermes usage --json --provider $prov" }
  $lines = @("Límites del plan $name · fuente: $src")
  $rows = @($script:PlanRows)
  if ($rows.Count -eq 0) { $rows = @(Get-PlanRowDefs) }
  foreach ($r in $rows) {
    $lbl = [string]$r.labelLong
    $m = $r.meter
    if ($null -eq $m) { $lines += "${lbl}: —"; continue }
    $pct = 0.0
    try { $pct = [double]$m.percent } catch { $pct = 0.0 }
    $txt = Fmt-Pct $pct
    $rst = ''
    if ($null -ne $m.resetsAt) {
      try { $rst = Fmt-Reset ([string]$m.resetsAt) ([string]$r.kind) } catch { $rst = '' }
    }
    if ($rst) { $lines += "${lbl}: $txt (reinicia $rst)" } else { $lines += "${lbl}: $txt" }
  }
  if ($p -ne 'go' -and $script:PlanState -eq 'ok' -and $script:PlanName) { $lines += "Plan de la cuenta: $($script:PlanName)" }
  if ($script:GoShortLong) { $lines += $script:GoShortLong }
  return $lines
}

function Convert-HermesUsageJson([string]$txt) {
  # Parsea `hermes usage --json` de forma robusta: ventanas de 1..3 filas con label/used_percent/resets_at.
  # Cualquier falla devuelve ok=$false ("sin datos").
  $res = @{ ok = $false; windows = @(); planName = ''; msg = '' }
  if (-not $txt -or -not $txt.Trim()) { $res.msg = 'salida vacía'; return $res }
  $obj = $null
  try { $obj = ($txt.Trim() | ConvertFrom-Json) } catch { $res.msg = 'JSON inválido'; return $res }
  if ($null -eq $obj -or -not ($obj.PSObject.Properties.Name -contains 'windows')) { $res.msg = 'sin ventanas'; return $res }
  $planName = ''
  if (($obj.PSObject.Properties.Name -contains 'plan') -and $null -ne $obj.plan) {
    $planName = [regex]::Replace(([string]$obj.plan).Trim(), '[^\x20-\x7E]', '')
    if ($planName.Length -gt 24) { $planName = $planName.Substring(0, 24) }
  }
  $raw = @()
  $idx = 0
  foreach ($w in @($obj.windows)) {
    if ($null -eq $w) { continue }
    $lbl = ''
    if (($w.PSObject.Properties.Name -contains 'label') -and $null -ne $w.label) { $lbl = [string]$w.label }
    $lblLow = $lbl.Trim().ToLowerInvariant()
    $pct = $null
    if (($w.PSObject.Properties.Name -contains 'used_percent') -and $null -ne $w.used_percent) {
      $d = [double]::NaN
      if ($w.used_percent -is [string]) {
        $tmp = 0.0
        if ([double]::TryParse($w.used_percent, [System.Globalization.NumberStyles]::Float, $inv, [ref]$tmp)) { $d = $tmp }
      } else {
        try { $d = [double]$w.used_percent } catch { $d = [double]::NaN }
      }
      if (-not [double]::IsNaN($d) -and -not [double]::IsInfinity($d)) { $pct = $d }
    }
    if ($null -eq $pct) { continue }
    $iso = $null
    if (($w.PSObject.Properties.Name -contains 'resets_at') -and $w.resets_at) {
      try { $iso = ([DateTimeOffset]::Parse(([string]$w.resets_at), $inv)).ToString('o') } catch { $iso = $null }
    }
    $rank = 3; $short = 'Vent'; $long = 'Ventana'
    if ($lblLow -match 'session') { $rank = 0; $short = 'Ses'; $long = 'Sesión' }
    elseif ($lblLow -match 'week') { $rank = 1; $short = 'Sem'; $long = 'Semana' }
    elseif ($lblLow -match 'month') { $rank = 2; $short = 'Mes'; $long = 'Mes' }
    else {
      $clean = ([regex]::Replace($lbl, '[^\x20-\x7E]', '')).Trim()
      if ($clean) {
        $short = $clean.Substring(0, [Math]::Min(4, $clean.Length))
        $long = if ($clean.Length -gt 14) { $clean.Substring(0, 14) } else { $clean }
      }
    }
    $raw += @{ rank = $rank; idx = $idx; labelLong = $long; labelShort = $short; percent = $pct; iso = $iso }
    $idx++
  }
  if ($raw.Count -lt 1) { $res.msg = 'sin ventanas con datos'; return $res }
  $sorted = @($raw | Sort-Object @{ Expression = { $_['rank'] } }, @{ Expression = { $_['idx'] } })
  $wins = @()
  for ($i = 0; $i -lt $sorted.Count -and $i -lt 3; $i++) {
    $it = $sorted[$i]
    $pct = [double]$it['percent']
    if ($pct -lt 0) { $pct = 0 } elseif ($pct -gt 100) { $pct = 100 }
    $wins += @{
      labelLong = [string]$it['labelLong']; labelShort = [string]$it['labelShort']
      kind = [string]$script:PlanKinds[$i]; percent = $pct; limited = ($pct -ge 100.0); resetsAt = $it['iso']
    }
  }
  $res.ok = $true; $res.windows = $wins; $res.planName = $planName; $res.msg = ''
  return $res
}

function Start-PlanUsage([string]$plan) {
  # Lanza `hermes.exe usage --json --provider <p>` en segundo plano (nunca bloquea la UI).
  if ($Demo) { return }
  if ($plan -ne 'claude' -and $plan -ne 'chatgpt') { return }
  $u = $script:HermesUsage[$plan]
  if ($null -eq $u) { return }
  if ($null -ne $u.proc) { return }
  $u.lastTry = Get-Date
  $exe = Find-HermesExe
  if (-not $exe) {
    $u.state = 'nodata'; $u.windows = @(); $u.msg = 'hermes.exe no encontrado'
    return
  }
  $prov = [string]$script:PlanProviders[$plan]
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = "usage --json --provider $prov"
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.WorkingDirectory = $PSScriptRoot
    $u.proc = [System.Diagnostics.Process]::Start($psi)
    $u.started = Get-Date
    $u.state = 'loading'
  } catch {
    $u.proc = $null
    $u.state = 'nodata'; $u.windows = @(); $u.msg = 'no se pudo lanzar hermes.exe'
  }
}

function Stop-PlanProc($u, [bool]$kill) {
  $p = $u.proc
  $u.proc = $null
  if ($null -eq $p) { return }
  if ($kill) { try { if (-not $p.HasExited) { $p.Kill() } } catch { } }
  try { $p.Dispose() } catch { }
}

function Check-PlanUsage {
  # Recolecta los procesos de hermes usage (timeout ~20 s). No bloquea: solo lee si ya terminó.
  foreach ($plan in @('claude', 'chatgpt')) {
    $u = $script:HermesUsage[$plan]
    if ($null -eq $u -or $null -eq $u.proc) { continue }
    $p = $u.proc
    $exited = $false
    try { $exited = $p.HasExited } catch { $exited = $false }
    if (-not $exited) {
      if (((Get-Date) - $u.started).TotalSeconds -gt $script:PlanTimeoutS) {
        Stop-PlanProc $u $true
        $u.state = 'nodata'; $u.windows = @(); $u.msg = 'timeout'
        if ($script:Plan -eq $plan) { Apply-Go }
      }
      continue
    }
    $txt = ''
    try { $txt = $p.StandardOutput.ReadToEnd() } catch { $txt = '' }
    try { [void]$p.StandardError.ReadToEnd() } catch { }
    try { $p.Dispose() } catch { }
    $u.proc = $null
    $parsed = Convert-HermesUsageJson $txt
    if ($parsed.ok) {
      $u.state = 'ok'; $u.windows = @($parsed.windows); $u.planName = [string]$parsed.planName; $u.msg = ''
      $u.lastOk = Get-Date
    } else {
      $u.state = 'nodata'; $u.windows = @(); $u.msg = [string]$parsed.msg
    }
    if ($script:Plan -eq $plan) {
      Apply-Go
      try {
        $win.Dispatcher.BeginInvoke([Action]{ try { Apply-Go } catch { } }, [Windows.Threading.DispatcherPriority]::Loaded) | Out-Null
      } catch { }
    }
  }
}

function Update-PlanChrome {
  # Tooltips de los botones de plan y tildes del menú "Plan"
  $p = $script:Plan
  $name = [string]$script:PlanNames[$p]
  $tip = "Cambiar plan: Go → Claude → ChatGPT" + [Environment]::NewLine + "Plan actual: $name"
  try { if ($PlanSwitch) { $PlanSwitch.ToolTip = $tip } } catch { }
  try { if ($BarPlanSwitch) { $BarPlanSwitch.ToolTip = $tip } } catch { }
  try { if ($script:MiPlanGo) { $script:MiPlanGo.IsChecked = ($p -eq 'go') } } catch { }
  try { if ($script:MiPlanClaude) { $script:MiPlanClaude.IsChecked = ($p -eq 'claude') } } catch { }
  try { if ($script:MiPlanGpt) { $script:MiPlanGpt.IsChecked = ($p -eq 'chatgpt') } } catch { }
}

function Set-Plan([string]$plan) {
  # Única rutina de cambio de plan (botón de plan y menú "Plan ▸ OpenCode Go | Claude | ChatGPT")
  if ($script:PlanOrder -notcontains $plan) { return }
  if ($plan -eq $script:Plan) { Update-PlanChrome; return }
  $script:Plan = $plan
  $script:Settings.plan = $plan
  Update-PlanChrome
  Save-Settings
  Apply-Go
  try {
    $win.Dispatcher.BeginInvoke([Action]{ try { Apply-Go } catch { } }, [Windows.Threading.DispatcherPriority]::Loaded) | Out-Null
  } catch { }
  if (-not $Demo) {
    $u = $script:HermesUsage[$plan]
    if ($null -ne $u -and $null -eq $u.proc -and $u.state -ne 'ok' -and $u.state -ne 'loading') {
      if (((Get-Date) - $u.lastTry).TotalSeconds -ge 15) { Start-PlanUsage $plan }
    }
  }
}
function Toggle-Plan {
  $i = [Array]::IndexOf($script:PlanOrder, $script:Plan)
  if ($i -lt 0) { $i = 0 }
  $next = $script:PlanOrder[($i + 1) % $script:PlanOrder.Count]
  Set-Plan $next
}

# ---------------------------------------------------------------- modelos activos (tripulación)
function Start-CrewModels {
  # Modelos de la última hora por perfil de la tripulación (fallback cuando no hay activos ≤150 s).
  # Proceso aparte con hermes-spend.py --crew-models; se lanza cada ~60 s como máximo (nunca por tick).
  $script:HermesLastModelsTry = Get-Date
  if ($null -ne $script:HermesModelsProc) { return }
  $py = Find-HermesPython
  if (-not $py -or -not (Test-Path -LiteralPath $script:HermesSpendPath)) { return }
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $py
    $psi.Arguments = '"' + $script:HermesSpendPath + '" --crew-models --active-window=3600'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.WorkingDirectory = $PSScriptRoot
    $script:HermesModelsProc = [System.Diagnostics.Process]::Start($psi)
    $script:HermesModelsStarted = Get-Date
  } catch {
    $script:HermesModelsProc = $null
  }
}

function Check-CrewModelsProc {
  $p = $script:HermesModelsProc
  if ($null -eq $p) { return }
  $now = Get-Date
  if (-not $p.HasExited) {
    if (($now - $script:HermesModelsStarted).TotalSeconds -gt 8) {
      try { $p.Kill() } catch { }
      try { $p.Dispose() } catch { }
      $script:HermesModelsProc = $null
    }
    return
  }
  $txt = ''
  try { $txt = $p.StandardOutput.ReadToEnd() } catch { $txt = '' }
  try { [void]$p.StandardError.ReadToEnd() } catch { }
  try { $p.Dispose() } catch { }
  $script:HermesModelsProc = $null
  $obj = $null
  try { if ($txt) { $obj = ($txt.Trim() | ConvertFrom-Json) } } catch { $obj = $null }
  if (-not ($obj -and $obj.ok)) { return }
  $map = @{}
  if (($obj.PSObject.Properties.Name -contains 'models') -and $null -ne $obj.models) {
    foreach ($pr in $obj.models.PSObject.Properties) {
      $slug = [string]$pr.Name
      if ($script:CrewSlugs -notcontains $slug) { continue }
      $v = $pr.Value
      if ($null -eq $v) { continue }
      $mdl = Get-ModelClean ([string]$v.model)
      if (-not $mdl) { continue }
      $last = 0.0
      try { $last = [double]$v.last } catch { $last = 0.0 }
      $map[$slug] = @{ model = $mdl; last = $last }
    }
  }
  $script:HermesModelMap = $map
}

function Get-ActiveModelsList {
  # Modelos realmente en uso por la tripulación: perfiles activos (≤150 s, validados contra sessions);
  # si no hay activos, los modelos de la última hora. Deduplicados; read-only, sin spawn.
  $nowEpoch = ([DateTimeOffset]::UtcNow).ToUnixTimeMilliseconds() / 1000.0
  $active = @($script:HermesActiveNames | Where-Object { $_ })
  $items = @()
  if ($active.Count -gt 0) {
    foreach ($slug in $active) {
      $s = [string]$slug
      if ($script:CrewSlugs -notcontains $s) { continue }
      $mdl = Get-ModelClean ([string]$script:HermesCrewModel[$s])
      $last = $nowEpoch
      if (-not $mdl) {
        $e = $script:HermesModelMap[$s]
        if ($null -ne $e) { $mdl = [string]$e.model; $last = [double]$e.last }
      }
      if ($mdl) { $items += @{ slug = $s; model = $mdl; last = $last } }
    }
  }
  if ($items.Count -eq 0) {
    $hour = @()
    foreach ($slug in @($script:CrewSlugs)) {
      $e = $script:HermesModelMap[[string]$slug]
      if ($null -eq $e) { continue }
      $age = $nowEpoch - [double]$e.last
      if ($age -lt 0) { $age = 0 }
      if ($age -gt 3600) { continue }
      $hour += @{ slug = [string]$slug; model = [string]$e.model; last = [double]$e.last }
    }
    $items = @($hour | Sort-Object @{ Expression = { $_['last'] } } -Descending)
  }
  $out = @()
  $seen = @{}
  foreach ($it in $items) {
    $mdl = [string]$it.model
    $key = $mdl.ToLowerInvariant()
    if ($seen.ContainsKey($key)) {
      for ($j = 0; $j -lt $out.Count; $j++) {
        if ([string]$out[$j]['modelKey'] -eq $key) {
          $out[$j]['slugs'] = @($out[$j]['slugs']) + @([string]$it.slug)
          break
        }
      }
      continue
    }
    $seen[$key] = $true
    $out += @{
      modelKey = $key; model = $mdl; short = (Get-ModelShort $mdl)
      plan = (Get-ModelPlan $mdl); slugs = @([string]$it.slug)
    }
  }
  return @($out)
}

function Get-ActiveModelsTipText {
  $list = @($script:ActiveModels)
  if ($list.Count -eq 0) { return '' }
  $parts = @()
  foreach ($m in $list) {
    $pname = [string]$script:PlanNames[[string]$m.plan]
    $s = [string]$m.short
    if (-not $s) { $s = [string]$m.model }
    $parts += "$s ($pname)"
  }
  return ($parts -join ' · ')
}

function Update-ModelPills {
  # Pills de modelos activos en la Tarjeta (debajo del modelo actual): máx. 2 + "+N" con tooltip
  if ($null -eq $ActiveModelsPanel) { return }
  $ActiveModelsPanel.Children.Clear()
  $list = @($script:ActiveModels)
  if ($list.Count -eq 0) {
    $ActiveModelsPanel.Visibility = [Windows.Visibility]::Collapsed
    return
  }
  $ActiveModelsPanel.Visibility = [Windows.Visibility]::Visible
  $maxPills = 2
  $shown = 0
  foreach ($m in $list) {
    if ($shown -ge $maxPills) { break }
    $txt = [string]$m.short
    if (-not $txt) { $txt = [string]$m.model }
    $pname = [string]$script:PlanNames[[string]$m.plan]
    $tip = [string]$m.model + ' · plan ' + $pname
    $slugs = @($m.slugs)
    if ($slugs.Count -gt 0) { $tip += ' · ' + ($slugs -join ', ') }
    $b = New-Object Windows.Controls.Border
    $b.CornerRadius = New-Object Windows.CornerRadius(9)
    $b.Height = 19
    $b.Padding = New-Object Windows.Thickness(8, 0, 8, 0)
    $b.Margin = New-Object Windows.Thickness(0, 0, 4, 0)
    $b.Background = Brush ([Windows.Media.Color]::FromRgb(0x1C, 0x26, 0x31))
    $b.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x2F, 0x41, 0x52))
    $b.BorderThickness = New-Object Windows.Thickness(1)
    $b.ToolTip = $tip
    $tb = New-Object Windows.Controls.TextBlock
    $tb.Text = $txt
    $tb.FontSize = 10.5
    $tb.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xAE, 0xBD, 0xCB))
    $tb.VerticalAlignment = [Windows.VerticalAlignment]::Center
    $b.Child = $tb
    [void]$ActiveModelsPanel.Children.Add($b)
    $shown++
  }
  if ($list.Count -gt $shown) {
    $rest = @()
    for ($i = $shown; $i -lt $list.Count; $i++) { $rest += ([string]$list[$i].short + ' (' + [string]$script:PlanNames[[string]$list[$i].plan] + ')') }
    $b2 = New-Object Windows.Controls.Border
    $b2.CornerRadius = New-Object Windows.CornerRadius(9)
    $b2.Height = 19
    $b2.Padding = New-Object Windows.Thickness(8, 0, 8, 0)
    $b2.Background = Brush ([Windows.Media.Color]::FromRgb(0x1C, 0x26, 0x31))
    $b2.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x2F, 0x41, 0x52))
    $b2.BorderThickness = New-Object Windows.Thickness(1)
    $b2.ToolTip = ($rest -join [Environment]::NewLine)
    $tb2 = New-Object Windows.Controls.TextBlock
    $tb2.Text = '+' + [string]($list.Count - $shown)
    $tb2.FontSize = 10.5
    $tb2.FontWeight = [Windows.FontWeights]::SemiBold
    $tb2.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xAE, 0xBD, 0xCB))
    $tb2.VerticalAlignment = [Windows.VerticalAlignment]::Center
    $b2.Child = $tb2
    [void]$ActiveModelsPanel.Children.Add($b2)
  }
}

function Update-ModelsUi {
  try { Update-ModelPills } catch { }
  try { Update-BarBrandTip } catch { }
  try { Update-RootTip } catch { }
  # tooltip de cada avatar: su modelo (activo) — refresca también las celdas
  try {
    $names = @($script:HermesActiveNames | Where-Object { $_ })
    $nowEpoch = ([DateTimeOffset]::UtcNow).ToUnixTimeMilliseconds() / 1000.0
    for ($i = 0; $i -lt $script:CrewCells.Count; $i++) {
      $slug = [string]$script:CrewCells[$i].meta.slug
      Set-CrewCell $i ($names -contains $slug) $nowEpoch
      Set-BarCrewCell $i ($names -contains $slug) $nowEpoch
    }
  } catch { }
}

function Update-ActiveModels {
  # Recalcular la lista (barato, sin spawn) y repintar solo si cambió (modelos o activos)
  $list = @(Get-ActiveModelsList)
  $parts = @()
  foreach ($m in $list) {
    $parts += ([string]$m.model + '|' + (@($m.slugs) -join ','))
  }
  $sig = (@($script:HermesActiveNames) -join ',') + '::' + ($parts -join ';')
  if ($sig -eq $script:ActiveModelsSig) { return }
  $script:ActiveModelsSig = $sig
  $script:ActiveModels = @($list)
  Update-ModelsUi
}

function Update-GoUi {
  # Pie, tooltips y títulos del bloque de límites según el plan elegido
  $p = $script:Plan
  $name = [string]$script:PlanNames[$p]
  if ($p -eq 'go') {
    $t = Get-GoStateTexts
    if ($script:GoState -eq 'ok') { $script:GoShort = ''; $script:GoShortLong = '' }
    else { $script:GoShort = [string]$t[0]; $script:GoShortLong = [string]$t[1] }
  } else {
    $u = $script:HermesUsage[$p]
    $prov = [string]$script:PlanProviders[$p]
    $st = if ($null -ne $u) { [string]$u.state } else { 'idle' }
    if ($st -eq 'ok') { $script:GoShort = ''; $script:GoShortLong = '' }
    elseif ($st -eq 'loading' -or $st -eq 'idle') {
      $script:GoShort = "Plan ${name}: consultando…"
      $script:GoShortLong = "Plan ${name}: consultando límites con hermes usage --json --provider $prov…"
    } else {
      $script:GoShort = "Plan ${name}: sin datos"
      $msg = ''
      if ($null -ne $u) { $msg = [string]$u.msg }
      if ($msg) { $script:GoShortLong = "Plan ${name}: sin datos ($msg)" }
      else { $script:GoShortLong = "Plan ${name}: sin datos — hermes usage --json --provider $prov no devolvió ventanas" }
    }
  }
  $goTip = ((Get-PlanTipLines) -join [Environment]::NewLine)
  $GoTitle.ToolTip = $goTip
  $Meters.ToolTip = $goTip
  Update-Footnote
  Update-BarPlanTip
}
function Set-Meter([string]$kind, $meter) {
  $bar    = $script:Bars[$kind]
  $pctT   = $script:Pcts[$kind]
  $rstT   = $script:Resets[$kind]
  $track  = $script:Tracks[$kind]
  $rstBox = $script:ResetBoxes[$kind]
  if ($null -eq $meter) {
    $pctT.Text = '—'
    $pctT.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xF3, 0xF6, 0xFA))
    $rstT.Text = ''
    $rstBox.Visibility = [Windows.Visibility]::Collapsed
    $bar.Width = 0
    $bar.Background = Brush ([Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B))
    if ($bar.Effect) { $bar.Effect.Color = [Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B) }
    return
  }
  $pct = [double]$meter.percent
  if ($pct -lt 0) { $pct = 0 } elseif ($pct -gt 100) { $pct = 100 }
  $pctT.Text = if ($pct -lt 10) { [string]::Format($inv, '{0:N1}%', $pct) } else { [string]::Format($inv, '{0:N0}%', $pct) }
  $pctT.Foreground = Brush (Get-PctColor $pct)
  $bar.Background = Brush (Get-BarColor $pct)
  if ($bar.Effect) { $bar.Effect.Color = Get-BarColor $pct }
  $rst = Fmt-Reset $meter.resetsAt $kind
  $rstT.Text = $rst
  $rstBox.Visibility = if ($rst) { [Windows.Visibility]::Visible } else { [Windows.Visibility]::Collapsed }
  $tw = $track.ActualWidth
  if ($tw -le 0) { $tw = 232 }
  $w = [Math]::Round($tw * ($pct / 100.0), 1)
  if ($pct -gt 0 -and $w -lt 2) { $w = 2 }
  $bar.Width = $w
}
function Set-BarMeter([string]$kind, $meter) {
  # Mini-barra de PLAN GO en la Barra compacta (spec v4c): riel 90x4, % 10 Bold, teal (5 h) / verde (Sem) / ámbar (Mes).
  # Override >=70: % ámbar #F5B544 + relleno #ECA92A; >=90: % #FF7B7B + relleno #FF6B6B. Sin glow (rendimiento).
  $pctT  = $script:BarPcts[$kind]
  $fill  = $script:BarFills[$kind]
  $track = $script:BarTracks[$kind]
  if ($null -eq $pctT) { return }
  $pal = switch ($kind) {
    'weekly'  { @{ pct = '#5AE39A'; bar = '#24C371' } }
    'monthly' { @{ pct = '#F6B93F'; bar = '#ECA92A' } }
    default   { @{ pct = '#5CE6DA'; bar = '#2DBCB1' } }
  }
  if ($null -eq $meter) {
    $pctT.Text = '—'
    $pctT.Foreground = Brush (HexColor '#F3F6FA')
    $fill.Width = 0
    return
  }
  $pct = [double]$meter.percent
  if ($pct -lt 0) { $pct = 0 } elseif ($pct -gt 100) { $pct = 100 }
  $pctT.Text = Fmt-Pct $pct
  if ($pct -ge 90) {
    $pctT.Foreground = Brush (HexColor '#FF7B7B')
    $fill.Background = Brush (HexColor '#FF6B6B')
  } elseif ($pct -ge 70) {
    $pctT.Foreground = Brush (HexColor '#F5B544')
    $fill.Background = Brush (HexColor '#ECA92A')
  } else {
    $pctT.Foreground = Brush (HexColor $pal.pct)
    $fill.Background = Brush (HexColor $pal.bar)
  }
  $w = 0
  if ($pct -gt 0) {
    $tw = 90.0
    try { if ($track.ActualWidth -gt 0) { $tw = [double]$track.ActualWidth } } catch { }
    $w = [Math]::Round($tw * ([Math]::Min($pct, 100) / 100.0), 1)
    if ($w -lt 2) { $w = 2 }
    if ($w -gt $tw) { $w = $tw }
  }
  $fill.Width = $w
}
function Apply-Go {
  # Render del bloque de límites del plan elegido (Go / Claude / ChatGPT) en Tarjeta y Barra.
  # Se adapta a 1-3 filas: las filas sobrantes se colapsan; la Barra centra verticalmente.
  $view = Get-PlanView
  $rows = @($view.rows)
  $p = $script:Plan
  $script:PlanRows = $rows
  $script:PlanState = [string]$view.state
  $script:PlanName = [string]$view.planName
  $lim = $false
  foreach ($r in $rows) {
    if ($null -ne $r.meter -and [bool]$r.meter.limited) { $lim = $true }
  }
  $script:Limited = $lim
  try { $GoTitle.Text = [string]$script:PlanTitles[$p] } catch { }
  try { if ($BarPlanInitial) { $BarPlanInitial.Text = [string]$script:PlanInitials[$p] } } catch { }
  for ($i = 0; $i -lt 3; $i++) {
    $k = $script:PlanKinds[$i]
    $rowEl = $script:MeterRows[$i]
    $barEl = $script:BarRows[$i]
    if ($i -lt $rows.Count) {
      if ($rowEl) { $rowEl.Visibility = [Windows.Visibility]::Visible }
      if ($barEl) { $barEl.Visibility = [Windows.Visibility]::Visible }
      $isLast = ($i -eq ($rows.Count - 1))
      if ($rowEl) { try { $rowEl.Margin = New-Object Windows.Thickness(0, 0, 0, $(if ($isLast) { 0 } else { 9 })) } catch { } }
      if ($script:MeterLabelEls[$i]) { $script:MeterLabelEls[$i].Text = [string]$rows[$i].labelLong }
      if ($script:BarLabelEls[$i]) { $script:BarLabelEls[$i].Text = [string]$rows[$i].labelShort }
      Set-Meter $k $rows[$i].meter
      Set-BarMeter $k $rows[$i].meter
    } else {
      if ($rowEl) { $rowEl.Visibility = [Windows.Visibility]::Collapsed }
      if ($barEl) { $barEl.Visibility = [Windows.Visibility]::Collapsed }
      Set-Meter $k $null
      Set-BarMeter $k $null
    }
  }
  Update-GoUi
  try { Set-Status } catch { }
}

# ---------------------------------------------------------------- data
function Test-OpenCodeOpen {
  # ¿hay un cliente de OpenCode abierto? (desktop app o TUI, no el servicio)
  try {
    $procs = Get-CimInstance Win32_Process -Filter "Name='opencode.exe'" -ErrorAction SilentlyContinue
    foreach ($p in @($procs)) {
      if (-not $p) { continue }
      if ($p.ExecutablePath -and $p.ExecutablePath -like '*ai.opencode.desktop*') { return $true }
      if ($p.CommandLine -and $p.CommandLine -notmatch 'serve\s+--service') { return $true }
    }
  } catch { }
  return $false
}

function Get-HttpStatus($err) {
  $e = $err
  for ($i = 0; $i -lt 6 -and $null -ne $e; $i++) {
    if ($e -is [System.Net.WebException]) {
      if ($null -ne $e.Response) {
        try { return [int]$e.Response.StatusCode } catch { }
      }
      return 0
    }
    $e = $e.InnerException
  }
  return $null
}

function Convert-Meter($m) {
  if ($null -eq $m) { return $null }
  $pct = 0.0
  try { $pct = [double]$m.percent } catch { $pct = 0.0 }
  if ([double]::IsNaN($pct) -or [double]::IsInfinity($pct)) { $pct = 0.0 }
  $lim = ([bool]$m.limited) -or ($m.status -eq 'rate-limited')
  $iso = $null
  if ($null -ne $m.resetsAt) {
    $raw = [string]$m.resetsAt
    if ($raw -match '^\d+$') {
      try { $iso = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$raw).ToString('o') } catch { $iso = $null }
    } else {
      $iso = $raw
    }
  }
  return @{ percent = $pct; limited = $lim; resetsAt = $iso }
}

function Convert-GoUsage($u) {
  if ($null -eq $u) { return $null }
  if ($null -eq $u.rolling -and $null -eq $u.weekly -and $null -eq $u.monthly) { return $null }
  return @{
    rolling = (Convert-Meter $u.rolling)
    weekly  = (Convert-Meter $u.weekly)
    monthly = (Convert-Meter $u.monthly)
  }
}

function Get-GoKey {
  try {
    $creds = (Invoke-OC '/api/credential' 6).data
    $c = $creds | Where-Object { $_.integrationID -eq 'opencode-go' -and $_.active -eq $true } | Select-Object -First 1
    if ($c -and $c.value -and $c.value.type -eq 'key' -and $c.value.key) { return [string]$c.value.key }
  } catch { }
  return $null
}

function Start-GoApiFetch([string]$key, [string]$source) {
  try {
    $wc = [System.Net.WebClient]::new()
    $wc.Headers.Add('Authorization', "Bearer $key")
    $wc.Headers.Add('User-Agent', 'OpenCodeUsageOverlay/1.0')
    $wc.Headers.Add('x-opencode-session', 'ses_usage_overlay')
    $script:GoClient = $wc
    $script:GoApiSource = $source
    $script:GoSource = $source
    $script:GoState = 'loading'
    $script:GoTask = $wc.DownloadStringTaskAsync('https://opencode.ai/inference/go/v1/usage')
    Update-GoUi
    return $true
  } catch {
    $script:GoTask = $null
    if ($script:GoClient) { try { $script:GoClient.Dispose() } catch { }; $script:GoClient = $null }
    return $false
  }
}

function Start-GoFetch {
  $script:LastGo = Get-Date
  $reason = $null

  # (a) fuente preferida y local: server local de OpenCode (sin key, sin internet)
  if ($script:Auth) {
    try {
      $r = Invoke-OC '/api/experimental/usage/limits' 6
      $data = $r.data
      if ($null -ne $data) {
        $go = Convert-GoUsage $data.go
        if ($null -ne $go) {
          $script:Go = $go
          $script:GoSource = 'local'
          $script:GoState = 'ok'
          $script:GoFails = 0
          Apply-Go
          Set-Status
          return
        }
        if ($data.workspace) { $reason = 'no-plan' } else { $reason = 'no-cred' }
      } else {
        $reason = 'no-cred'
      }
    } catch {
      $st = Get-HttpStatus $_.Exception
      if ($st -eq 404) { $reason = 'unsupported' } else { $reason = 'no-cred' }
    }
  } else {
    $reason = 'no-cred'
  }

  # (b) credencial opencode-go activa en el server local
  $key = Get-GoKey
  if ($key) {
    $script:GoKey = $key
    if (Start-GoApiFetch $key 'credential') { return }
  }

  # (c) variable de entorno
  $envKey = [string]$env:OPENCODE_GO_API_KEY
  if ($envKey) {
    $script:GoKey = $envKey
    if (Start-GoApiFetch $envKey 'env') { return }
  }

  # (d) sin fuente
  $script:GoKey = $null
  $script:Go = $null
  $script:GoTask = $null
  if ($reason -eq 'no-plan') {
    $script:GoSource = 'local'
    $script:GoState = 'no-plan'
  } elseif ($reason -eq 'unsupported') {
    $script:GoSource = 'none'
    $script:GoState = 'unsupported'
  } else {
    $script:GoSource = 'none'
    $script:GoState = 'no-cred'
  }
  Apply-Go
  Set-Status
}

function Check-GoTask {
  if ($null -eq $script:GoTask -or -not $script:GoTask.IsCompleted) { return }
  try {
    $json = $script:GoTask.GetAwaiter().GetResult()
    $u = ($json | ConvertFrom-Json).usage
    $norm = Convert-GoUsage $u
    if ($null -ne $norm) {
      $script:Go = $norm
      $script:GoSource = $script:GoApiSource
      $script:GoState = 'ok'
      $script:GoFails = 0
    } else {
      $script:GoFails++
      if ($script:GoFails -ge 2) { $script:Go = $null; $script:GoState = 'net-error' }
    }
  } catch {
    $status = Get-HttpStatus $_.Exception
    $script:GoFails++
    if ($status -eq 401 -or $status -eq 403) {
      $script:GoKey = $null
      $script:Go = $null
      $script:GoState = 'rejected'
    } elseif ($script:GoFails -ge 2) {
      $script:Go = $null
      $script:GoState = 'net-error'
    }
  } finally {
    $script:GoTask = $null
    if ($script:GoClient) { try { $script:GoClient.Dispose() } catch { }; $script:GoClient = $null }
    Apply-Go
    Set-Status
  }
}

function Update-Local {
  $script:LastLocal = Get-Date
  try {
    $resp = Invoke-OC '/api/session?limit=3' 6
    $s = @($resp.data) | Sort-Object { [double]$_.time.updated } -Descending | Select-Object -First 1
    if (-not $s) { Set-Online $false; return }

    $t = $s.tokens
    $total = [double]$t.input + [double]$t.output + [double]$t.reasoning
    $SessionTokens.Text = Fmt-Tokens $total
    $SessionCost.Text = Fmt-Usd ([double]$s.cost)
    if ($s.model) {
      $full = "$($s.model.providerID)/$($s.model.id)"
      $ModelText.Text = $full
      $script:ModelFull = $full
    }

    $script:CurSessionId = [string]$s.id
    $script:CurSessionTokens = $total
    $script:CurSessionCost = [double]$s.cost

    if ($script:TodayBaseId -and $script:TodayBaseId -ne $script:CurSessionId) {
      $script:LastToday = [DateTime]::MinValue
    }

    # "Hoy" en vivo: base del último stats + delta de la sesión activa
    $todayVal = 0.0
    $todayCostVal = 0.0
    if ($script:TodayBaseId -and $script:TodayBaseId -eq $script:CurSessionId) {
      $todayVal = $script:TodayBaseTokens + [Math]::Max(0, $total - $script:TodayBaseSessionTokens)
      $todayCostVal = $script:TodayBaseCost + [Math]::Max(0, [double]$s.cost - $script:TodayBaseSessionCost)
    }
    # el stats puede ir un paso atrás: si la sesión arrancó hoy, nunca mostrar menos que ella
    $startToday = ([DateTimeOffset](Get-Date).Date).ToUnixTimeMilliseconds()
    if ([double]$s.time.created -ge $startToday) {
      $todayVal = [Math]::Max($todayVal, $total)
      $todayCostVal = [Math]::Max($todayCostVal, [double]$s.cost)
    }
    $TodayTokens.Text = Fmt-Tokens $todayVal
    $TodayCost.Text = Fmt-Usd $todayCostVal

    $age = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [double]$s.time.updated
    $script:Busy = ($age -lt 9000)
    Set-Online $true
    Set-Status

    $script:RootTipBase = @(
      "Modelo: $($s.model.providerID)/$($s.model.id)"
      "Entrada: $(Fmt-Tokens ([double]$t.input))"
      "Salida: $(Fmt-Tokens ([double]$t.output))"
      "Razonamiento: $(Fmt-Tokens ([double]$t.reasoning))"
      "Caché leída: $(Fmt-Tokens ([double]$t.cache.read))"
      "Caché escrita: $(Fmt-Tokens ([double]$t.cache.write))"
    ) -join [Environment]::NewLine
    Update-RootTip
    Update-BarBrandTip
  } catch {
    Set-Online $false
  }
}

function Update-Today {
  $script:LastToday = Get-Date
  try {
    $from = ([DateTimeOffset](Get-Date).Date).ToUnixTimeMilliseconds()
    $to   = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $r = Invoke-OC "/api/experimental/session/stats?from=$from&to=$to&tools=none" 12
    $d = $r.data
    if (-not $d) { return }
    $t = $d.tokens
    $total = [double]$t.input + [double]$t.output + [double]$t.reasoning
    $script:TodayBaseTokens = $total
    $script:TodayBaseCost = [double]$d.cost
    $script:TodayBaseId = $script:CurSessionId
    $script:TodayBaseSessionTokens = $script:CurSessionTokens
    $script:TodayBaseSessionCost = $script:CurSessionCost
    $TodayTokens.Text = Fmt-Tokens $total
    $TodayCost.Text = Fmt-Usd ([double]$d.cost)
    $steps = 0
    try { $steps = [int]$d.steps } catch { $steps = 0 }
    if ($total -le 0 -and $steps -lt 1) {
      $script:TodayNote = 'sin actividad local hoy'
    } else {
      $script:TodayNote = "$steps pasos hoy · caché $(Fmt-Tokens ([double]$t.cache.read))"
    }
    Update-Footnote
    Update-BarBrandTip
    Update-BarPlanTip
  } catch {
    $TodayTokens.Text = '—'
    $TodayCost.Text = '—'
    $script:TodayNote = 'sin datos de hoy'
    Update-Footnote
    Update-BarBrandTip
    Update-BarPlanTip
  }
}

# ---------------------------------------------------------------- hermes
function Read-HermesGatewayState {
  try {
    if (-not (Test-Path $script:HermesStatePath)) { return $null }
    return (Get-Content $script:HermesStatePath -Raw -ErrorAction Stop | ConvertFrom-Json)
  } catch { return $null }
}

function Get-HermesLoopbackPorts([int]$gwPid) {
  # Puertos en LISTEN del PID del gateway, solo direcciones loopback.
  $ports = New-Object System.Collections.Generic.List[int]
  if ($gwPid -le 0) { return @() }
  $ok = $false
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'netstat.exe'
    $psi.Arguments = '-ano -p TCP'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $txt = $p.StandardOutput.ReadToEnd()
    [void]$p.WaitForExit(1500)
    try { $p.Dispose() } catch { }
    foreach ($line in ($txt -split "`r?`n")) {
      $m = [regex]::Match($line, '^\s*TCP\s+(\S+):(\d+)\s+\S+\s+LISTENING\s+(\d+)\s*$')
      if (-not $m.Success) { continue }
      if ([int]$m.Groups[3].Value -ne $gwPid) { continue }
      $addr = $m.Groups[1].Value
      if (@('127.0.0.1', '[::1]', '::1') -notcontains $addr) { continue }
      $port = 0
      if ([int]::TryParse($m.Groups[2].Value, [ref]$port) -and $port -ge 1 -and $port -le 65535) {
        if (-not $ports.Contains($port)) { $ports.Add($port) }
      }
    }
    $ok = $true
  } catch { $ok = $false }
  if (-not $ok) {
    # equivalente lento pero nativo de Windows (por si netstat no está)
    try {
      foreach ($c in @(Get-NetTCPConnection -State Listen -OwningProcess $gwPid -ErrorAction SilentlyContinue)) {
        if (-not $c) { continue }
        $addr = [string]$c.LocalAddress
        if (@('127.0.0.1', '::1', '[::1]') -notcontains $addr) { continue }
        $port = [int]$c.LocalPort
        if ($port -ge 1 -and $port -le 65535 -and -not $ports.Contains($port)) { $ports.Add($port) }
      }
    } catch { }
  }
  return @($ports)
}

function Get-HermesCandidateBases([int]$gwPid) {
  $out = @()
  foreach ($port in @(Get-HermesLoopbackPorts $gwPid)) {
    $b = Test-LoopbackBaseUrl ("http://127.0.0.1:$port")
    if ($b) { $out += $b }
  }
  return $out
}

function Test-HermesStatus([string]$base) {
  # GET /api/status del gateway local: solo loopback (base ya validada),
  # sin auth, sin cookies, sin headers extra. 200 + JSON con gateway_running.
  if (-not (Test-LoopbackBaseUrl $base)) { return $null }
  $resp = $null
  try {
    $req = [System.Net.HttpWebRequest]::Create($base + '/api/status')
    $req.Method = 'GET'
    $req.Timeout = 500
    $req.ReadWriteTimeout = 500
    $req.Proxy = $null
    $req.KeepAlive = $false
    $req.AllowAutoRedirect = $false
    $resp = $req.GetResponse()
    if ([int]$resp.StatusCode -ne 200) { return $null }
    $sr = New-Object System.IO.StreamReader($resp.GetResponseStream())
    $txt = $sr.ReadToEnd()
    $sr.Close()
    if (-not $txt) { return $null }
    $obj = $txt | ConvertFrom-Json
    if ($null -eq $obj) { return $null }
    if (-not ($obj.PSObject.Properties.Name -contains 'gateway_running')) { return $null }
    return $obj
  } catch {
    return $null
  } finally {
    if ($resp) { try { $resp.Close() } catch { } }
  }
}

function Get-HermesHttpStatus {
  # Puerto dinamico: se cachea ~60 s y se redescubre ante fallo.
  $st = Read-HermesGatewayState
  $gwPid = 0
  if ($st -and $null -ne $st.pid) { try { $gwPid = [int]$st.pid } catch { $gwPid = 0 } }
  $rediscover = (-not $script:HermesUrl) -or (((Get-Date) - $script:HermesPortsAt).TotalSeconds -ge 60)
  if ($rediscover) {
    $script:HermesPortsAt = Get-Date
    $script:HermesUrl = $null
    if ($gwPid -gt 0) {
      foreach ($base in @(Get-HermesCandidateBases $gwPid)) {
        $o = Test-HermesStatus $base
        if ($o) { $script:HermesUrl = $base; return $o }
      }
    }
    return $null
  }
  $o = Test-HermesStatus $script:HermesUrl
  if ($o) { return $o }
  # el puerto cacheado dejó de responder: redescubrir ahora (una vez)
  $script:HermesUrl = $null
  $script:HermesPortsAt = Get-Date
  if ($gwPid -gt 0) {
    foreach ($base in @(Get-HermesCandidateBases $gwPid)) {
      $o = Test-HermesStatus $base
      if ($o) { $script:HermesUrl = $base; return $o }
    }
  }
  return $null
}

function Get-HermesSpendTip {
  if (-not $script:HermesSpendOk) {
    if ($script:HermesSpendNote) { return "Hermes hoy: sin datos ($($script:HermesSpendNote))" }
    return 'Hermes hoy: sin datos'
  }
  return "Hermes hoy: $(Fmt-Tokens $script:HermesTodayTokens) tok (entrada+salida+razonamiento) · $($script:HermesTodayProfiles) perfiles con actividad, $($script:HermesTodaySessions) sesiones · caché leída $(Fmt-Tokens $script:HermesTodayCache) · state.db read-only (coalesce(last_activity_at,started_at) >= 00:00 local, archived=0, incluye sesiones hidden)"
}

function Get-HermesShortName([string]$slug) {
  $s = ([string]$slug).Trim().ToLowerInvariant()
  if (-not $s) { return '' }
  $i = $s.IndexOf('-')
  if ($i -gt 0) { return $s.Substring(0, $i) }
  return $s
}

function Get-HermesTip {
  $lines = @()
  if ($script:HermesSource -eq 'none') {
    $lines += 'Hermes: sin gateway'
  } else {
    $src = 'GET /api/status local (loopback, sin auth)'
    if ($script:HermesSource -eq 'state') { $src = 'gateway_state.json (fallback)' }
    $gst = $script:HermesStateName
    if (-not $gst) { $gst = 'running' }
    $lines += "Hermes: gateway $gst · $($script:HermesAgents) agentes activos (gateway) · $($script:HermesSessions) sesiones activas · fuente: $src"
    if ($script:HermesUpdatedAt) {
      $when = [string]$script:HermesUpdatedAt
      try { $when = [DateTimeOffset]::Parse($script:HermesUpdatedAt, $inv).ToLocalTime().ToString('HH:mm:ss', $inv) } catch { }
      $lines += "Hermes gateway actualizado: $when"
    }
  }
  if ($script:HermesSpendOk) {
    $w = [int]$script:HermesActiveWindow
    if ($w -le 0) { $w = 150 }
    $names = @($script:HermesActiveNames)
    if ($names.Count -gt 0) {
      $lines += "Hermes perfiles con actividad en los últimos $w s: $($names -join ', ')"
    } else {
      $lines += "Hermes perfiles con actividad en los últimos $w s: ninguno"
    }
  }
  $lines += (Get-HermesSpendTip)
  return ($lines -join [Environment]::NewLine)
}

function Update-RootTip {
  $tip = $script:RootTipBase
  if ($script:HermesSource -ne 'none' -or $script:HermesSpendOk) {
    $h = Get-HermesTip
    if ($h) {
      if ($tip) { $tip = $tip + [Environment]::NewLine + [Environment]::NewLine + $h } else { $tip = $h }
    }
  }
  $am = Get-ActiveModelsTipText
  if ($am) {
    if ($tip) { $tip = $tip + [Environment]::NewLine + "Modelos activos: $am" } else { $tip = "Modelos activos: $am" }
  }
  if ($tip) { $Root.ToolTip = $tip } else { $Root.ToolTip = $null }
}

# ---------------------------------------------------------------- tripulación (tira fija de 7)
$script:AvatarsDir   = Join-Path $PSScriptRoot 'avatars'
$script:AvatarCache  = @{}
# Tripulación fija (spec v3 §7.1): orden, nombre y rol literales; solo estos 7 entran en la tira
$script:CrewMeta = @(
  @{ slug = 'luffy-orquestador'; name = 'Luffy';   role = 'Capitán' },
  @{ slug = 'zoro-dev';          name = 'Zoro';    role = 'Desarrollo' },
  @{ slug = 'nami-producto';     name = 'Nami';    role = 'Producto' },
  @{ slug = 'usopp-ux';          name = 'Usopp';   role = 'Diseño UX/UI' },
  @{ slug = 'franky-arquitecto'; name = 'Franky';  role = 'Arquitecto de software' },
  @{ slug = 'chopper-qa';        name = 'Chopper'; role = 'QA / Tester' },
  @{ slug = 'robin-control';     name = 'Robin';   role = 'Control de calidad' }
)
$script:CrewCells = @()

function Resolve-AvatarKey([string]$slug) {
  # slug de perfil -> archivo local avatars\<slug>.png (solo [a-z0-9-]); si no existe, genérico
  $s = ([string]$slug).Trim().ToLowerInvariant()
  if ($s -and $s -match '^[a-z0-9][a-z0-9-]{0,40}$') {
    $p = Join-Path $script:AvatarsDir ($s + '.png')
    if (Test-Path -LiteralPath $p) { return $s }
  }
  return 'generico'
}
function Get-AvatarBitmap([string]$key) {
  if ($script:AvatarCache.ContainsKey($key)) { return $script:AvatarCache[$key] }
  $p = Join-Path $script:AvatarsDir ($key + '.png')
  if (-not (Test-Path -LiteralPath $p)) {
    if ($key -ne 'generico') { return (Get-AvatarBitmap 'generico') }
    return $null
  }
  try {
    $bmp = New-Object Windows.Media.Imaging.BitmapImage
    $fs = [System.IO.File]::OpenRead($p)
    try {
      $bmp.BeginInit()
      $bmp.CacheOption = [Windows.Media.Imaging.BitmapCacheOption]::OnLoad
      $bmp.CreateOptions = [Windows.Media.Imaging.BitmapCreateOptions]::IgnoreColorProfile
      $bmp.StreamSource = $fs
      $bmp.EndInit()
    } finally { $fs.Close() }
    $bmp.Freeze()
  } catch { $bmp = $null }
  $script:AvatarCache[$key] = $bmp
  return $bmp
}

function Initialize-CrewStrip {
  # 7 columnas * fijas: avatar 34 (foto real de avatars\<slug>.png) + aro + pill 18 solapado + nombre
  $script:CrewCells = @()
  $white = Brush ([Windows.Media.Color]::FromRgb(0xF3, 0xF6, 0xFA))
  for ($i = 0; $i -lt $script:CrewMeta.Count; $i++) {
    $m = $script:CrewMeta[$i]
    $col = New-Object Windows.Controls.StackPanel
    $col.HorizontalAlignment = [Windows.HorizontalAlignment]::Center
    [Windows.Controls.Grid]::SetColumn($col, $i)

    $avGrid = New-Object Windows.Controls.Grid
    $avGrid.Width = 40; $avGrid.Height = 40
    $avGrid.HorizontalAlignment = [Windows.HorizontalAlignment]::Center

    $img = New-Object Windows.Controls.Image
    $img.Width = 34; $img.Height = 34
    $img.HorizontalAlignment = [Windows.HorizontalAlignment]::Center
    $img.VerticalAlignment = [Windows.VerticalAlignment]::Center
    [Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [Windows.Media.BitmapScalingMode]::HighQuality)
    $img.Source = Get-AvatarBitmap (Resolve-AvatarKey ([string]$m.slug))
    [void]$avGrid.Children.Add($img)

    $ring = New-Object System.Windows.Shapes.Ellipse
    $ring.Width = 33; $ring.Height = 33
    $ring.StrokeThickness = 2
    $ring.Stroke = Brush ([Windows.Media.Color]::FromRgb(0x6E, 0x80, 0x92))
    $ring.HorizontalAlignment = [Windows.HorizontalAlignment]::Center
    $ring.VerticalAlignment = [Windows.VerticalAlignment]::Center
    [void]$avGrid.Children.Add($ring)

    $pill = New-Object Windows.Controls.Border
    $pill.CornerRadius = New-Object Windows.CornerRadius(9)
    $pill.Height = 18
    $pill.Padding = New-Object Windows.Thickness(6, 0, 8, 0)
    $pill.Margin = New-Object Windows.Thickness(0, -9, 0, 0)
    $pill.HorizontalAlignment = [Windows.HorizontalAlignment]::Center
    $pill.BorderThickness = New-Object Windows.Thickness(1)

    $nm = New-Object Windows.Controls.TextBlock
    $nm.Text = [string]$m.name
    $nm.FontSize = 13
    $nm.FontWeight = [Windows.FontWeights]::SemiBold
    $nm.Foreground = $white
    $nm.HorizontalAlignment = [Windows.HorizontalAlignment]::Center
    $nm.Margin = New-Object Windows.Thickness(0, 6, 0, 0)

    [void]$col.Children.Add($avGrid)
    [void]$col.Children.Add($pill)
    [void]$col.Children.Add($nm)
    [void]$CrewGrid.Children.Add($col)
    $script:CrewCells += @{ meta = $m; col = $col; img = $img; ring = $ring; pill = $pill; nameBlock = $nm }
  }
}

function Set-CrewCell([int]$idx, [bool]$active, [double]$nowEpoch) {
  # una columna: activo = aro verde 34 (3 DIP, halo) + pill "● Activo"; reposo = aro gris 33 (2) + "zZ Zzz"
  $cell = $script:CrewCells[$idx]
  $m = $cell.meta
  $ring = $cell.ring
  $pill = $cell.pill
  if ($active) {
    $ring.Width = 34; $ring.Height = 34
    $ring.StrokeThickness = 3
    $ring.Stroke = Brush ([Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B))
    $glow = New-Object Windows.Media.Effects.DropShadowEffect
    $glow.BlurRadius = 11
    $glow.ShadowDepth = 0
    $glow.Opacity = 0.85
    $glow.Color = [Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B)
    $ring.Effect = $glow
    $pill.Background = Brush ([Windows.Media.Color]::FromRgb(0x12, 0x30, 0x1F))
    $pill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x2E, 0x9E, 0x6E))
    $row = New-Object Windows.Controls.StackPanel
    $row.Orientation = [Windows.Controls.Orientation]::Horizontal
    $row.VerticalAlignment = [Windows.VerticalAlignment]::Center
    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Width = 6; $dot.Height = 6
    $dot.Fill = Brush ([Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B))
    $dot.VerticalAlignment = [Windows.VerticalAlignment]::Center
    $dot.Margin = New-Object Windows.Thickness(0, 0, 4, 0)
    [void]$row.Children.Add($dot)
    $tb = New-Object Windows.Controls.TextBlock
    $tb.Text = 'Activo'
    $tb.FontSize = 10
    $tb.FontWeight = [Windows.FontWeights]::SemiBold
    $tb.Foreground = Brush ([Windows.Media.Color]::FromRgb(0x56, 0xE4, 0xA6))
    $tb.VerticalAlignment = [Windows.VerticalAlignment]::Center
    [void]$row.Children.Add($tb)
    $pill.Child = $row
  } else {
    $ring.Width = 33; $ring.Height = 33
    $ring.StrokeThickness = 2
    $ring.Stroke = Brush ([Windows.Media.Color]::FromRgb(0x6E, 0x80, 0x92))
    $ring.Effect = $null
    $pill.Background = Brush ([Windows.Media.Color]::FromRgb(0x1B, 0x25, 0x30))
    $pill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x36, 0x43, 0x4F))
    $tb = New-Object Windows.Controls.TextBlock
    $tb.Text = 'zZ Zzz'
    $tb.FontSize = 10
    $tb.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xA6, 0xB3, 0xC4))
    $tb.VerticalAlignment = [Windows.VerticalAlignment]::Center
    $pill.Child = $tb
  }
  # tooltip por columna (spec v3 §7.5): nombre · rol — estado (+ lease o última actividad)
  $tip = Get-CrewCellTip $m $active $nowEpoch
  $cell.col.ToolTip = $tip
  $cell.img.ToolTip = $tip
}

function Get-CrewCellTip($m, [bool]$active, [double]$nowEpoch) {
  if ($active) {
    $tip = "$($m.name) · $($m.role) — activo"
    $lease = $script:HermesCrewLease[[string]$m.slug]
    if ($null -ne $lease -and $nowEpoch -lt [double]$lease.until) {
      $tip += " (trabajando hace $(Fmt-Duration ($nowEpoch - [double]$lease.since)))"
    }
    $mdl = Get-ModelClean ([string]$script:HermesCrewModel[[string]$m.slug])
    if (-not $mdl) {
      $e = $script:HermesModelMap[[string]$m.slug]
      if ($null -ne $e) { $mdl = [string]$e.model }
    }
    if ($mdl) {
      $short = Get-ModelShort $mdl
      if ($short) { $tip += " · modelo $short" }
    }
    return $tip
  }
  $tip = "$($m.name) · $($m.role) — en reposo"
  $desc = [string]$script:HermesCrewDesc[[string]$m.slug]
  if ($desc) { $tip += " · Última actividad: $desc" }
  return $tip
}

$script:BarCrewCells = @()
function Initialize-BarCrewStrip {
  # Barra compacta (spec v4c): 7 celdas fijas de 32x32 en una fila (gap 4, avatar 30, aro 32 de 2 px).
  # activo = aro verde #3BD98B + punto 8 abajo-derecha; reposo = aro gris #76889A + avatar atenuado 0.55.
  # (El globito z² de 12 px no se lee a 30 DIP en la prueba 3x: se elige la variante de opacidad 0.55, spec v4c.)
  # Sin nombres visibles (tooltip por avatar). Sin glow ni halo (rendimiento).
  $script:BarCrewCells = @()
  for ($i = 0; $i -lt $script:CrewMeta.Count; $i++) {
    $m = $script:CrewMeta[$i]
    $cell = New-Object Windows.Controls.Grid
    $cell.Width = 32; $cell.Height = 32
    $cell.Background = [Windows.Media.Brushes]::Transparent
    if ($i -lt ($script:CrewMeta.Count - 1)) { $cell.Margin = New-Object Windows.Thickness(0, 0, 4, 0) }

    $img = New-Object Windows.Controls.Image
    $img.Width = 30; $img.Height = 30
    $img.HorizontalAlignment = [Windows.HorizontalAlignment]::Center
    $img.VerticalAlignment = [Windows.VerticalAlignment]::Center
    [Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [Windows.Media.BitmapScalingMode]::HighQuality)
    $img.Source = Get-AvatarBitmap (Resolve-AvatarKey ([string]$m.slug))
    [void]$cell.Children.Add($img)

    $ring = New-Object System.Windows.Shapes.Ellipse
    $ring.Width = 32; $ring.Height = 32
    $ring.StrokeThickness = 2
    $ring.Stroke = Brush ([Windows.Media.Color]::FromRgb(0x76, 0x88, 0x9A))
    $ring.HorizontalAlignment = [Windows.HorizontalAlignment]::Center
    $ring.VerticalAlignment = [Windows.VerticalAlignment]::Center
    [void]$cell.Children.Add($ring)

    $dot = New-Object System.Windows.Shapes.Ellipse
    $dot.Width = 8; $dot.Height = 8
    $dot.Fill = Brush ([Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B))
    $dot.Stroke = Brush ([Windows.Media.Color]::FromRgb(0x0E, 0x18, 0x23))
    $dot.StrokeThickness = 1.4
    $dot.HorizontalAlignment = [Windows.HorizontalAlignment]::Right
    $dot.VerticalAlignment = [Windows.VerticalAlignment]::Bottom
    $dot.Visibility = [Windows.Visibility]::Collapsed
    [void]$cell.Children.Add($dot)

    [void]$BarCrewRow.Children.Add($cell)
    $script:BarCrewCells += @{ meta = $m; cell = $cell; img = $img; ring = $ring; dot = $dot }
  }
}

function Set-BarCrewCell([int]$idx, [bool]$active, [double]$nowEpoch) {
  # activo = aro 32 #3BD98B 2 px + punto 8 #3BD98B abajo-derecha, avatar opacidad 1;
  # reposo = aro 32 #76889A 2 px + avatar atenuado 0.55 (sin halo, sin globito)
  $c = $script:BarCrewCells[$idx]
  $m = $c.meta
  $c.ring.StrokeThickness = 2
  if ($active) {
    $c.ring.Stroke = Brush ([Windows.Media.Color]::FromRgb(0x3B, 0xD9, 0x8B))
    $c.dot.Visibility = [Windows.Visibility]::Visible
    $c.img.Opacity = 1.0
  } else {
    $c.ring.Stroke = Brush ([Windows.Media.Color]::FromRgb(0x76, 0x88, 0x9A))
    $c.dot.Visibility = [Windows.Visibility]::Collapsed
    $c.img.Opacity = 0.55
  }
  $tip = Get-CrewCellTip $m $active $nowEpoch
  $c.cell.ToolTip = $tip
  $c.img.ToolTip = $tip
  $c.dot.ToolTip = $tip
}
function Get-CrewCountTip {
  $t = 'Tripulación fija de 7 perfiles: Luffy, Zoro, Nami, Usopp, Franky, Chopper, Robin'
  $other = @($script:HermesOtherActive | Where-Object { $_ })
  if ($other.Count -gt 0) { $t += ' · además activos: ' + ($other -join ', ') }
  return $t
}

function Fmt-Duration([double]$sec) {
  # < 60 s -> "45s" · < 60 min -> "1m 13s" (segundos con 2 dígitos) · >= 60 min -> "1h 04m"
  if ($sec -lt 0) { $sec = 0 }
  $s = [int][Math]::Floor($sec)
  if ($s -lt 60) { return "${s}s" }
  if ($s -lt 3600) {
    $m = [int][Math]::Floor($s / 60)
    $r = $s % 60
    return ('{0}m {1:00}s' -f $m, $r)
  }
  $h = [int][Math]::Floor($s / 3600)
  $mm = [int][Math]::Floor(($s % 3600) / 60)
  return ('{0}h {1:00}m' -f $h, $mm)
}

function Get-CrewWorkSince([double]$nowEpoch, [string[]]$activeSlugs) {
  # min(acquired_at) de los leases de turno VIGENTES (expires_at > now) de los perfiles activos
  $min = $null
  foreach ($slug in @($activeSlugs)) {
    $l = $script:HermesCrewLease[[string]$slug]
    if ($null -eq $l) { continue }
    if ($nowEpoch -ge [double]$l.until) { continue }
    if ($null -eq $min -or [double]$l.since -lt [double]$min) { $min = [double]$l.since }
  }
  return $min
}

function Update-WorkLegend {
  # "Trabajó durante X" (spec v3 §7.3): solo con tripulantes activos y lease vigente;
  # si no hay dato se oculta (Collapsed) y no deja hueco (misma fila que PLAN GO)
  $nowEpoch = ([DateTimeOffset]::UtcNow).ToUnixTimeMilliseconds() / 1000.0
  $active = @($script:HermesActiveNames | Where-Object { $_ })
  $since = $null
  if ($active.Count -gt 0) { $since = Get-CrewWorkSince $nowEpoch $active }
  if ($null -eq $since -or [double]$since -gt $nowEpoch) {
    $script:HermesWorkLegendText = ''
    if ($WorkLegend.Visibility -ne [Windows.Visibility]::Collapsed) { $WorkLegend.Visibility = [Windows.Visibility]::Collapsed }
    Update-BarPlanTip
    return
  }
  $txt = 'Trabajó durante ' + (Fmt-Duration ($nowEpoch - [double]$since))
  if ($script:HermesWorkLegendText -ne $txt) {
    $script:HermesWorkLegendText = $txt
    $WorkLegend.Text = $txt
  }
  if ($WorkLegend.Visibility -ne [Windows.Visibility]::Visible) { $WorkLegend.Visibility = [Windows.Visibility]::Visible }
  Update-BarPlanTip
}

function Update-HermesText {
  # texto plano visible del bloque Hermes (va a overlay.state.json y "Copiar resumen")
  if ($script:HermesSpendOk) { return "Hermes hoy: $(Fmt-Tokens $script:HermesTodayTokens) tok" }
  return 'Hermes hoy: sin datos'
}

function Update-HermesUi {
  $hTip = Get-HermesTip
  $CrewStrip.ToolTip = $hTip
  $CrewCount.ToolTip = Get-CrewCountTip
  $StatusPill.ToolTip = $hTip
  $BarCrewRow.ToolTip = Get-CrewCountTip

  # badge "Hermes hoy: N tok" del panel SESIÓN | HOY (sin costo estimado de Hermes)
  if ($script:HermesSpendOk) {
    $HermesBadgeText.Text = "Hermes hoy: $(Fmt-Tokens $script:HermesTodayTokens) tok"
    $HermesBadgeText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xE8, 0xD2, 0xA2))
  } else {
    $HermesBadgeText.Text = 'Hermes hoy: sin datos'
    $HermesBadgeText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0x8B, 0x9B, 0xAC))
  }
  $HermesBadge.ToolTip = Get-HermesSpendTip

  $script:HermesText = Update-HermesText

  # tira fija de 7 columnas: activo = slug en hermesActiveNames (ventana 150 s); resto zZ Zzz
  $w = [int]$script:HermesActiveWindow
  if ($w -le 0) { $w = 150 }
  $script:HermesActiveWindow = $w
  $names = @($script:HermesActiveNames | Where-Object { $_ })
  $nowEpoch = ([DateTimeOffset]::UtcNow).ToUnixTimeMilliseconds() / 1000.0
  for ($i = 0; $i -lt $script:CrewCells.Count; $i++) {
    $slug = [string]$script:CrewCells[$i].meta.slug
    Set-CrewCell $i ($names -contains $slug) $nowEpoch
    Set-BarCrewCell $i ($names -contains $slug) $nowEpoch
  }
  Update-WorkLegend
  Update-RootTip
  Update-BarBrandTip
}

Initialize-CrewStrip
Initialize-BarCrewStrip

function Update-HermesActivity {
  $script:HermesLastPoll = Get-Date
  $o = Get-HermesHttpStatus
  if ($o) {
    $running = $true
    if ($o.PSObject.Properties.Name -contains 'gateway_running') { $running = [bool]$o.gateway_running }
    $busyFlag = $false
    if ($o.PSObject.Properties.Name -contains 'gateway_busy') { $busyFlag = [bool]$o.gateway_busy }
    $agents = 0; try { $agents = [int]$o.active_agents } catch { $agents = 0 }
    $sessions = 0; try { $sessions = [int]$o.active_sessions } catch { $sessions = 0 }
    if ($agents -lt 0) { $agents = 0 }
    if ($sessions -lt 0) { $sessions = 0 }
    $script:HermesOnline = $running
    $script:HermesAgents = $agents
    $script:HermesSessions = $sessions
    $script:HermesBusy = ($running -and ($busyFlag -or $agents -gt 0 -or $sessions -gt 0))
    $script:HermesSource = 'http'
    $script:HermesStateName = [string]$o.gateway_state
    $script:HermesUpdatedAt = [string]$o.gateway_updated_at
  } else {
    # fallback: gateway_state.json (solo si el PID del gateway sigue vivo)
    $st = Read-HermesGatewayState
    $gwPid = 0
    if ($st -and $null -ne $st.pid) { try { $gwPid = [int]$st.pid } catch { $gwPid = 0 } }
    $alive = $false
    if ($gwPid -gt 0) {
      try { $alive = ($null -ne (Get-Process -Id $gwPid -ErrorAction SilentlyContinue)) } catch { $alive = $false }
    }
    if ($st -and $alive -and [string]$st.gateway_state -eq 'running') {
      $agents = 0; try { $agents = [int]$st.active_agents } catch { $agents = 0 }
      if ($agents -lt 0) { $agents = 0 }
      $script:HermesOnline = $true
      $script:HermesAgents = $agents
      $script:HermesSessions = 0
      $script:HermesBusy = ($agents -gt 0)
      $script:HermesSource = 'state'
      $script:HermesStateName = [string]$st.gateway_state
      $script:HermesUpdatedAt = [string]$st.updated_at
    } else {
      $script:HermesOnline = $false
      $script:HermesAgents = 0
      $script:HermesSessions = 0
      $script:HermesBusy = $false
      $script:HermesSource = 'none'
      $script:HermesStateName = ''
      $script:HermesUpdatedAt = $null
    }
  }
  Update-HermesUi
  Set-Status
}

function Find-HermesPython {
  if ($script:HermesPythonChecked) { return $script:HermesPython }
  $script:HermesPythonChecked = $true
  try {
    $tools = Join-Path $script:HermesHome 'tools'
    if (Test-Path $tools) {
      $dirs = @(Get-ChildItem -Path $tools -Directory -Filter 'python-*' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
      foreach ($d in $dirs) {
        $exe = Join-Path $d.FullName 'python.exe'
        if (Test-Path $exe) { $script:HermesPython = $exe; break }
      }
    }
  } catch { }
  if (-not $script:HermesPython) {
    try {
      $cmd = Get-Command python.exe -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($cmd -and $cmd.Source -and $cmd.Source -notlike '*WindowsApps*') { $script:HermesPython = [string]$cmd.Source }
    } catch { }
  }
  return $script:HermesPython
}

function Start-HermesSpend {
  $script:HermesLastSpendTry = Get-Date
  if ($null -ne $script:HermesSpendProc) { return }
  if (-not (Test-Path $script:HermesSpendPath)) {
    $script:HermesSpendOk = $false
    $script:HermesSpendNote = 'falta hermes-spend.py'
    Update-HermesUi
    return
  }
  $py = Find-HermesPython
  if (-not $py) {
    $script:HermesSpendOk = $false
    $script:HermesSpendNote = 'sin python'
    Update-HermesUi
    return
  }
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $py
    $psi.Arguments = '"' + $script:HermesSpendPath + '"'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.WorkingDirectory = $PSScriptRoot
    $script:HermesSpendProc = [System.Diagnostics.Process]::Start($psi)
    $script:HermesSpendStarted = Get-Date
  } catch {
    $script:HermesSpendProc = $null
    $script:HermesSpendOk = $false
    $script:HermesSpendNote = 'no se pudo lanzar el helper'
    Update-HermesUi
  }
}

function Stop-HermesSpendProc([bool]$kill) {
  $p = $script:HermesSpendProc
  $script:HermesSpendProc = $null
  if ($null -eq $p) { return }
  if ($kill) { try { if (-not $p.HasExited) { $p.Kill() } } catch { } }
  try { $p.Dispose() } catch { }
}

function Update-HermesProfiles {
  # cache de perfiles de la tripulacion (profiles\<slug>\state.db); se relee cada ~60 s
  if (((Get-Date) - $script:HermesProfilesAt).TotalSeconds -lt $script:HermesProfilesReloadS) { return }
  $script:HermesProfilesAt = Get-Date
  $list = @()
  try {
    $pdir = Join-Path $script:HermesHome 'profiles'
    if (Test-Path -LiteralPath $pdir) {
      foreach ($d in @(Get-ChildItem -LiteralPath $pdir -Directory -ErrorAction SilentlyContinue)) {
        if ($script:CrewSlugs -notcontains [string]$d.Name) { continue }
        $db = Join-Path $d.FullName 'state.db'
        if (Test-Path -LiteralPath $db) {
          $list += [pscustomobject]@{ slug = [string]$d.Name; db = $db; wal = ($db + '-wal') }
        }
      }
    }
  } catch { }
  $script:HermesProfiles = $list
}

function Start-CrewValidation([string[]]$slugs) {
  # Consulta read-only a sessions SOLO para los candidatos cuyo mtime cambio (o sin validar).
  if ($null -ne $script:HermesCrewProc) { return $true }
  $py = Find-HermesPython
  if (-not $py -or -not (Test-Path -LiteralPath $script:HermesSpendPath)) { return $false }
  $only = (@($slugs) | ForEach-Object { [string]$_ }) -join ','
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $py
    $psi.Arguments = '"' + $script:HermesSpendPath + '" --crew-activity --only=' + $only
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.WorkingDirectory = $PSScriptRoot
    $script:HermesCrewProc = [System.Diagnostics.Process]::Start($psi)
    $script:HermesCrewStarted = Get-Date
    $map = @{}
    foreach ($s in @($slugs)) { $map[[string]$s] = [string]$script:HermesCrewSigs[[string]$s] }
    $script:HermesCrewProcTargets = $map
    return $true
  } catch {
    $script:HermesCrewProc = $null
    $script:HermesCrewProcTargets = @{}
    return $false
  }
}

function Set-CrewCheckFailed([string]$slug, [string]$sig) {
  $now = Get-Date
  $prev = $script:HermesCrewLast[$slug]
  $fails = 1
  if ($prev -and [string]$prev.sig -eq $sig) { $fails = [Math]::Min(2, [int]$prev.fails + 1) }
  $script:HermesCrewLast[$slug] = @{ sig = $sig; last = $null; ok = $false; fails = $fails; at = $now }
}

function Check-CrewValidation {
  # Recolecta el resultado de la consulta a sessions lanzada ante cambio de mtime.
  $p = $script:HermesCrewProc
  if ($null -eq $p) { return }
  $now = Get-Date
  if (-not $p.HasExited) {
    if (($now - $script:HermesCrewStarted).TotalSeconds -gt 6) {
      try { $p.Kill() } catch { }
      try { $p.Dispose() } catch { }
      $script:HermesCrewProc = $null
      foreach ($k in @($script:HermesCrewProcTargets.Keys)) { Set-CrewCheckFailed ([string]$k) ([string]$script:HermesCrewProcTargets[$k]) }
      $script:HermesCrewProcTargets = @{}
    }
    return
  }
  $txt = ''
  try { $txt = $p.StandardOutput.ReadToEnd() } catch { $txt = '' }
  try { [void]$p.StandardError.ReadToEnd() } catch { }
  try { $p.Dispose() } catch { }
  $script:HermesCrewProc = $null
  $obj = $null
  try { if ($txt) { $obj = ($txt.Trim() | ConvertFrom-Json) } } catch { $obj = $null }
  $targets = $script:HermesCrewProcTargets
  $script:HermesCrewProcTargets = @{}
  if (-not ($obj -and $obj.ok)) {
    foreach ($k in @($targets.Keys)) { Set-CrewCheckFailed ([string]$k) ([string]$targets[$k]) }
    return
  }
  $now = Get-Date
  $nowEpoch = ([DateTimeOffset]::UtcNow).ToUnixTimeMilliseconds() / 1000.0
  $win = [int]$script:HermesActiveWindow
  if ($win -le 0) { $win = 150 }
  $map = @{}
  if ($obj.PSObject.Properties.Name -contains 'lastActivity' -and $null -ne $obj.lastActivity) {
    foreach ($pr in $obj.lastActivity.PSObject.Properties) { $map[[string]$pr.Name] = $pr.Value }
  }
  # Datos para tooltips (§7.5) y leyenda "Trabajó durante X" (§7.3): descripción de la
  # última actividad y leases de turno vigentes (session_turn_leases) de cada perfil.
  $descMap = @{}
  if ($obj.PSObject.Properties.Name -contains 'lastDesc' -and $null -ne $obj.lastDesc) {
    foreach ($pr in $obj.lastDesc.PSObject.Properties) { $descMap[[string]$pr.Name] = [string]$pr.Value }
  }
  # modelo de la sesion mas reciente por perfil (models): alimenta "modelos activos" y el tooltip del avatar
  $modelMap = @{}
  if ($obj.PSObject.Properties.Name -contains 'models' -and $null -ne $obj.models) {
    foreach ($pr in $obj.models.PSObject.Properties) { $modelMap[[string]$pr.Name] = Get-ModelClean ([string]$pr.Value) }
  }
  $leaseMap = @{}
  if ($obj.PSObject.Properties.Name -contains 'leases' -and $null -ne $obj.leases) {
    foreach ($pr in $obj.leases.PSObject.Properties) {
      $v = $pr.Value
      if ($null -eq $v) { $leaseMap[[string]$pr.Name] = $null; continue }
      try { $leaseMap[[string]$pr.Name] = @{ since = [double]$v.since; until = [double]$v.until } } catch { $leaseMap[[string]$pr.Name] = $null }
    }
  }
  foreach ($k in @($targets.Keys)) {
    $slug = [string]$k
    $sig = [string]$targets[$k]
    $last = $null
    if ($map.ContainsKey($slug) -and $null -ne $map[$slug]) {
      try { $last = [double]$map[$slug] } catch { $last = $null }
    }
    if ($descMap.ContainsKey($slug)) { $script:HermesCrewDesc[$slug] = [string]$descMap[$slug] }
    if ($leaseMap.ContainsKey($slug)) { $script:HermesCrewLease[$slug] = $leaseMap[$slug] }
    if ($modelMap.ContainsKey($slug) -and $modelMap[$slug]) { $script:HermesCrewModel[$slug] = [string]$modelMap[$slug] }
    $ok = ($null -ne $last -and ($nowEpoch - $last) -le $win)
    if ($ok) {
      $script:HermesCrewLast[$slug] = @{ sig = $sig; last = $last; ok = $true; fails = 0; at = $now }
    } else {
      Set-CrewCheckFailed $slug $sig
    }
  }
}

function Update-HermesLiveNames {
  # Nombres de TRIPULACION casi en tiempo real (<=5 s): cada ~2 s se escanea SIN spawnear
  # el mtime de state.db-wal/state.db de los 7 perfiles de la tripulacion. El mtime solo
  # dispara la validacion: cuando cambia (o falta validar), se consulta read-only sessions
  # (MAX(coalesce(last_activity_at, started_at)) via hermes-spend.py --crew-activity, solo
  # para esos candidatos, con reintento acotado). Un perfil SOLO se publica si su
  # last_activity_at cae dentro de la ventana activa (150 s): las escrituras de
  # mantenimiento (housekeeping/checkpoints) tocan el archivo pero no last_activity_at.
  # Si no se puede leer ningun perfil, cae al 'active' del helper filtrado por tripulacion.
  # Devuelve $true si cambio la lista (para repintar los chips).
  $script:HermesLastLive = Get-Date
  $win = 150
  $names = @()
  try {
    Update-HermesProfiles
    $nowUtc = [DateTime]::UtcNow
    $nowEpoch = ([DateTimeOffset]::UtcNow).ToUnixTimeMilliseconds() / 1000.0
    $cands = @{}
    $readable = 0
    foreach ($p in @($script:HermesProfiles)) {
      try {
        $latest = [DateTime]::MinValue
        $wi = [System.IO.FileInfo]::new([string]$p.wal)
        if ($wi.Exists) { $latest = $wi.LastWriteTimeUtc }
        $di = [System.IO.FileInfo]::new([string]$p.db)
        if ($di.Exists -and $di.LastWriteTimeUtc -gt $latest) { $latest = $di.LastWriteTimeUtc }
        if ($latest -eq [DateTime]::MinValue) { continue }
        $readable++
        $age = ($nowUtc - $latest).TotalSeconds
        if ($age -lt 0) { $age = 0 }
        if ($age -le $win) { $cands[[string]$p.slug] = @{ sig = [string]$latest.Ticks; age = $age } }
      } catch { }
    }
    if ($readable -gt 0) {
      $script:HermesLiveOk = $true
      Check-CrewValidation
      # los perfiles que salieron de la ventana de mtime dejan de aportar nombres
      $stale = @()
      foreach ($k in @($script:HermesCrewLast.Keys)) {
        if (-not $cands.ContainsKey([string]$k)) { $stale += [string]$k }
      }
      foreach ($k in $stale) {
        $script:HermesCrewLast.Remove($k)
        if ($script:HermesCrewModel.ContainsKey([string]$k)) { $script:HermesCrewModel.Remove([string]$k) }
      }
      # candidatos que necesitan consulta: mtime nuevo sin validar, fallo con reintento
      # pendiente, o perfil activo cuya ultima actividad validada esta por expirar (~120 s).
      # La revalidacion por cercania de expiracion NO corre por tick: se hace como maximo
      # una vez cada 30 s (throttle con $e.at) y solo mientras el perfil siga dentro de la
      # ventana; si el mtime cambia (turno real), se valida de inmediato.
      $need = @()
      $nowDate = Get-Date
      foreach ($slug in @($cands.Keys)) {
        $c = $cands[$slug]
        $e = $script:HermesCrewLast[$slug]
        if ($null -eq $e) { $need += [string]$slug; continue }
        if (-not $e.ok) {
          if ([string]$e.sig -ne [string]$c.sig) { $need += [string]$slug }
          elseif ([int]$e.fails -lt 2 -and ((Get-Date) - $e.at).TotalSeconds -ge 3) { $need += [string]$slug }
          continue
        }
        if ([string]$e.sig -ne [string]$c.sig) { $need += [string]$slug; continue }
        $ageLast = $nowEpoch - [double]$e.last
        if ($ageLast -ge ($win - 30) -and $ageLast -le $win) {
          if (($nowDate - $e.at).TotalSeconds -ge 30) { $need += [string]$slug }
        }
      }
      if ($need.Count -gt 0 -and $null -eq $script:HermesCrewProc) {
        $script:HermesCrewSigs = @{}
        foreach ($s in $need) { $script:HermesCrewSigs[[string]$s] = [string]$cands[[string]$s].sig }
        if (-not (Start-CrewValidation $need)) {
          foreach ($s in $need) { Set-CrewCheckFailed ([string]$s) ([string]$cands[[string]$s].sig) }
        }
      }
      $act = @()
      foreach ($slug in @($script:CrewSlugs)) {
        $e = $script:HermesCrewLast[$slug]
        if ($null -eq $e -or -not $e.ok -or $null -eq $e.last) { continue }
        $age = $nowEpoch - [double]$e.last
        if ($age -le $win) { $act += [pscustomobject]@{ slug = [string]$slug; last = [double]$e.last } }
      }
      $names = @($act | Sort-Object last -Descending | ForEach-Object { $_.slug })
    } else {
      $script:HermesLiveOk = $false
      $names = @($script:HermesHelperActive | Where-Object { $script:CrewSlugs -contains [string]$_ })
    }
  } catch {
    $script:HermesLiveOk = $false
    $names = @($script:HermesHelperActive | Where-Object { $script:CrewSlugs -contains [string]$_ })
  }
  $oldKey = (@($script:HermesActiveNames) | Where-Object { $_ }) -join '|'
  $newKey = (@($names) | Where-Object { $_ }) -join '|'
  $script:HermesActiveNames = @($names)
  $script:HermesActiveWindow = $win
  return ($oldKey -ne $newKey)
}

function Check-HermesSpend {
  $p = $script:HermesSpendProc
  if ($null -eq $p) { return }
  if (-not $p.HasExited) {
    if (((Get-Date) - $script:HermesSpendStarted).TotalSeconds -gt 20) {
      Stop-HermesSpendProc $true
      $script:HermesSpendOk = $false
      $script:HermesSpendNote = 'helper demorado'
      Update-HermesUi
    }
    return
  }
  $txt = ''
  try { $txt = $p.StandardOutput.ReadToEnd() } catch { $txt = '' }
  try { [void]$p.StandardError.ReadToEnd() } catch { }
  Stop-HermesSpendProc $false
  $obj = $null
  try { if ($txt) { $obj = ($txt.Trim() | ConvertFrom-Json) } } catch { $obj = $null }
  if ($obj -and $obj.ok) {
    $script:HermesSpendOk = $true
    $script:HermesSpendNote = ''
    $script:HermesTodayTokens = [double]$obj.tokens
    $script:HermesTodayCostUsd = [double]$obj.costUsd
    $script:HermesTodayProfiles = [int]$obj.profiles
    $script:HermesTodaySessions = [int]$obj.sessions
    $script:HermesTodayCache = [double]$obj.cacheRead
    $names = @()
    $other = @()
    if ($obj.PSObject.Properties.Name -contains 'active') {
      foreach ($n in @($obj.active)) {
        if (-not $n) { continue }
        if ($script:CrewSlugs -contains [string]$n) { $names += [string]$n } else { $other += [string]$n }
      }
    }
    $script:HermesHelperActive = @($names)
    $script:HermesOtherActive = @($other)
    $win = 150
    if ($obj.PSObject.Properties.Name -contains 'activeWindowS') {
      try { $win = [int]$obj.activeWindowS } catch { $win = 150 }
    }
    if ($script:HermesLiveOk) {
      # los mtime del WAL son la fuente viva; el helper es solo cross-check / fallback
      [void](Update-HermesLiveNames)
    } else {
      $script:HermesActiveNames = @($names)
      $script:HermesActiveWindow = $win
    }
  } else {
    $script:HermesSpendOk = $false
    $script:HermesTodayTokens = 0.0
    $script:HermesTodayCostUsd = 0.0
    $script:HermesTodayProfiles = 0
    $script:HermesTodaySessions = 0
    $script:HermesTodayCache = 0.0
    $script:HermesHelperActive = @()
    $script:HermesOtherActive = @()
    if (-not $script:HermesLiveOk) { $script:HermesActiveNames = @() }
    $script:HermesSpendNote = 'helper sin datos'
  }
  Update-HermesUi
}

# ---------------------------------------------------------------- ui actions
function Show-Widget { Expand-Widget; $win.Show(); $win.Activate() | Out-Null }
function Expand-Widget {
  $Details.Visibility = [Windows.Visibility]::Visible
  $script:Settings.collapsed = $false
}
function Toggle-Collapse {
  if ($Details.Visibility -eq [Windows.Visibility]::Visible) {
    $Details.Visibility = [Windows.Visibility]::Collapsed
    $script:Settings.collapsed = $true
  } else {
    $Details.Visibility = [Windows.Visibility]::Visible
    $script:Settings.collapsed = $false
  }
  Save-Settings
}
function Hide-Widget {
  $win.Hide()
  if ($script:Tray -and -not $script:BalloonShown) {
    $script:BalloonShown = $true
    try {
      $script:Tray.ShowBalloonTip(5000, 'OpenCode Usage',
        'Widget oculto. Doble clic en este icono (o abrí start-overlay.vbs) para mostrarlo.',
        [Windows.Forms.ToolTipIcon]::Info)
    } catch { }
  }
}
$script:BalloonShown = $false

# drag + double click (colapsar): solo Tarjeta
$Root.Add_MouseLeftButtonDown({
  if ($_.ClickCount -eq 2) { Toggle-Collapse; return }
  if ($_.ButtonState -eq [Windows.Input.MouseButtonState]::Pressed) {
    try { $win.DragMove() } catch { }
    Save-Settings
  }
})
# Barra compacta (spec v4c): arrastre desde cualquier punto; doble clic no hace nada.
# Anclada: se recuerda sólo el horizontal (barLeft) y el vertical vuelve a la franja de la barra de tareas.
# Desanclada: posición libre clampeada al WorkArea (barLeft/barTop).
$BarRoot.Add_MouseLeftButtonDown({
  if ($_.ButtonState -eq [Windows.Input.MouseButtonState]::Pressed) {
    $script:BarDragging = $true
    try { $win.DragMove() } catch { }
    $script:BarDragging = $false
    if ($script:View -eq 'bar') {
      if ([bool]$script:Settings.barAnchor) {
        $l = [Math]::Round($win.Left, 0)
        $tb = Get-TaskbarGeom
        if ($tb.ok) {
          $minL = [Math]::Round([double]$tb.stageLeft, 0)
          $maxL = [Math]::Round([double]$tb.stageRight - [double]$win.ActualWidth, 0)
          if ($maxL -lt $minL) { $maxL = $minL }
          if ($l -lt $minL) { $l = $minL }
          if ($l -gt $maxL) { $l = $maxL }
        }
        $script:Settings.barLeft = $l
        $p = Get-AnchoredBarPos
        Set-WindowPos $p[0] $p[1]
      } else {
        $p = Get-ClampedPos $win.Left $win.Top ([double]$win.ActualWidth) ([double]$win.ActualHeight)
        $script:Settings.barLeft = $p[0]
        $script:Settings.barTop = $p[1]
        Set-WindowPos $p[0] $p[1]
      }
    }
    Save-Settings
  }
})

# Vistas: Tarjeta (460 x ~517, spec v3) | Barra compacta EN la barra de tareas (600 x ~44, spec v4c).
# La Barra se apoya sobre la franja de la barra de tareas (Topmost reafirmado con SetWindowPos), centrada
# verticalmente; por defecto en el hueco libre a la izquierda de la bandeja:
#   left = WorkArea.Right - ancho - margenBandeja (default 240 DIP) · top = borde superior de la barra de tareas
#   + (alto de la barra de tareas - alto de la Barra) / 2
# Si la barra de tareas está oculta, arriba o de costado -> fallback: flota 8 DIP arriba del WorkArea.
$script:ApplyingLayout = $false
$script:BarDragging = $false
$script:BarExStyleApplied = $false
# ancho de la Barra compacta: 600 DIP (máx. permitido) para el botón de plan al lado de ⇄ y la inicial del plan
$script:BarWidth = 600
function Get-WorkAreaDips { return [Windows.SystemParameters]::WorkArea }
function Get-TaskbarGeom {
  # Franja de la barra de tareas del monitor primario, en DIP (SystemParameters ya devuelve DIP).
  # Sólo se soporta la barra ABAJO; oculta (auto-ocultar), arriba o de costado -> ok=$false (fallback).
  $wa = Get-WorkAreaDips
  $g = @{
    ok = $false; tbTop = 0.0; tbH = 0.0
    stageLeft = [double]$wa.Left; stageRight = [double]$wa.Right
    stageTop = [double]$wa.Top; stageBottom = [double]$wa.Bottom
  }
  try {
    $sw = [double][Windows.SystemParameters]::PrimaryScreenWidth
    $sh = [double][Windows.SystemParameters]::PrimaryScreenHeight
    $dh = $sh - [double]$wa.Bottom
    if ([double]$wa.Top -le 1.5 -and [double]$wa.Left -le 1.5 -and [double]$wa.Right -ge ($sw - 1.5) -and $dh -ge 12 -and $dh -le 160) {
      $g.ok = $true
      $g.tbH = $dh
      $g.tbTop = [double]$wa.Bottom
      $g.stageLeft = 0.0
      $g.stageRight = $sw
      $g.stageTop = 0.0
      $g.stageBottom = $sh
    }
  } catch { }
  return $g
}
function Get-BarCompactMetrics {
  # Alto = alto real de la barra de tareas - 4 DIP (44 con una barra de 48), acotado a 40..60; ancho 600 (<= 600).
  # Sin barra inferior (oculta/arriba/de costado) -> 42 DIP flotando arriba del WorkArea.
  $tb = Get-TaskbarGeom
  $h = 42.0
  if ($tb.ok) {
    $h = [double]$tb.tbH - 4.0
    if ($h -lt 40.0) { $h = 40.0 }
    if ($h -gt 60.0) { $h = 60.0 }
  }
  return @{ width = [double]$script:BarWidth; height = [Math]::Round($h); tb = $tb }
}
function Get-MargenBandeja {
  $m = Get-SettingNumber $script:Settings.margenBandeja
  if ($null -eq $m -or $m -lt 0 -or $m -gt 1200) { $m = 240.0 }
  return [double]$m
}
function Get-AnchoredBarPos {
  # barAnchor=true: dentro de la franja de la barra de tareas, centrada verticalmente.
  # Horizontal: barLeft si se arrastró (recordado); si no, WorkArea.Right - ancho - margenBandeja.
  # Fallback (barra oculta/arriba/de costado): flota 8 DIP arriba del WorkArea, misma horizontal.
  $wa = Get-WorkAreaDips
  $m = Get-BarCompactMetrics
  $w = [double]$m.width; $h = [double]$m.height; $tb = $m.tb
  $bl = Get-SettingNumber $script:Settings.barLeft
  if ($null -ne $bl) { $left = [double]$bl } else { $left = [double]$wa.Right - $w - (Get-MargenBandeja) }
  if ($tb.ok) {
    $minL = [double]$tb.stageLeft
    $maxL = [double]$tb.stageRight - $w
    if ($maxL -lt $minL) { $maxL = $minL }
    if ($left -lt $minL) { $left = $minL }
    if ($left -gt $maxL) { $left = $maxL }
    $top = [double]$tb.tbTop + ([double]$tb.tbH - $h) / 2.0
  } else {
    $minL = [double]$wa.Left
    $maxL = [double]$wa.Right - $w
    if ($maxL -lt $minL) { $maxL = $minL }
    if ($left -lt $minL) { $left = $minL }
    if ($left -gt $maxL) { $left = $maxL }
    $top = [double]$wa.Bottom - $h - 8.0
  }
  return @([Math]::Round($left), [Math]::Round($top))
}
function Get-ClampedPos([double]$left, [double]$top, [double]$w, [double]$h) {
  $wa = Get-WorkAreaDips
  if ($wa.Width -lt $w) { $left = $wa.Left }
  else {
    if ($left -gt ($wa.Right - $w)) { $left = $wa.Right - $w }
    if ($left -lt $wa.Left) { $left = $wa.Left }
  }
  if ($top -gt ($wa.Bottom - $h)) { $top = $wa.Bottom - $h }
  if ($top -lt $wa.Top) { $top = $wa.Top }
  return @([Math]::Round($left), [Math]::Round($top))
}
function Clear-ApplyingLayoutSoon {
  try {
    $win.Dispatcher.BeginInvoke([Action]{ $script:ApplyingLayout = $false }, [Windows.Threading.DispatcherPriority]::Background) | Out-Null
  } catch { $script:ApplyingLayout = $false }
}
function Set-WindowPos([double]$left, [double]$top) {
  $script:ApplyingLayout = $true
  try { $win.Left = $left; $win.Top = $top } catch { }
  Clear-ApplyingLayoutSoon
}
function Set-BarTopmost {
  # Reafirma Topmost con SetWindowPos(HWND_TOPMOST, SWP_NOACTIVATE) para que la barra de tareas no tape la Barra
  # (se llama cada 2 s desde el timer y al crear el HWND; no roba foco).
  if (-not $script:HasNative) { return }
  if (-not [bool]$script:Settings.topmost) { return }
  try {
    $hwnd = ([Windows.Interop.WindowInteropHelper]::new($win)).Handle
    if ($hwnd -eq [IntPtr]::Zero) { return }
    [void][OcNative]::SetWindowPos($hwnd, [IntPtr](-1), 0, 0, 0, 0, 0x0013)
  } catch { }
}
function Set-BarWindowStyles([bool]$on) {
  # WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW sólo en vista Barra (no roba foco ni aparece en Alt+Tab);
  # al volver a la Tarjeta se restauran los estilos originales (la Tarjeta queda igual).
  if (-not $script:HasNative) { return }
  try {
    $hwnd = ([Windows.Interop.WindowInteropHelper]::new($win)).Handle
    if ($hwnd -eq [IntPtr]::Zero) { return }
    $GWL_EXSTYLE = -20
    $mask = (0x08000000 -bor 0x00000080)
    $cur = [OcNative]::GetWindowLong($hwnd, $GWL_EXSTYLE)
    if ($on) {
      $new = [int]($cur -bor $mask)
      $script:BarExStyleApplied = $true
    } else {
      if (-not $script:BarExStyleApplied) { return }
      $new = [int]($cur -band (-bnot $mask))
      $script:BarExStyleApplied = $false
    }
    if ($new -ne $cur) { [void][OcNative]::SetWindowLong($hwnd, $GWL_EXSTYLE, $new) }
  } catch { }
}
function Set-ViewSize([string]$view) {
  $script:ApplyingLayout = $true
  try {
    if ($view -eq 'bar') {
      $m = Get-BarCompactMetrics
      $Root.Visibility = [Windows.Visibility]::Collapsed
      $BarRoot.Visibility = [Windows.Visibility]::Visible
      $BarRoot.Width = $m.width
      $BarRoot.Height = $m.height
      $win.SizeToContent = [Windows.SizeToContent]::Manual
      $win.Width = $m.width
      $win.Height = $m.height
    } else {
      $BarRoot.Visibility = [Windows.Visibility]::Collapsed
      $Root.Visibility = [Windows.Visibility]::Visible
      $win.SizeToContent = [Windows.SizeToContent]::Height
      $win.Width = 460
      if ([bool]$script:Settings.collapsed) { $Details.Visibility = [Windows.Visibility]::Collapsed }
      else { $Details.Visibility = [Windows.Visibility]::Visible }
    }
    try { $win.UpdateLayout() } catch { }
    if ($view -eq 'bar') { Set-BarToolTipPlacement }
    Set-BarWindowStyles ($view -eq 'bar')
    if ($view -eq 'bar') { Set-BarTopmost }
  } catch { }
  Clear-ApplyingLayoutSoon
}
function Set-PositionForView([string]$view) {
  $wa = Get-WorkAreaDips
  if ($view -eq 'bar') {
    $m = Get-BarCompactMetrics
    $bl = Get-SettingNumber $script:Settings.barLeft
    $bt = Get-SettingNumber $script:Settings.barTop
    if ([bool]$script:Settings.barAnchor -or $null -eq $bl -or $null -eq $bt) {
      $p = Get-AnchoredBarPos
      Set-WindowPos $p[0] $p[1]
    } else {
      $p = Get-ClampedPos $bl $bt $m.width $m.height
      Set-WindowPos $p[0] $p[1]
    }
  } else {
    $h = 519.0
    try { if ($win.ActualHeight -gt 100) { $h = [double]$win.ActualHeight } } catch { }
    $cl = Get-SettingNumber $script:Settings.cardLeft
    $ct = Get-SettingNumber $script:Settings.cardTop
    if ($null -ne $cl -and $null -ne $ct) {
      $p = Get-ClampedPos $cl $ct 460 $h
      Set-WindowPos $p[0] $p[1]
    } else {
      $p = Get-ClampedPos ($wa.Right - 460 - 24) ($wa.Bottom - $h - 16) 460 $h
      Set-WindowPos $p[0] $p[1]
    }
  }
}
function Sync-PositionToActual {
  # reacomoda con el tamaño real (SizeToContent de la Tarjeta) dentro del área de trabajo
  try {
    $w = $win.ActualWidth; $h = $win.ActualHeight
    if ($w -le 0 -or $h -le 0) { return }
    $wa = Get-WorkAreaDips
    if ($script:View -eq 'bar') {
      if ([bool]$script:Settings.barAnchor) { $p = Get-AnchoredBarPos; Set-WindowPos $p[0] $p[1]; return }
      $p = Get-ClampedPos $win.Left $win.Top $w $h
      if ([Math]::Round($p[0]) -ne [Math]::Round($win.Left) -or [Math]::Round($p[1]) -ne [Math]::Round($win.Top)) { Set-WindowPos $p[0] $p[1] }
      return
    }
    if ($null -eq $script:Settings.cardLeft -or $null -eq $script:Settings.cardTop) {
      Set-WindowPos ([Math]::Round($wa.Right - $w - 24)) ([Math]::Round($wa.Bottom - $h - 16))
      return
    }
    $p = Get-ClampedPos $win.Left $win.Top $w $h
    if ([Math]::Round($p[0]) -ne [Math]::Round($win.Left) -or [Math]::Round($p[1]) -ne [Math]::Round($win.Top)) { Set-WindowPos $p[0] $p[1] }
  } catch { }
}
function Update-ViewChrome {
  # menú (tildes/habilitados) y tooltips del botón ⇄ según la vista activa (v3h §10.2)
  if ($script:MiViewCard) { $script:MiViewCard.IsChecked = ($script:View -eq 'card') }
  if ($script:MiViewBar) { $script:MiViewBar.IsChecked = ($script:View -eq 'bar') }
  if ($script:MiAnchor) {
    $script:MiAnchor.IsChecked = [bool]$script:Settings.barAnchor
    $script:MiAnchor.IsEnabled = ($script:View -eq 'bar')
  }
  if ($script:MiCollapse) { $script:MiCollapse.IsEnabled = ($script:View -eq 'card') }
  $ViewSwitch.ToolTip = if ($script:View -eq 'bar') { 'Cambiar a vista tarjeta' } else { 'Cambiar a vista barra' }
  $BarViewSwitch.ToolTip = 'Cambiar a vista tarjeta'
}
# Única rutina de cambio de vista (botón ⇄ de ambas vistas y menú "Vista ▸ Tarjeta | Barra")
function Set-View([string]$view) {
  if ($view -ne 'card' -and $view -ne 'bar') { return }
  if ($view -eq $script:View) { return }
  $prev = $script:View
  # 2. guardar posición de la vista que se deja (si la Barra está anclada no se sobreescribe la manual)
  if ($prev -eq 'card') {
    $script:Settings.cardLeft = [Math]::Round($win.Left, 0)
    $script:Settings.cardTop  = [Math]::Round($win.Top, 0)
    $script:Settings.left = $script:Settings.cardLeft
    $script:Settings.top  = $script:Settings.cardTop
  } elseif (-not [bool]$script:Settings.barAnchor) {
    $script:Settings.barLeft = [Math]::Round($win.Left, 0)
    $script:Settings.barTop  = [Math]::Round($win.Top, 0)
  }
  $script:View = $view
  $script:Settings.view = $view
  # 3. contenido + modo de tamaño al instante (sin recargar timer ni suscripción; -Demo sigue)
  Set-ViewSize $view
  # 4. posición de la vista destino
  Set-PositionForView $view
  Update-ViewChrome
  Save-Settings
  # refrescar medidas dependientes del layout de la vista nueva
  Apply-Go
  try {
    $win.Dispatcher.BeginInvoke([Action]{
      try { Sync-PositionToActual } catch { }
      try { Apply-Go } catch { }
    }, [Windows.Threading.DispatcherPriority]::Loaded) | Out-Null
  } catch { }
}
function Set-BarAnchor([bool]$on) {
  $script:Settings.barAnchor = $on
  if ($script:View -eq 'bar') {
    if ($on) {
      $p = Get-AnchoredBarPos
      Set-WindowPos $p[0] $p[1]
    } else {
      # destildar: congela la posición actual como manual
      $script:Settings.barLeft = [Math]::Round($win.Left, 0)
      $script:Settings.barTop  = [Math]::Round($win.Top, 0)
    }
  }
  Update-ViewChrome
  Save-Settings
}
function Apply-InitialView {
  try {
    # ShowActivated=false en la Barra (no roba foco al mostrarse); la Tarjeta conserva el arranque de siempre
    $win.ShowActivated = ($script:View -ne 'bar')
    Set-ViewSize $script:View
    Set-PositionForView $script:View
    Update-ViewChrome
  } catch {
    # D-1: un layout inesperado no debe abortar el arranque; caer a Tarjeta
    try { $script:View = 'card'; $win.ShowActivated = $true; Set-ViewSize 'card'; Set-PositionForView 'card'; Update-ViewChrome } catch { }
  }
}

# botón ⇄: 24x24 en la Tarjeta (v3) y 22x22 en la Barra compacta (v4c); no inicia DragMove (Handled en MouseLeftButtonDown).
# Hover Tarjeta: fondo #3B4B5B + icono #EBD5A4 (v3 §9). Hover Barra: fondo #5E7690 + icono #F2E0B6 (v4h §4.5).
# Reposo: transparente + icono #E3BC6B en ambas. Foco visible en la Barra: borde #EBD5A4 2 DIP radio 8.
function Set-ViewSwitchVisualTo($switch, $canvas, [bool]$hover, [bool]$isBar = $false) {
  $col = if ($hover) {
    if ($isBar) { [Windows.Media.Color]::FromRgb(0xF2, 0xE0, 0xB6) } else { [Windows.Media.Color]::FromRgb(0xEB, 0xD5, 0xA4) }
  } else { [Windows.Media.Color]::FromRgb(0xE3, 0xBC, 0x6B) }
  $b = Brush $col
  foreach ($ch in $canvas.Children) {
    if ($ch -is [System.Windows.Shapes.Path]) { $ch.Stroke = $b }
  }
  if ($hover) {
    if ($isBar) { $switch.Background = Brush ([Windows.Media.Color]::FromRgb(0x5E, 0x76, 0x90)) }
    else        { $switch.Background = Brush ([Windows.Media.Color]::FromRgb(0x3B, 0x4B, 0x5B)) }
  } else { $switch.Background = [Windows.Media.Brushes]::Transparent }
}
function Toggle-View { if ($script:View -eq 'card') { Set-View 'bar' } else { Set-View 'card' } }
$ViewSwitch.Add_MouseLeftButtonDown({ $_.Handled = $true })
$ViewSwitch.Add_MouseLeftButtonUp({
  $_.Handled = $true
  Toggle-View
})
$ViewSwitch.Add_MouseEnter({ Set-ViewSwitchVisualTo $ViewSwitch $ViewIconCanvas $true $false })
$ViewSwitch.Add_MouseLeave({ Set-ViewSwitchVisualTo $ViewSwitch $ViewIconCanvas $false $false })
$BarViewSwitch.Add_MouseLeftButtonDown({ $_.Handled = $true })
$BarViewSwitch.Add_MouseLeftButtonUp({
  $_.Handled = $true
  Toggle-View
})
$BarViewSwitch.Add_MouseEnter({ Set-ViewSwitchVisualTo $BarViewSwitch $BarViewIconCanvas $true $true })
$BarViewSwitch.Add_MouseLeave({ Set-ViewSwitchVisualTo $BarViewSwitch $BarViewIconCanvas $false $true })
# botón de PLAN (Tarjeta: arriba de ⇄; Barra: al lado de ⇄): mismo estilo/tamaño, rota Go → Claude → ChatGPT
$PlanSwitch.Add_MouseLeftButtonDown({ $_.Handled = $true })
$PlanSwitch.Add_MouseLeftButtonUp({
  $_.Handled = $true
  Toggle-Plan
})
$PlanSwitch.Add_MouseEnter({ Set-ViewSwitchVisualTo $PlanSwitch $PlanIconCanvas $true $false })
$PlanSwitch.Add_MouseLeave({ Set-ViewSwitchVisualTo $PlanSwitch $PlanIconCanvas $false $false })
$BarPlanSwitch.Add_MouseLeftButtonDown({ $_.Handled = $true })
$BarPlanSwitch.Add_MouseLeftButtonUp({
  $_.Handled = $true
  Toggle-Plan
})
$BarPlanSwitch.Add_MouseEnter({ Set-ViewSwitchVisualTo $BarPlanSwitch $BarPlanIconCanvas $true $true })
$BarPlanSwitch.Add_MouseLeave({ Set-ViewSwitchVisualTo $BarPlanSwitch $BarPlanIconCanvas $false $true })
# foco visible del botón ⇄ de la Barra (v4h §4.5): borde #EBD5A4 de 2 DIP, radio 8
$BarViewSwitch.Focusable = $true
$BarViewSwitch.Add_GotKeyboardFocus({
  $BarViewSwitch.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0xEB, 0xD5, 0xA4))
  $BarViewSwitch.BorderThickness = New-Object Windows.Thickness(2)
})
$BarViewSwitch.Add_LostKeyboardFocus({
  $BarViewSwitch.BorderBrush = $null
  $BarViewSwitch.BorderThickness = New-Object Windows.Thickness(0)
})

# context menu (orden final spec v3h §10.2)
$ctx = [Windows.Controls.ContextMenu]::new()
$miTop  = [Windows.Controls.MenuItem]::new(); $miTop.Header = 'Siempre visible'; $miTop.IsCheckable = $true; $miTop.IsChecked = [bool]$script:Settings.topmost
$miTop.Add_Click({ $win.Topmost = $miTop.IsChecked; $script:Settings.topmost = $miTop.IsChecked; Save-Settings })
$miView = [Windows.Controls.MenuItem]::new(); $miView.Header = 'Vista'
$script:MiViewCard = [Windows.Controls.MenuItem]::new(); $script:MiViewCard.Header = 'Tarjeta'; $script:MiViewCard.IsCheckable = $true; $script:MiViewCard.IsChecked = ($script:View -eq 'card')
$script:MiViewCard.Add_Click({ Set-View 'card' })
$script:MiViewBar = [Windows.Controls.MenuItem]::new(); $script:MiViewBar.Header = 'Barra'; $script:MiViewBar.IsCheckable = $true; $script:MiViewBar.IsChecked = ($script:View -eq 'bar')
$script:MiViewBar.Add_Click({ Set-View 'bar' })
[void]$miView.Items.Add($script:MiViewCard)
[void]$miView.Items.Add($script:MiViewBar)
$miPlan = [Windows.Controls.MenuItem]::new(); $miPlan.Header = 'Plan'
$script:MiPlanGo = [Windows.Controls.MenuItem]::new(); $script:MiPlanGo.Header = 'OpenCode Go'; $script:MiPlanGo.IsCheckable = $true; $script:MiPlanGo.IsChecked = ($script:Plan -eq 'go')
$script:MiPlanGo.Add_Click({ Set-Plan 'go' })
$script:MiPlanClaude = [Windows.Controls.MenuItem]::new(); $script:MiPlanClaude.Header = 'Claude'; $script:MiPlanClaude.IsCheckable = $true; $script:MiPlanClaude.IsChecked = ($script:Plan -eq 'claude')
$script:MiPlanClaude.Add_Click({ Set-Plan 'claude' })
$script:MiPlanGpt = [Windows.Controls.MenuItem]::new(); $script:MiPlanGpt.Header = 'ChatGPT'; $script:MiPlanGpt.IsCheckable = $true; $script:MiPlanGpt.IsChecked = ($script:Plan -eq 'chatgpt')
$script:MiPlanGpt.Add_Click({ Set-Plan 'chatgpt' })
[void]$miPlan.Items.Add($script:MiPlanGo)
[void]$miPlan.Items.Add($script:MiPlanClaude)
[void]$miPlan.Items.Add($script:MiPlanGpt)
$script:MiAnchor = [Windows.Controls.MenuItem]::new(); $script:MiAnchor.Header = 'Anclar sobre la barra de tareas'; $script:MiAnchor.IsCheckable = $true; $script:MiAnchor.IsChecked = [bool]$script:Settings.barAnchor
$script:MiAnchor.Add_Click({ Set-BarAnchor ([bool]$script:MiAnchor.IsChecked) })
$miCollapse = [Windows.Controls.MenuItem]::new(); $miCollapse.Header = 'Colapsar / expandir (doble clic)'
$script:MiCollapse = $miCollapse
$miCollapse.Add_Click({ Toggle-Collapse })
$miHide = [Windows.Controls.MenuItem]::new(); $miHide.Header = 'Ocultar a la bandeja'
$miHide.Add_Click({ Hide-Widget })
$miCopy = [Windows.Controls.MenuItem]::new(); $miCopy.Header = 'Copiar resumen'
$miCopy.Add_Click({
  $crewTxt = 'sin actividad'
  if ($script:HermesSource -eq 'none') {
    $crewTxt = 'Hermes sin gateway'
  } elseif (@($script:HermesActiveNames).Count -ge 1) {
    $al = @()
    foreach ($n in @($script:HermesActiveNames)) {
      $a = Get-HermesShortName ([string]$n)
      if ($a) { $al += $a }
    }
    if ($al.Count -ge 1) { $crewTxt = $al -join ', ' }
  }
  $hermesLine = 'Hermes hoy: sin datos'
  if ($script:HermesSpendOk) { $hermesLine = "Hermes hoy: $(Fmt-Tokens $script:HermesTodayTokens) tok" }
  $planRowsTxt = @()
  $prs = @($script:PlanRows)
  for ($i = 0; $i -lt $prs.Count; $i++) {
    $k = [string]$prs[$i].kind
    if ($script:Pcts[$k]) { $planRowsTxt += ("$([string]$prs[$i].labelLong): $($script:Pcts[$k].Text)") }
  }
  if ($planRowsTxt.Count -eq 0) { $planRowsTxt = @('sin datos') }
  $planLine = "$([string]$script:PlanTitles[$script:Plan]): $($planRowsTxt -join '  ')"
  $modelsTxt = Get-ActiveModelsTipText
  $txt = @(
    "Sesión: $($SessionTokens.Text) ($($SessionCost.Text))",
    "Hoy: $($TodayTokens.Text) ($($TodayCost.Text))",
    $planLine,
    $(if ($modelsTxt) { "Modelos activos: $modelsTxt" } else { $null }),
    "Tripulación: $crewTxt",
    $hermesLine
  ) | Where-Object { $_ } | ForEach-Object { $_ }
  $txt = (@($txt)) -join [Environment]::NewLine
  try { [Windows.Clipboard]::SetText($txt) } catch { }
})
$miQuit = [Windows.Controls.MenuItem]::new(); $miQuit.Header = 'Salir'
$miQuit.Add_Click({ $win.Close() })
[void]$ctx.Items.Add($miTop)
[void]$ctx.Items.Add($miView)
[void]$ctx.Items.Add($miPlan)
[void]$ctx.Items.Add($script:MiAnchor)
[void]$ctx.Items.Add([Windows.Controls.Separator]::new())
[void]$ctx.Items.Add($miCollapse)
[void]$ctx.Items.Add($miHide)
[void]$ctx.Items.Add($miCopy)
[void]$ctx.Items.Add([Windows.Controls.Separator]::new())
[void]$ctx.Items.Add($miQuit)
$Root.ContextMenu = $ctx
$BarRoot.ContextMenu = $ctx

# tray
$script:Tray = $null
if (-not $NoTray) {
  $script:Tray = [Windows.Forms.NotifyIcon]::new()
  $script:Tray.Icon = [Drawing.SystemIcons]::Application
  $script:Tray.Text = 'OpenCode Usage'
  $script:Tray.Visible = $true
  $script:Tray.Add_DoubleClick({ Show-Widget })
  $trayMenu = [Windows.Forms.ContextMenuStrip]::new()
  $tShow = $trayMenu.Items.Add('Mostrar / ocultar')
  $tShow.Add_Click({ if ($win.IsVisible) { Hide-Widget } else { Show-Widget } })
  $tCopy = $trayMenu.Items.Add('Copiar resumen')
  $tCopy.Add_Click({ $miCopy.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.MenuItem]::ClickEvent)) })
  [void]$trayMenu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
  $tQuit = $trayMenu.Items.Add('Salir')
  $tQuit.Add_Click({ $win.Close() })
  $script:Tray.ContextMenuStrip = $trayMenu
}

# estilos de la Barra compacta al crearse el HWND (WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW + Topmost nativo)
$win.Add_SourceInitialized({
  try {
    if ($script:View -eq 'bar') {
      Set-BarWindowStyles $true
      Set-BarTopmost
    }
  } catch { }
})
# fix D-1: con la ventana ya cargada/medida, recalcular el offset de los ToolTips de la Barra
# (arriba del borde superior); en Set-ViewSize todavía no hay layout al arrancar oculto.
$win.Add_Loaded({
  try {
    if ($script:View -eq 'bar') {
      $win.Dispatcher.BeginInvoke([Action]{ try { Set-BarToolTipPlacement } catch { } }, [Windows.Threading.DispatcherPriority]::Loaded) | Out-Null
    }
  } catch { }
})
# persist position por vista (cardLeft/cardTop | barLeft/barTop). Barra anclada: sólo el horizontal se
# recuerda (el vertical lo fija la franja de la barra de tareas); arrastrar ya no desancla.
$win.Add_LocationChanged({
  if ($script:ApplyingLayout -or $script:BarDragging) { return }
  $l = [Math]::Round($win.Left, 0)
  $t = [Math]::Round($win.Top, 0)
  if ($script:View -eq 'bar') {
    $script:Settings.barLeft = $l
    if (-not [bool]$script:Settings.barAnchor) { $script:Settings.barTop = $t }
  } else {
    $script:Settings.cardLeft = $l
    $script:Settings.cardTop  = $t
    $script:Settings.left = $l
    $script:Settings.top  = $t
  }
})
$win.Add_Closed({
  try {
    foreach ($pp in @('claude', 'chatgpt')) {
      $u = $script:HermesUsage[$pp]
      if ($null -ne $u -and $null -ne $u.proc) { Stop-PlanProc $u $true }
    }
  } catch { }
  try {
    $mp = $script:HermesModelsProc
    $script:HermesModelsProc = $null
    if ($null -ne $mp) { if (-not $mp.HasExited) { $mp.Kill() }; $mp.Dispose() }
  } catch { }
  Save-Settings
  if ($script:Tray) { $script:Tray.Visible = $false; $script:Tray.Dispose() }
  if ($script:App) { $script:App.Shutdown() }
})

Apply-InitialView

# ---------------------------------------------------------------- timer
$timer = [Windows.Threading.DispatcherTimer]::new()
$timer.Interval = [TimeSpan]::FromMilliseconds(1000)
$timer.Add_Tick({
  $script:Tick++
  try {
    # un segundo lanzamiento (start-overlay.vbs) pide mostrarse
    if ($script:ShowEvent -and $script:ShowEvent.WaitOne(0)) {
      [void]$script:ShowEvent.Reset()
      Show-Widget
    }

    if (-not $script:Auth -and ((Get-Date) - $script:LastServiceRead).TotalSeconds -ge 15) { Read-ServiceAuth }

    if ($Watch -and ($script:Tick % 2) -eq 0) {
      $open = Test-OpenCodeOpen
      if ($open -ne $script:OpenCodeWasOpen) {
        $script:OpenCodeWasOpen = $open
        if ($open) { Show-Widget }
        elseif ($win.IsVisible) { $win.Hide() }
      }
    }

    if (-not $Demo) {
      if (($script:Tick % 2) -eq 0 -or ((Get-Date) - $script:LastLocal).TotalSeconds -ge 5) { Update-Local }
      if (($script:Tick % 15) -eq 0 -or ((Get-Date) - $script:LastToday).TotalSeconds -ge 15) { Update-Today }
      if ($null -eq $script:GoTask -and ((Get-Date) - $script:LastGo).TotalSeconds -ge 60) { Start-GoFetch }
      Check-GoTask
      Check-PlanUsage
      foreach ($pp in @('claude', 'chatgpt')) {
        $u = $script:HermesUsage[$pp]
        if ($null -eq $u -or $null -ne $u.proc) { continue }
        $every = if ($script:Plan -eq $pp) { $script:PlanVisibleEveryS } else { $script:PlanHiddenEveryS }
        $due = ($u.lastTry -eq [DateTime]::MinValue) -or (((Get-Date) - $u.lastTry).TotalSeconds -ge $every)
        if ($due) { Start-PlanUsage $pp }
      }
      if (((Get-Date) - $script:HermesLastPoll).TotalSeconds -ge 5) { Update-HermesActivity }
      if (((Get-Date) - $script:HermesLastLive).TotalSeconds -ge $script:HermesLiveIntervalS) {
        if (Update-HermesLiveNames) { Update-HermesUi }
      }
      Check-HermesSpend
      if ($null -eq $script:HermesSpendProc -and ((Get-Date) - $script:HermesLastSpendTry).TotalSeconds -ge 60) { Start-HermesSpend }
      Check-CrewModelsProc
      if ($null -eq $script:HermesModelsProc -and ((Get-Date) - $script:HermesLastModelsTry).TotalSeconds -ge $script:HermesModelsEveryS) { Start-CrewModels }
    }
    # modelos activos: barato cada tick (sin spawn); solo repinta si cambió (modelos o activos)
    Update-ActiveModels

    # Barra compacta: reafirmar Topmost cada 2 s (que la barra de tareas no la tape) y reacomodar si
    # cambió el alto de la barra de tareas / la resolución (sin spawn ni animaciones)
    if ($script:View -eq 'bar' -and $win.IsVisible -and ($script:Tick % 2) -eq 0) {
      try {
        if ([bool]$script:Settings.topmost) { Set-BarTopmost }
        if ([bool]$script:Settings.barAnchor -and -not $script:BarDragging -and -not $script:ApplyingLayout) {
          $m = Get-BarCompactMetrics
          if ([Math]::Abs([double]$win.ActualWidth - [double]$m.width) -gt 0.5 -or [Math]::Abs([double]$win.ActualHeight - [double]$m.height) -gt 0.5) { Set-ViewSize 'bar' }
          $p = Get-AnchoredBarPos
          if ([Math]::Abs([double]$win.Left - [double]$p[0]) -gt 1.0 -or [Math]::Abs([double]$win.Top - [double]$p[1]) -gt 1.0) { Set-WindowPos $p[0] $p[1] }
        }
      } catch { }
    }

    # leyenda "Trabajó durante X": avanza por segundo mientras haya un lease vigente
    Update-WorkLegend

    # re-apply bar widths once layout exists
    if ($script:Tick -le 3) { Apply-Go }

    # state file (debug / screenshots)
    if (($script:Tick % 5) -eq 0) {
    try {
      $p = $win.PointToScreen([Windows.Point]::new(0, 0))
      $nowEpoch = ([DateTimeOffset]::UtcNow).ToUnixTimeMilliseconds() / 1000.0
      $activeNow = @($script:HermesActiveNames | Where-Object { $_ })
      $ws = $null
      if ($activeNow.Count -gt 0) { $ws = Get-CrewWorkSince $nowEpoch $activeNow }
      $pw = @()
      foreach ($r in @($script:PlanRows)) {
        $pv = $null
        if ($null -ne $r.meter) { try { $pv = [Math]::Round([double]$r.meter.percent, 1) } catch { $pv = $null } }
        $pw += [ordered]@{ label = [string]$r.labelLong; percent = $pv }
      }
      $amNames = @()
      foreach ($m in @($script:ActiveModels)) { $amNames += [string]$m.short }
      [ordered]@{
        left = [Math]::Round($p.X); top = [Math]::Round($p.Y)
        width = [Math]::Round($win.ActualWidth); height = [Math]::Round($win.ActualHeight)
        visible = $win.IsVisible; online = $script:Online; busy = $script:Busy
        view = $script:View
        plan = $script:Plan
        planWindows = @($pw)
        activeModels = @($amNames)
        goSource = $script:GoSource; goState = $script:GoState
        sesId = $script:CurSessionId; sesTok = [Math]::Round($script:CurSessionTokens)
        baseId = $script:TodayBaseId; baseTok = [Math]::Round($script:TodayBaseSessionTokens)
        todayBase = [Math]::Round($script:TodayBaseTokens)
        hermesOnline = $script:HermesOnline; hermesBusy = $script:HermesBusy
        hermesAgents = [int]$script:HermesAgents; hermesSessions = [int]$script:HermesSessions
        hermesSource = $script:HermesSource
        hermesTodayTokens = [Math]::Round($script:HermesTodayTokens)
        hermesTodayCostUsd = [Math]::Round([double]$script:HermesTodayCostUsd, 6)
        hermesTodayProfiles = [int]$script:HermesTodayProfiles
        hermesTodaySessions = [int]$script:HermesTodaySessions
        hermesActiveNames = @($script:HermesActiveNames)
        hermesActiveWindow = [int]$script:HermesActiveWindow
        hermesText = $script:HermesText
        workLegend = $script:HermesWorkLegendText
        workSince = if ($null -ne $ws) { [Math]::Round([double]$ws, 0) } else { $null }
      } | ConvertTo-Json -Compress -Depth 4 | Set-Content $script:StatePath -Encoding UTF8
    } catch { }
    }
  } catch {
    if ($Debug) { Write-Host $_ }
  }
})

# ---------------------------------------------------------------- run
if ($Demo) {
  $now = Get-Date
  $nowEpoch = ([DateTimeOffset]::UtcNow).ToUnixTimeMilliseconds() / 1000.0
  $script:Go = @{
    rolling = @{ percent = 42; limited = $false; resetsAt = $now.AddHours(2).AddMinutes(53).ToString('o') }
    weekly  = @{ percent = 68; limited = $false; resetsAt = $now.AddDays(2).ToString('o') }
    monthly = @{ percent = 77; limited = $false; resetsAt = $now.AddDays(20).ToString('o') }
  }
  $script:GoSource = 'local'
  $script:GoState = 'ok'
  $script:Online = $true
  $ModelText.Text = 'opencode/deepseek-v4.1-flash-free'
  $script:ModelFull = 'opencode/deepseek-v4.1-flash-free'
  $SessionTokens.Text = Fmt-Tokens 1240000
  $SessionCost.Text = Fmt-Usd 0.42
  $TodayTokens.Text = Fmt-Tokens 8400000
  $TodayCost.Text = Fmt-Usd 1.87
  $script:CurSessionTokens = 1240000
  $script:CurSessionCost = 0.42
  $script:TodayBaseTokens = 8400000
  $script:TodayBaseCost = 1.87
  $script:TodayNote = '312 pasos hoy · caché 41.2 M'
  Update-Footnote
  $script:HermesOnline = $true
  $script:HermesBusy = $true
  $script:HermesAgents = 3
  $script:HermesSessions = 1
  $script:HermesSource = 'http'
  $script:HermesStateName = 'running'
  $script:HermesUpdatedAt = $now.ToUniversalTime().ToString('o')
  $script:HermesSpendOk = $true
  $script:HermesTodayTokens = 8033213
  $script:HermesTodayCostUsd = 0.0
  $script:HermesTodayProfiles = 6
  $script:HermesTodaySessions = 36
  $script:HermesTodayCache = 182368512
  $script:HermesActiveNames = @('luffy-orquestador', 'zoro-dev', 'robin-control')
  $script:HermesActiveWindow = 150
  $script:HermesCrewLease = @{
    'luffy-orquestador' = @{ since = $nowEpoch - 250; until = $nowEpoch + 6000 }
    'zoro-dev'          = @{ since = $nowEpoch - 130; until = $nowEpoch + 6000 }
    'robin-control'     = @{ since = $nowEpoch - 55;  until = $nowEpoch + 6000 }
  }
  $script:HermesCrewDesc = @{}
  # -Demo: datos falsos para los 3 planes y 2 modelos (Go ya cargado arriba)
  $script:HermesUsage['claude'].state = 'ok'
  $script:HermesUsage['claude'].windows = @(
    @{ labelLong = 'Sesión'; labelShort = 'Ses'; kind = 'rolling'; percent = 20.0; limited = $false; resetsAt = $now.AddHours(3).ToString('o') },
    @{ labelLong = 'Semana'; labelShort = 'Sem'; kind = 'weekly'; percent = 81.0; limited = $false; resetsAt = $now.AddDays(3).ToString('o') }
  )
  $script:HermesUsage['chatgpt'].state = 'ok'
  $script:HermesUsage['chatgpt'].planName = 'Free'
  $script:HermesUsage['chatgpt'].windows = @(
    @{ labelLong = 'Sesión'; labelShort = 'Ses'; kind = 'rolling'; percent = 100.0; limited = $true; resetsAt = $now.AddDays(8).ToString('o') }
  )
  $script:HermesCrewModel = @{
    'luffy-orquestador' = 'claude-opus-5-5[1m]'
    'zoro-dev'          = 'deepseek-v4.1-flash'
    'robin-control'     = 'deepseek-v4.1-flash'
  }
  $script:HermesModelMap = @{
    'luffy-orquestador' = @{ model = 'claude-opus-5-5[1m]'; last = $nowEpoch - 40 }
    'zoro-dev'          = @{ model = 'deepseek-v4.1-flash'; last = $nowEpoch - 5 }
    'robin-control'     = @{ model = 'deepseek-v4.1-flash'; last = $nowEpoch - 55 }
  }
  Update-HermesUi
  Set-Online $true
  Apply-Go
  Set-Status
} else {
  Update-Local
  Update-Today
  Start-GoFetch
  [void](Update-HermesLiveNames)
  Update-HermesActivity
  Start-HermesSpend
}
# render inicial del plan elegido + tildes/tooltips del selector de plan (Go por defecto)
Apply-Go
Update-PlanChrome
$timer.Start()

$app = [Windows.Application]::new()
$script:App = $app
$app.ShutdownMode = [Windows.ShutdownMode]::OnExplicitShutdown

if ($Watch) {
  $script:OpenCodeWasOpen = Test-OpenCodeOpen
}
if (-not $Watch -or $script:OpenCodeWasOpen) { [void]$win.Show() }

[void]$app.Run()
