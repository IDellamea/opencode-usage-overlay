#requires -Version 5.1
<#
  OpenCode Usage Overlay
  ----------------------
  Widget flotante siempre-encima con el uso en tiempo real:
    - tokens y costo de la sesión activa
    - tokens y costo de hoy
    - medidores del plan Go (5 h / semana / mes) con % y próximo reset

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
}
if (Test-Path $script:SettingsPath) {
  try {
    $saved = Get-Content $script:SettingsPath -Raw | ConvertFrom-Json
    foreach ($k in @($script:Settings.Keys)) {
      if ($null -ne $saved.$k) { $script:Settings[$k] = $saved.$k }
    }
  } catch { }
}

function Save-Settings {
  try { $script:Settings | ConvertTo-Json -Depth 4 | Set-Content $script:SettingsPath -Encoding UTF8 } catch { }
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
  try {
    $d = [DateTimeOffset]::Parse($iso, $inv).ToLocalTime()
    switch ($kind) {
      'rolling' { return ([char]0x21BB) + ' ' + $d.ToString('HH:mm', $inv) }
      'weekly'  { $days = @('dom','lun','mar','mié','jue','vie','sáb'); return ([char]0x21BB) + ' ' + $days[[int]$d.DayOfWeek] }
      'monthly' { return ([char]0x21BB) + ' ' + $d.ToString('dd/MM', $inv) }
      default   { return ([char]0x21BB) + ' ' + $d.ToString('dd/MM HH:mm', $inv) }
    }
  } catch { return '' }
}
function Get-Accent([double]$pct) {
  if ($pct -ge 90) { return [Windows.Media.Color]::FromRgb(0xF0, 0x66, 0x5C) }
  if ($pct -ge 70) { return [Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44) }
  return [Windows.Media.Color]::FromRgb(0x34, 0xC9, 0x8B)
}
function Brush([Windows.Media.Color]$c) { return [Windows.Media.SolidColorBrush]::new($c) }

# ---------------------------------------------------------------- XAML
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="OpenCode Usage"
        Width="332"
        SizeToContent="Height"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        ShowInTaskbar="False"
        ResizeMode="NoResize"
        Topmost="True"
        UseLayoutRounding="True"
        SnapsToDevicePixels="True">
  <Border x:Name="Root" CornerRadius="14" Background="#FA16110D" BorderBrush="#9C7A34" BorderThickness="1">
    <Border.Effect>
      <DropShadowEffect BlurRadius="22" ShadowDepth="0" Opacity="0.55" Color="#FF000000"/>
    </Border.Effect>
    <Border CornerRadius="12" BorderBrush="#33F2C14E" BorderThickness="1" Padding="13,11,13,11">
      <StackPanel>
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>

          <Grid Width="26" Height="26" VerticalAlignment="Center">
            <Canvas x:Name="Emblem" Width="26" Height="26">
              <Ellipse Canvas.Left="5.40" Canvas.Top="8.80" Width="15.20" Height="14.20" Fill="#F7EFE1"/>
              <Path Data="M 9.2,20.6 L 16.8,20.6 L 16.8,23.4 C 16.8,24.4 16.0,25.2 15.0,25.2 L 11.0,25.2 C 10.0,25.2 9.2,24.4 9.2,23.4 Z" Fill="#F7EFE1"/>
              <Ellipse Canvas.Left="8.20" Canvas.Top="12.90" Width="4.00" Height="5.00" Fill="#1A1410"/>
              <Ellipse Canvas.Left="13.80" Canvas.Top="12.90" Width="4.00" Height="5.00" Fill="#1A1410"/>
              <Path Data="M 13,18.0 L 14.2,20.0 L 11.8,20.0 Z" Fill="#1A1410"/>
              <Path Data="M 10.4,21.8 Q 13,22.5 15.6,21.8" Stroke="#1A1410" StrokeThickness="1.0"
                    StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
              <Path Data="M 6.4,9.4 C 6.4,1.6 19.6,1.6 19.6,9.4 Z" Fill="#F2C14E"/>
              <Ellipse Canvas.Left="1.10" Canvas.Top="7.50" Width="23.80" Height="4.40" Fill="#F2C14E"/>
              <Path Data="M 6.6,8.4 Q 13,10.2 19.4,8.4" Stroke="#C23A30" StrokeThickness="1.6"
                    StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
            </Canvas>
          </Grid>

          <TextBlock x:Name="EmblemLabel" Grid.Column="1" Text="BITÁCORA" FontSize="9" FontWeight="SemiBold"
                     Foreground="#C79A3C" VerticalAlignment="Center" Margin="7,0,0,0"/>

          <Border x:Name="StatusPill" Grid.Column="2" CornerRadius="10" Background="#2E2419" BorderBrush="#8A6A3C"
                  BorderThickness="1" Padding="8,3" VerticalAlignment="Center">
            <StackPanel Orientation="Horizontal">
              <Ellipse x:Name="StatusDot" Width="6" Height="6" Fill="#34C98B" VerticalAlignment="Center" Margin="0,0,5,0"/>
              <TextBlock x:Name="StatusText" Text="—" FontSize="10" Foreground="#F7EFE1"/>
            </StackPanel>
          </Border>
        </Grid>

        <TextBlock x:Name="ModelText" Text="conectando…" FontSize="10.5" Foreground="#C9B99E"
                   TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>

        <StackPanel x:Name="Details">
          <Grid x:Name="StatsGrid" Margin="0,12,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <Grid.RowDefinitions>
              <RowDefinition Height="Auto"/>
              <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <TextBlock x:Name="LabelSession" Grid.Row="0" Grid.Column="0" Text="Sesión" FontSize="11" Foreground="#C9B99E" Margin="0,0,0,6"/>
            <TextBlock x:Name="SessionTokens" Grid.Row="0" Grid.Column="1" Text="—" FontSize="11.5"
                       FontFamily="Cascadia Mono, Consolas" Foreground="#F7EFE1" HorizontalAlignment="Right" Margin="0,0,12,6"/>
            <TextBlock x:Name="SessionCost" Grid.Row="0" Grid.Column="2" Text="—" FontSize="11"
                       FontFamily="Cascadia Mono, Consolas" Foreground="#9C8A6F" Width="54" TextAlignment="Right" Margin="0,0,0,6"/>

            <TextBlock x:Name="LabelToday" Grid.Row="1" Grid.Column="0" Text="Hoy" FontSize="11" Foreground="#C9B99E"/>
            <TextBlock x:Name="TodayTokens" Grid.Row="1" Grid.Column="1" Text="—" FontSize="11.5"
                       FontFamily="Cascadia Mono, Consolas" Foreground="#F7EFE1" HorizontalAlignment="Right" Margin="0,0,12,0"/>
            <TextBlock x:Name="TodayCost" Grid.Row="1" Grid.Column="2" Text="—" FontSize="11"
                       FontFamily="Cascadia Mono, Consolas" Foreground="#9C8A6F" Width="54" TextAlignment="Right"/>
          </Grid>

          <Border x:Name="Sep" Height="1" Background="#3B2F23" Margin="0,10,0,0"/>

          <TextBlock x:Name="GoTitle" Text="PLAN GO" FontSize="8.5" FontWeight="SemiBold" Foreground="#C79A3C" Margin="0,9,0,6"/>

          <StackPanel x:Name="Meters">
            <Grid Margin="0,0,0,7">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="44"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock Text="5 h" FontSize="10.5" Foreground="#C9B99E" VerticalAlignment="Center"/>
              <Grid x:Name="TrackRolling" Grid.Column="1" Height="6" VerticalAlignment="Center" Margin="0,0,8,0">
                <Border Background="#2A211A" CornerRadius="3"/>
                <Border x:Name="BarRolling" Background="#FF34C98B" CornerRadius="3" HorizontalAlignment="Left" Width="0"/>
              </Grid>
              <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                <TextBlock x:Name="PctRolling" Text="—" FontSize="10.5" FontWeight="SemiBold"
                           Foreground="#F7EFE1" Width="32" TextAlignment="Right"/>
                <TextBlock x:Name="ResetRolling" Text="" FontSize="9" Foreground="#9C8A6F" Width="50" TextAlignment="Right"/>
              </StackPanel>
            </Grid>

            <Grid Margin="0,0,0,7">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="44"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock Text="Semana" FontSize="10.5" Foreground="#C9B99E" VerticalAlignment="Center"/>
              <Grid x:Name="TrackWeekly" Grid.Column="1" Height="6" VerticalAlignment="Center" Margin="0,0,8,0">
                <Border Background="#2A211A" CornerRadius="3"/>
                <Border x:Name="BarWeekly" Background="#FF34C98B" CornerRadius="3" HorizontalAlignment="Left" Width="0"/>
              </Grid>
              <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                <TextBlock x:Name="PctWeekly" Text="—" FontSize="10.5" FontWeight="SemiBold"
                           Foreground="#F7EFE1" Width="32" TextAlignment="Right"/>
                <TextBlock x:Name="ResetWeekly" Text="" FontSize="9" Foreground="#9C8A6F" Width="50" TextAlignment="Right"/>
              </StackPanel>
            </Grid>

            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="44"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock Text="Mes" FontSize="10.5" Foreground="#C9B99E" VerticalAlignment="Center"/>
              <Grid x:Name="TrackMonthly" Grid.Column="1" Height="6" VerticalAlignment="Center" Margin="0,0,8,0">
                <Border Background="#2A211A" CornerRadius="3"/>
                <Border x:Name="BarMonthly" Background="#FF34C98B" CornerRadius="3" HorizontalAlignment="Left" Width="0"/>
              </Grid>
              <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                <TextBlock x:Name="PctMonthly" Text="—" FontSize="10.5" FontWeight="SemiBold"
                           Foreground="#F7EFE1" Width="32" TextAlignment="Right"/>
                <TextBlock x:Name="ResetMonthly" Text="" FontSize="9" Foreground="#9C8A6F" Width="50" TextAlignment="Right"/>
              </StackPanel>
            </Grid>
          </StackPanel>

          <Grid x:Name="CrewHeader" Margin="0,10,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="CrewLabel" Text="TRIPULACIÓN" FontSize="9" FontWeight="SemiBold"
                       Foreground="#C79A3C" VerticalAlignment="Center"/>
            <TextBlock x:Name="CrewTokens" Grid.Column="1" Text="Hermes hoy sin datos" FontSize="10"
                       FontFamily="Cascadia Mono, Consolas" Foreground="#9C8A6F" VerticalAlignment="Center"/>
          </Grid>

          <WrapPanel x:Name="CrewChips" Margin="0,6,0,0"/>

          <TextBlock x:Name="Footnote" Text=" " FontSize="9.5" Foreground="#9C8A6F" Margin="0,1,0,0"
                     TextTrimming="CharacterEllipsis"/>
        </StackPanel>
      </StackPanel>
    </Border>
  </Border>
</Window>
'@

$win = [Windows.Markup.XamlReader]::Parse($xaml)

# ---------------------------------------------------------------- elements
$Root          = $win.FindName('Root')
$Emblem        = $win.FindName('Emblem')
$EmblemLabel   = $win.FindName('EmblemLabel')
$ModelText     = $win.FindName('ModelText')
$StatusPill    = $win.FindName('StatusPill')
$StatusDot     = $win.FindName('StatusDot')
$StatusText    = $win.FindName('StatusText')
$StatsGrid     = $win.FindName('StatsGrid')
$SessionTokens = $win.FindName('SessionTokens')
$SessionCost   = $win.FindName('SessionCost')
$TodayTokens   = $win.FindName('TodayTokens')
$TodayCost     = $win.FindName('TodayCost')
$Sep           = $win.FindName('Sep')
$Meters        = $win.FindName('Meters')
$CrewHeader    = $win.FindName('CrewHeader')
$CrewLabel     = $win.FindName('CrewLabel')
$CrewTokens    = $win.FindName('CrewTokens')
$CrewChips     = $win.FindName('CrewChips')
$Footnote      = $win.FindName('Footnote')
$Details       = $win.FindName('Details')
$LabelSession  = $win.FindName('LabelSession')
$LabelToday    = $win.FindName('LabelToday')
$GoTitle       = $win.FindName('GoTitle')

# Rótulos de fuente (mejora #3): qué mide cada bloque y qué NO incluye
$tipSession = 'Sesiones registradas por el server local de OpenCode. El uso por API (p. ej. Hermes con OPENCODE_GO_API_KEY) no aparece acá.'
$tipToday   = 'Acumulado del día en el server local de OpenCode (00:00 local -> ahora). El uso por API (p. ej. Hermes con OPENCODE_GO_API_KEY) no se incluye.'
$tipGo      = 'Límites del plan Go (fuente: server local de OpenCode / API de Go).'
foreach ($el in @($LabelSession, $SessionTokens, $SessionCost)) { $el.ToolTip = $tipSession }
foreach ($el in @($LabelToday, $TodayTokens, $TodayCost)) { $el.ToolTip = $tipToday }
foreach ($el in @($GoTitle, $Meters)) { $el.ToolTip = $tipGo }

$script:Bars   = @{ rolling = $win.FindName('BarRolling'); weekly = $win.FindName('BarWeekly'); monthly = $win.FindName('BarMonthly') }
$script:Tracks = @{ rolling = $win.FindName('TrackRolling'); weekly = $win.FindName('TrackWeekly'); monthly = $win.FindName('TrackMonthly') }
$script:Pcts   = @{ rolling = $win.FindName('PctRolling'); weekly = $win.FindName('PctWeekly'); monthly = $win.FindName('PctMonthly') }
$script:Resets = @{ rolling = $win.FindName('ResetRolling'); weekly = $win.FindName('ResetWeekly'); monthly = $win.FindName('ResetMonthly') }

$win.Topmost = [bool]$script:Settings.topmost
$win.Opacity = [double]$script:Settings.opacity
if ([bool]$script:Settings.collapsed) { $Details.Visibility = [Windows.Visibility]::Collapsed }

# position: restore or bottom-right
$wa = [Windows.SystemParameters]::WorkArea
$win.WindowStartupLocation = 'Manual'
$script:PosFromSettings = ($script:Settings.left -ne $null -and $script:Settings.top -ne $null)
if ($script:PosFromSettings) {
  $win.Left = [double]$script:Settings.left
  $win.Top  = [double]$script:Settings.top
} else {
  $win.Left = $wa.Right - 332 - 24
  $win.Top  = $wa.Bottom - 247 - 16
}
# con SizeToContent la altura real recién se conoce al cargar: ajustar para no
# quedar debajo de la barra de tareas (la línea de Hermes agregó alto)
$win.Add_Loaded({
  try {
    $wa2 = [Windows.SystemParameters]::WorkArea
    $h = $win.ActualHeight
    $w = $win.ActualWidth
    if (-not $script:PosFromSettings) {
      $win.Left = $wa2.Right - $w - 24
      $win.Top  = $wa2.Bottom - $h - 16
    } elseif (($win.Top + $h) -gt $wa2.Bottom) {
      $win.Top = [Math]::Max($wa2.Top, $wa2.Bottom - $h - 16)
    }
  } catch { }
})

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
  # 4 estados del pill (tema BITÁCORA): colores, texto, pulso y glow según la spec §5.3
  switch ($state) {
    'trabajando' {
      $StatusPill.Background = Brush ([Windows.Media.Color]::FromRgb(0x3A, 0x2A, 0x14))
      $StatusPill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0xB9, 0x8A, 0x2E))
      $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44))
      $StatusText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44))
      $StatusText.Text = '¡al abordaje!'
      $glow = New-Object Windows.Media.Effects.DropShadowEffect
      $glow.BlurRadius = 10
      $glow.ShadowDepth = 0
      $glow.Opacity = 0.35
      $glow.Color = [Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44)
      $StatusPill.Effect = $glow
      Start-Pulse $StatusDot 0.25
    }
    'limite' {
      $StatusPill.Background = Brush ([Windows.Media.Color]::FromRgb(0x3A, 0x1B, 0x18))
      $StatusPill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0xC0, 0x50, 0x48))
      $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0xF0, 0x66, 0x5C))
      $StatusText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xFF, 0xD9, 0xD4))
      $StatusText.Text = 'límite'
      Stop-Pulse $StatusDot
      $StatusPill.Effect = $null
    }
    'offline' {
      $StatusPill.Background = Brush ([Windows.Media.Color]::FromRgb(0x2A, 0x26, 0x22))
      $StatusPill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x85, 0x76, 0x59))
      $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0xF0, 0x66, 0x5C))
      $StatusText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xC9, 0xB9, 0x9E))
      $StatusText.Text = 'sin conexión'
      Stop-Pulse $StatusDot
      $StatusPill.Effect = $null
    }
    default {
      $StatusPill.Background = Brush ([Windows.Media.Color]::FromRgb(0x2E, 0x24, 0x19))
      $StatusPill.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x8A, 0x6A, 0x3C))
      $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0x34, 0xC9, 0x8B))
      $StatusText.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xF7, 0xEF, 0xE1))
      $StatusText.Text = 'en guardia'
      Stop-Pulse $StatusDot
      $StatusPill.Effect = $null
    }
  }
}
function Set-Online([bool]$on) {
  $script:Online = $on
  if (-not $on) {
    $Emblem.Opacity = 0.55
    $ModelText.Text = Get-OfflineReason
    Set-StatusPill 'offline'
  } else {
    $Emblem.Opacity = 1.0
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
    $Footnote.Foreground = Brush ([Windows.Media.Color]::FromRgb(0x9C, 0x8A, 0x6F))
  }
}
function Update-GoUi {
  $t = Get-GoStateTexts
  if ($script:GoState -eq 'ok') {
    $script:GoShort = ''; $script:GoShortLong = ''
  } else {
    $script:GoShort = [string]$t[0]; $script:GoShortLong = [string]$t[1]
  }
  $goTip = $tipGo
  if ($script:GoShortLong) { $goTip = $tipGo + [Environment]::NewLine + $script:GoShortLong }
  $GoTitle.ToolTip = $goTip
  $Meters.ToolTip = $goTip
  Update-Footnote
}
function Set-Meter([string]$kind, $meter) {
  $bar   = $script:Bars[$kind]
  $pctT  = $script:Pcts[$kind]
  $rstT  = $script:Resets[$kind]
  $track = $script:Tracks[$kind]
  if ($null -eq $meter) {
    $pctT.Text = '—'; $rstT.Text = ''; $bar.Width = 0
    $pctT.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xF7, 0xEF, 0xE1))
    $bar.Background = Brush ([Windows.Media.Color]::FromRgb(0x34, 0xC9, 0x8B))
    return
  }
  $pct = [double]$meter.percent
  if ($pct -lt 0) { $pct = 0 } elseif ($pct -gt 100) { $pct = 100 }
  $pctT.Text = if ($pct -lt 10) { [string]::Format($inv, '{0:N1}%', $pct) } else { [string]::Format($inv, '{0:N0}%', $pct) }
  $pctT.Foreground = Brush (Get-Accent $pct)
  $rstT.Text = Fmt-Reset $meter.resetsAt $kind
  $bar.Background = Brush (Get-Accent $pct)
  $w = 0.0
  if ($track.ActualWidth -gt 0) { $w = [Math]::Round($track.ActualWidth * ($pct / 100.0), 1) }
  if ($pct -gt 0 -and $w -lt 2) { $w = 2 }
  $bar.Width = $w
}
function Apply-Go {
  if ($null -eq $script:Go) {
    foreach ($k in @('rolling','weekly','monthly')) { Set-Meter $k $null }
    $script:Limited = $false
    Update-GoUi
    return
  }
  $script:Limited = [bool]($script:Go.rolling.limited -or $script:Go.weekly.limited -or $script:Go.monthly.limited)
  Set-Meter 'rolling' $script:Go.rolling
  Set-Meter 'weekly'  $script:Go.weekly
  Set-Meter 'monthly' $script:Go.monthly
  Update-GoUi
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
    if ($s.model) { $ModelText.Text = "$($s.model.providerID)/$($s.model.id)" }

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
  } catch {
    $TodayTokens.Text = '—'
    $TodayCost.Text = '—'
    $script:TodayNote = 'sin datos de hoy'
    Update-Footnote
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

function Get-HermesNamesText([int]$agents) {
  # "Hermes 3: luffy, zoro, robin" (alias cortos; recorta con … si no entra)
  # $agents = cantidad de nombres validados (nunca menos nombres que el numero)
  $aliases = @()
  foreach ($n in @($script:HermesActiveNames)) {
    $a = Get-HermesShortName ([string]$n)
    if ($a) { $aliases += $a }
  }
  if ($aliases.Count -lt 1) { return '' }
  $head = "Hermes ${agents}: "
  $max = 40 - $head.Length
  if ($max -lt 6) { $max = 6 }
  $acc = ''
  $cut = $false
  foreach ($a in $aliases) {
    $cand = if ($acc) { "$acc, $a" } else { $a }
    if ($cand.Length -gt $max -and $acc) { $cut = $true; break }
    $acc = $cand
  }
  if ($cut) { $acc = $acc + '…' }
  return ($head + $acc)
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
  if ($tip) { $Root.ToolTip = $tip } else { $Root.ToolTip = $null }
}

# ---------------------------------------------------------------- tripulación (chips con avatares)
$script:AvatarsDir   = Join-Path $PSScriptRoot 'avatars'
$script:AvatarCache  = @{}
$script:CrewMaxChips = 7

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
function New-CrewChip([string]$slug, [string]$alias, [bool]$dim = $false, [string]$suffix = '') {
  # ítem del WrapPanel: chip [miniatura circular 24 px] alias [+ sufijo tenue] (spec v2: chip 30, radio 15)
  $item = New-Object Windows.Controls.StackPanel
  $item.Orientation = [Windows.Controls.Orientation]::Horizontal
  $item.Margin = New-Object Windows.Thickness(0, 0, 6, 6)

  $border = New-Object Windows.Controls.Border
  $border.CornerRadius = New-Object Windows.CornerRadius(15)
  $border.BorderThickness = New-Object Windows.Thickness(1)
  $border.Padding = New-Object Windows.Thickness(2, 2, 8, 2)
  if ($dim) {
    $border.Background  = Brush ([Windows.Media.Color]::FromRgb(0x22, 0x1B, 0x15))
    $border.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x4A, 0x3F, 0x32))
  } else {
    $border.Background  = Brush ([Windows.Media.Color]::FromRgb(0x2E, 0x24, 0x19))
    $border.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x5A, 0x46, 0x30))
  }

  $row = New-Object Windows.Controls.StackPanel
  $row.Orientation = [Windows.Controls.Orientation]::Horizontal

  $img = New-Object Windows.Controls.Image
  $img.Width = 24
  $img.Height = 24
  $img.Stretch = [Windows.Media.Stretch]::Uniform
  $img.Source = Get-AvatarBitmap (Resolve-AvatarKey $slug)
  [Windows.Media.RenderOptions]::SetBitmapScalingMode($img, [Windows.Media.BitmapScalingMode]::HighQuality)
  if ($dim) { $img.Opacity = 0.5 }
  [void]$row.Children.Add($img)

  $tb = New-Object Windows.Controls.TextBlock
  $tb.Text = $alias
  $tb.FontSize = 10.5
  $tb.VerticalAlignment = [Windows.VerticalAlignment]::Center
  $tb.Margin = New-Object Windows.Thickness(5, 0, 0, 0)
  if ($dim) { $tb.Foreground = Brush ([Windows.Media.Color]::FromRgb(0x9C, 0x8A, 0x6F)) }
  else      { $tb.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xF7, 0xEF, 0xE1)) }
  [void]$row.Children.Add($tb)

  $border.Child = $row
  [void]$item.Children.Add($border)

  if ($suffix) {
    $sf = New-Object Windows.Controls.TextBlock
    $sf.Text = $suffix
    $sf.FontSize = 9.5
    $sf.Foreground = Brush ([Windows.Media.Color]::FromRgb(0x9C, 0x8A, 0x6F))
    $sf.VerticalAlignment = [Windows.VerticalAlignment]::Center
    $sf.Margin = New-Object Windows.Thickness(2, 0, 0, 0)
    [void]$item.Children.Add($sf)
  }
  return $item
}
function New-CrewMore([int]$n) {
  # chip +N del overflow (ítem del WrapPanel)
  $border = New-Object Windows.Controls.Border
  $border.CornerRadius = New-Object Windows.CornerRadius(15)
  $border.Background = Brush ([Windows.Media.Color]::FromRgb(0x3A, 0x2C, 0x1D))
  $border.BorderBrush = Brush ([Windows.Media.Color]::FromRgb(0x8A, 0x6A, 0x3C))
  $border.BorderThickness = New-Object Windows.Thickness(1)
  $border.Height = 30
  $border.Padding = New-Object Windows.Thickness(8, 0, 8, 0)
  $border.Margin = New-Object Windows.Thickness(0, 0, 6, 6)
  $border.VerticalAlignment = [Windows.VerticalAlignment]::Top

  $tb = New-Object Windows.Controls.TextBlock
  $tb.Text = "+$n"
  $tb.FontSize = 10
  $tb.FontFamily = New-Object Windows.Media.FontFamily("Cascadia Mono, Consolas")
  $tb.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xF7, 0xEF, 0xE1))
  $tb.VerticalAlignment = [Windows.VerticalAlignment]::Center
  $border.Child = $tb
  return $border
}

function Update-HermesText {
  # texto plano del bloque Hermes (mismo formato que la vieja línea; va a overlay.state.json y "Copiar resumen")
  $ag = [int]$script:HermesAgents
  $names = @($script:HermesActiveNames | Where-Object { $_ })
  $nameCount = $names.Count
  $spend = $null
  if ($script:HermesSpendOk) { $spend = "$(Fmt-Tokens $script:HermesTodayTokens) tok" }
  if ($script:HermesSource -ne 'none' -and ($nameCount -gt 0 -or $ag -gt 0)) {
    # con nombres validados el numero del texto es la cantidad de nombres (nunca "Hermes 0:")
    $show = $ag
    $namesText = ''
    if ($nameCount -gt 0) {
      $show = $nameCount
      $namesText = Get-HermesNamesText $nameCount
    }
    if (-not $namesText) {
      $word = 'activos'
      if ($show -eq 1) { $word = 'activo' }
      $namesText = "Hermes $show $word"
    }
    if ($spend) { return "$namesText · hoy $spend" }
    return "$namesText · hoy sin datos"
  } elseif ($spend) {
    return "Hermes hoy: $spend"
  }
  return 'Hermes hoy: sin datos'
}

function Update-HermesUi {
  $hTip = Get-HermesTip
  $CrewHeader.ToolTip = $hTip
  $CrewLabel.ToolTip = $hTip
  $CrewChips.ToolTip = $hTip
  $StatusPill.ToolTip = $hTip

  # tokens de Hermes hoy, a la derecha de TRIPULACIÓN
  if ($script:HermesSpendOk) {
    $CrewTokens.Text = "Hermes hoy $(Fmt-Tokens $script:HermesTodayTokens) tok"
    $CrewTokens.Foreground = Brush ([Windows.Media.Color]::FromRgb(0xC9, 0xB9, 0x9E))
  } else {
    $CrewTokens.Text = 'Hermes hoy sin datos'
    $CrewTokens.Foreground = Brush ([Windows.Media.Color]::FromRgb(0x9C, 0x8A, 0x6F))
  }
  $CrewTokens.ToolTip = Get-HermesSpendTip

  $script:HermesText = Update-HermesText

  # chips de la tripulación (árbol de decisión de la spec §7)
  $CrewChips.Children.Clear()
  $w = [int]$script:HermesActiveWindow
  if ($w -le 0) { $w = 150 }
  $names = @($script:HermesActiveNames | Where-Object { $_ })
  $MAX = [int]$script:CrewMaxChips
  if ($script:HermesSource -eq 'none') {
    $chip = New-CrewChip 'generico' 'Hermes sin gateway' $true
    $chip.ToolTip = $hTip
    [void]$CrewChips.Children.Add($chip)
  } elseif ($names.Count -ge 1) {
    foreach ($slug in @($names | Select-Object -First $MAX)) {
      $alias = Get-HermesShortName ([string]$slug)
      if (-not $alias) { $alias = [string]$slug }
      $chip = New-CrewChip ([string]$slug) $alias $false
      $chip.ToolTip = "Hermes: $slug activo en los últimos $w s"
      [void]$CrewChips.Children.Add($chip)
    }
    if ($names.Count -gt $MAX) {
      $more = $names.Count - $MAX
      $hidden = @()
      foreach ($slug in @($names | Select-Object -Skip $MAX)) {
        $a = Get-HermesShortName ([string]$slug)
        if ($a) { $hidden += $a }
      }
      $mc = New-CrewMore $more
      if ($hidden.Count -gt 0) { $mc.ToolTip = "y $more más: $($hidden -join ', ')" }
      [void]$CrewChips.Children.Add($mc)
    }
  } elseif ([int]$script:HermesAgents -gt 0) {
    $ag = [int]$script:HermesAgents
    $word = 'activos'
    if ($ag -eq 1) { $word = 'activo' }
    $chip = New-CrewChip 'generico' "Hermes $ag $word" $true
    $chip.ToolTip = $hTip
    [void]$CrewChips.Children.Add($chip)
  } else {
    $chip = New-CrewChip 'generico' 'sin actividad' $true "en los últimos $w s"
    $chip.ToolTip = $hTip
    [void]$CrewChips.Children.Add($chip)
  }
  Update-RootTip
}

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
  foreach ($k in @($targets.Keys)) {
    $slug = [string]$k
    $sig = [string]$targets[$k]
    $last = $null
    if ($map.ContainsKey($slug) -and $null -ne $map[$slug]) {
      try { $last = [double]$map[$slug] } catch { $last = $null }
    }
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
      foreach ($k in $stale) { $script:HermesCrewLast.Remove($k) }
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
    if ($obj.PSObject.Properties.Name -contains 'active') {
      foreach ($n in @($obj.active)) { if ($n -and ($script:CrewSlugs -contains [string]$n)) { $names += [string]$n } }
    }
    $script:HermesHelperActive = @($names)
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

# drag + double click (hide)
$Root.Add_MouseLeftButtonDown({
  if ($_.ClickCount -eq 2) { Toggle-Collapse; return }
  if ($_.ButtonState -eq [Windows.Input.MouseButtonState]::Pressed) {
    try { $win.DragMove() } catch { }
  }
})

# context menu
$ctx = [Windows.Controls.ContextMenu]::new()
$miTop  = [Windows.Controls.MenuItem]::new(); $miTop.Header = 'Siempre visible'; $miTop.IsCheckable = $true; $miTop.IsChecked = [bool]$script:Settings.topmost
$miTop.Add_Click({ $win.Topmost = $miTop.IsChecked; $script:Settings.topmost = $miTop.IsChecked; Save-Settings })
$miCollapse = [Windows.Controls.MenuItem]::new(); $miCollapse.Header = 'Colapsar / expandir (doble clic)'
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
  $txt = @(
    "Sesión: $($SessionTokens.Text) ($($SessionCost.Text))",
    "Hoy: $($TodayTokens.Text) ($($TodayCost.Text))",
    "Go 5h: $($PctRolling.Text)  Semana: $($PctWeekly.Text)  Mes: $($PctMonthly.Text)",
    "Tripulación: $crewTxt · $($CrewTokens.Text)"
  ) -join [Environment]::NewLine
  try { [Windows.Clipboard]::SetText($txt) } catch { }
})
$miQuit = [Windows.Controls.MenuItem]::new(); $miQuit.Header = 'Salir'
$miQuit.Add_Click({ $win.Close() })
[void]$ctx.Items.Add($miTop)
[void]$ctx.Items.Add($miCollapse)
[void]$ctx.Items.Add($miHide)
[void]$ctx.Items.Add($miCopy)
[void]$ctx.Items.Add([Windows.Controls.Separator]::new())
[void]$ctx.Items.Add($miQuit)
$Root.ContextMenu = $ctx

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

# persist position
$win.Add_LocationChanged({
  $script:Settings.left = [Math]::Round($win.Left, 0)
  $script:Settings.top  = [Math]::Round($win.Top, 0)
})
$win.Add_Closed({
  Save-Settings
  if ($script:Tray) { $script:Tray.Visible = $false; $script:Tray.Dispose() }
  if ($script:App) { $script:App.Shutdown() }
})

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
      if (((Get-Date) - $script:HermesLastPoll).TotalSeconds -ge 5) { Update-HermesActivity }
      if (((Get-Date) - $script:HermesLastLive).TotalSeconds -ge $script:HermesLiveIntervalS) {
        if (Update-HermesLiveNames) { Update-HermesUi }
      }
      Check-HermesSpend
      if ($null -eq $script:HermesSpendProc -and ((Get-Date) - $script:HermesLastSpendTry).TotalSeconds -ge 60) { Start-HermesSpend }
    }

    # re-apply bar widths once layout exists
    if ($script:Tick -le 3) { Apply-Go }

    # state file (debug / screenshots)
    if (($script:Tick % 5) -eq 0) {
    try {
      $p = $win.PointToScreen([Windows.Point]::new(0, 0))
      [ordered]@{
        left = [Math]::Round($p.X); top = [Math]::Round($p.Y)
        width = [Math]::Round($win.ActualWidth); height = [Math]::Round($win.ActualHeight)
        visible = $win.IsVisible; online = $script:Online; busy = $script:Busy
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
      } | ConvertTo-Json -Compress | Set-Content $script:StatePath -Encoding UTF8
    } catch { }
    }
  } catch {
    if ($Debug) { Write-Host $_ }
  }
})

# ---------------------------------------------------------------- run
if ($Demo) {
  $script:Go = @{
    rolling = @{ percent = 42; limited = $false; resetsAt = (Get-Date).AddHours(2).ToString('o') }
    weekly  = @{ percent = 68; limited = $false; resetsAt = (Get-Date).AddDays(2).ToString('o') }
    monthly = @{ percent = 91; limited = $false; resetsAt = (Get-Date).AddDays(20).ToString('o') }
  }
  $script:GoSource = 'local'
  $script:GoState = 'ok'
  $ModelText.Text = 'opencode/deepseek-v4.1-flash-free'
  $SessionTokens.Text = Fmt-Tokens 1240000
  $SessionCost.Text = Fmt-Usd 0.42
  $TodayTokens.Text = Fmt-Tokens 8400000
  $TodayCost.Text = Fmt-Usd 1.87
  $script:TodayNote = '312 pasos hoy · caché 41.2 M'
  Update-Footnote
  $script:HermesOnline = $true
  $script:HermesBusy = $true
  $script:HermesAgents = 3
  $script:HermesSessions = 1
  $script:HermesSource = 'http'
  $script:HermesStateName = 'running'
  $script:HermesUpdatedAt = (Get-Date).ToUniversalTime().ToString('o')
  $script:HermesSpendOk = $true
  $script:HermesTodayTokens = 8033213
  $script:HermesTodayCostUsd = 0.0
  $script:HermesTodayProfiles = 6
  $script:HermesTodaySessions = 36
  $script:HermesTodayCache = 182368512
  $script:HermesActiveNames = @('luffy-orquestador', 'zoro-dev', 'robin-control')
  $script:HermesActiveWindow = 150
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
$timer.Start()

$app = [Windows.Application]::new()
$script:App = $app
$app.ShutdownMode = [Windows.ShutdownMode]::OnExplicitShutdown

if ($Watch) {
  $script:OpenCodeWasOpen = Test-OpenCodeOpen
}
if (-not $Watch -or $script:OpenCodeWasOpen) { [void]$win.Show() }

[void]$app.Run()
