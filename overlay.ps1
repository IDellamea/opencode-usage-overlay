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
$script:ConfigDir    = Join-Path $env:USERPROFILE '.config\opencode'
$script:SettingsPath = Join-Path $PSScriptRoot 'overlay.settings.json'
$script:StatePath    = Join-Path $PSScriptRoot 'overlay.state.json'
$script:BaseUrl      = 'http://127.0.0.1:28894'
$script:Auth         = $null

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
function Resolve-Server {
  try {
    $info = & opencode api get /api/info 2>$null | Out-String | ConvertFrom-Json
    if ($info.urls -and $info.urls.Count -gt 0) { $script:BaseUrl = $info.urls[0] }
  } catch { }
  try {
    $svc = Get-Content (Join-Path $script:ConfigDir 'service.json') -Raw -ErrorAction Stop | ConvertFrom-Json
    if ($svc.password) {
      $script:Auth = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("opencode:$($svc.password)"))
    }
  } catch { }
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
  if ($pct -ge 90) { return [Windows.Media.Color]::FromRgb(0xF1, 0x5B, 0x5B) }
  if ($pct -ge 70) { return [Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44) }
  return [Windows.Media.Color]::FromRgb(0x2F, 0xC5, 0x8A)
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
  <Border x:Name="Root" CornerRadius="16" Background="#F0131317" BorderBrush="#30FFFFFF" BorderThickness="1" Padding="14,12,14,12">
    <Border.Effect>
      <DropShadowEffect BlurRadius="24" ShadowDepth="0" Opacity="0.55" Color="#FF000000"/>
    </Border.Effect>
    <StackPanel>
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>

        <Grid Width="42" Height="42" Margin="0,0,10,0">
          <Ellipse x:Name="AvatarRing" Width="42" Height="42" Stroke="#552FC58A" StrokeThickness="1.5"/>
          <Ellipse x:Name="AvatarBlob" Width="32" Height="32" Fill="#FF2FC58A">
            <Ellipse.Effect>
              <DropShadowEffect BlurRadius="10" ShadowDepth="0" Opacity="0.45" Color="#FF2FC58A"/>
            </Ellipse.Effect>
          </Ellipse>
          <Canvas Width="32" Height="32" HorizontalAlignment="Center" VerticalAlignment="Center">
            <Ellipse x:Name="EyeL" Width="4" Height="5.5" Fill="#E6111116" Canvas.Left="9" Canvas.Top="11"/>
            <Ellipse x:Name="EyeR" Width="4" Height="5.5" Fill="#E6111116" Canvas.Left="19" Canvas.Top="11"/>
            <Path Data="M 11,20 Q 16,24 21,20" Stroke="#E6111116" StrokeThickness="1.6"
                  StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
          </Canvas>
        </Grid>

        <StackPanel Grid.Column="1" VerticalAlignment="Center">
          <TextBlock Text="OpenCode" FontSize="15" FontWeight="SemiBold" Foreground="#F5FFFFFF"/>
          <TextBlock x:Name="ModelText" Text="conectando…" FontSize="10.5" Foreground="#80FFFFFF"
                     TextTrimming="CharacterEllipsis" MaxWidth="168" HorizontalAlignment="Left" Margin="0,1,0,0"/>
        </StackPanel>

        <Border x:Name="StatusPill" Grid.Column="2" CornerRadius="9" Background="#1AFFFFFF" Padding="8,3" VerticalAlignment="Center">
          <StackPanel Orientation="Horizontal">
            <Ellipse x:Name="StatusDot" Width="6" Height="6" Fill="#FF8A8A8A" VerticalAlignment="Center" Margin="0,0,5,0"/>
            <TextBlock x:Name="StatusText" Text="—" FontSize="10" Foreground="#D9FFFFFF"/>
          </StackPanel>
        </Border>
      </Grid>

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

        <TextBlock Grid.Row="0" Grid.Column="0" Text="Sesión" FontSize="11" Foreground="#8CFFFFFF" Margin="0,0,0,6"/>
        <TextBlock x:Name="SessionTokens" Grid.Row="0" Grid.Column="1" Text="—" FontSize="11.5"
                   FontFamily="Cascadia Mono, Consolas" Foreground="#F2FFFFFF" HorizontalAlignment="Right" Margin="0,0,12,6"/>
        <TextBlock x:Name="SessionCost" Grid.Row="0" Grid.Column="2" Text="—" FontSize="11"
                   FontFamily="Cascadia Mono, Consolas" Foreground="#66FFFFFF" Width="54" TextAlignment="Right" Margin="0,0,0,6"/>

        <TextBlock Grid.Row="1" Grid.Column="0" Text="Hoy" FontSize="11" Foreground="#8CFFFFFF"/>
        <TextBlock x:Name="TodayTokens" Grid.Row="1" Grid.Column="1" Text="—" FontSize="11.5"
                   FontFamily="Cascadia Mono, Consolas" Foreground="#F2FFFFFF" HorizontalAlignment="Right" Margin="0,0,12,0"/>
        <TextBlock x:Name="TodayCost" Grid.Row="1" Grid.Column="2" Text="—" FontSize="11"
                   FontFamily="Cascadia Mono, Consolas" Foreground="#66FFFFFF" Width="54" TextAlignment="Right"/>
      </Grid>

      <Border x:Name="Sep" Height="1" Background="#1AFFFFFF" Margin="0,10,0,0"/>

      <TextBlock Text="PLAN GO" FontSize="8.5" Foreground="#4DFFFFFF" Margin="0,9,0,6"/>

      <StackPanel x:Name="Meters">
        <Grid Margin="0,0,0,7">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="44"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock Text="5 h" FontSize="10.5" Foreground="#99FFFFFF" VerticalAlignment="Center"/>
          <Grid x:Name="TrackRolling" Grid.Column="1" Height="6" VerticalAlignment="Center" Margin="0,0,8,0">
            <Border Background="#24FFFFFF" CornerRadius="3"/>
            <Border x:Name="BarRolling" Background="#FF2FC58A" CornerRadius="3" HorizontalAlignment="Left" Width="0"/>
          </Grid>
          <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock x:Name="PctRolling" Text="—" FontSize="10.5" FontWeight="SemiBold"
                       Foreground="#F2FFFFFF" Width="32" TextAlignment="Right"/>
            <TextBlock x:Name="ResetRolling" Text="" FontSize="9" Foreground="#66FFFFFF" Width="50" TextAlignment="Right"/>
          </StackPanel>
        </Grid>

        <Grid Margin="0,0,0,7">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="44"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock Text="Semana" FontSize="10.5" Foreground="#99FFFFFF" VerticalAlignment="Center"/>
          <Grid x:Name="TrackWeekly" Grid.Column="1" Height="6" VerticalAlignment="Center" Margin="0,0,8,0">
            <Border Background="#24FFFFFF" CornerRadius="3"/>
            <Border x:Name="BarWeekly" Background="#FF2FC58A" CornerRadius="3" HorizontalAlignment="Left" Width="0"/>
          </Grid>
          <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock x:Name="PctWeekly" Text="—" FontSize="10.5" FontWeight="SemiBold"
                       Foreground="#F2FFFFFF" Width="32" TextAlignment="Right"/>
            <TextBlock x:Name="ResetWeekly" Text="" FontSize="9" Foreground="#66FFFFFF" Width="50" TextAlignment="Right"/>
          </StackPanel>
        </Grid>

        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="44"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <TextBlock Text="Mes" FontSize="10.5" Foreground="#99FFFFFF" VerticalAlignment="Center"/>
          <Grid x:Name="TrackMonthly" Grid.Column="1" Height="6" VerticalAlignment="Center" Margin="0,0,8,0">
            <Border Background="#24FFFFFF" CornerRadius="3"/>
            <Border x:Name="BarMonthly" Background="#FF2FC58A" CornerRadius="3" HorizontalAlignment="Left" Width="0"/>
          </Grid>
          <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock x:Name="PctMonthly" Text="—" FontSize="10.5" FontWeight="SemiBold"
                       Foreground="#F2FFFFFF" Width="32" TextAlignment="Right"/>
            <TextBlock x:Name="ResetMonthly" Text="" FontSize="9" Foreground="#66FFFFFF" Width="50" TextAlignment="Right"/>
          </StackPanel>
        </Grid>
      </StackPanel>

      <TextBlock x:Name="Footnote" Text=" " FontSize="9.5" Foreground="#59FFFFFF" Margin="0,9,0,0"
                 TextTrimming="CharacterEllipsis"/>
      </StackPanel>
    </StackPanel>
  </Border>
</Window>
'@

$win = [Windows.Markup.XamlReader]::Parse($xaml)

# ---------------------------------------------------------------- elements
$Root          = $win.FindName('Root')
$AvatarRing    = $win.FindName('AvatarRing')
$AvatarBlob    = $win.FindName('AvatarBlob')
$EyeL          = $win.FindName('EyeL')
$EyeR          = $win.FindName('EyeR')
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
$Footnote      = $win.FindName('Footnote')
$Details       = $win.FindName('Details')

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
if ($script:Settings.left -ne $null -and $script:Settings.top -ne $null) {
  $win.Left = [double]$script:Settings.left
  $win.Top  = [double]$script:Settings.top
} else {
  $win.Left = $wa.Right - 332 - 24
  $win.Top  = $wa.Bottom - 213 - 16
}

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
function Start-Blink {
  foreach ($eye in @($EyeL, $EyeR)) {
    $kf = [Windows.Media.Animation.DoubleAnimationUsingKeyFrames]::new()
    $kf.Duration = [Windows.Duration]::new([TimeSpan]::FromSeconds(5.4))
    $kf.RepeatBehavior = [Windows.Media.Animation.RepeatBehavior]::Forever
    foreach ($p in @(@(0.0,5.5), @(4.5,5.5), @(4.6,0.8), @(4.7,5.5), @(5.4,5.5))) {
      $k = [Windows.Media.Animation.LinearDoubleKeyFrame]::new()
      $k.KeyTime = [Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds($p[0]))
      $k.Value = $p[1]
      [void]$kf.KeyFrames.Add($k)
    }
    $eye.BeginAnimation([Windows.FrameworkElement]::HeightProperty, $kf)
  }
}
Start-Blink

# ---------------------------------------------------------------- state
$script:Go        = $null
$script:GoKey     = $null
$script:GoTask    = $null
$script:GoClient  = $null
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

# ---------------------------------------------------------------- ui helpers
function Set-Online([bool]$on) {
  $script:Online = $on
  if (-not $on) {
    $StatusText.Text = 'sin conexión'
    $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0xF1, 0x5B, 0x5B))
    $ModelText.Text = 'OpenCode no responde'
    Stop-Pulse $StatusDot
    $AvatarBlob.Opacity = 0.35
  }
}
function Set-Status {
  if (-not $script:Online) { return }
  $AvatarBlob.Opacity = 1.0
  if ($script:Limited) {
    $StatusText.Text = 'límite'
    $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0xF1, 0x5B, 0x5B))
    Stop-Pulse $StatusDot
  } elseif ($script:Busy) {
    $StatusText.Text = 'trabajando'
    $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0xF5, 0xB5, 0x44))
    Start-Pulse $StatusDot 0.25
  } else {
    $StatusText.Text = 'listo'
    $StatusDot.Fill = Brush ([Windows.Media.Color]::FromRgb(0x2F, 0xC5, 0x8A))
    Stop-Pulse $StatusDot
  }
}
function Set-Meter([string]$kind, $meter) {
  $bar   = $script:Bars[$kind]
  $pctT  = $script:Pcts[$kind]
  $rstT  = $script:Resets[$kind]
  $track = $script:Tracks[$kind]
  if ($null -eq $meter) {
    $pctT.Text = '—'; $rstT.Text = ''; $bar.Width = 0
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
    return
  }
  $script:Limited = [bool]($script:Go.rolling.limited -or $script:Go.weekly.limited -or $script:Go.monthly.limited)
  Set-Meter 'rolling' $script:Go.rolling
  Set-Meter 'weekly'  $script:Go.weekly
  Set-Meter 'monthly' $script:Go.monthly

  $max = [Math]::Max([double]$script:Go.rolling.percent, [Math]::Max([double]$script:Go.weekly.percent, [double]$script:Go.monthly.percent))
  $c = Get-Accent $max
  $AvatarBlob.Fill = Brush $c
  $AvatarRing.Stroke = Brush ([Windows.Media.Color]::FromArgb(0x66, $c.R, $c.G, $c.B))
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

function Get-GoKey {
  try {
    $creds = (Invoke-OC '/api/credential' 6).data
    $c = $creds | Where-Object { $_.integrationID -eq 'opencode-go' -and $_.active -eq $true } | Select-Object -First 1
    if ($c -and $c.value -and $c.value.type -eq 'key' -and $c.value.key) { return [string]$c.value.key }
  } catch { }
  return $null
}

function Start-GoFetch {
  $script:LastGo = Get-Date
  if (-not $script:GoKey) { $script:GoKey = Get-GoKey }
  if (-not $script:GoKey) { return }

  try {
    $wc = [System.Net.WebClient]::new()
    $wc.Headers.Add('Authorization', "Bearer $($script:GoKey)")
    $wc.Headers.Add('x-opencode-session', 'ses_usage_overlay')
    $script:GoClient = $wc
    $script:GoTask = $wc.DownloadStringTaskAsync('https://opencode.ai/inference/go/v1/usage')
  } catch {
    $script:GoTask = $null
  }
}

function Check-GoTask {
  if ($null -eq $script:GoTask -or -not $script:GoTask.IsCompleted) { return }
  try {
    $json = $script:GoTask.GetAwaiter().GetResult()
    $u = ($json | ConvertFrom-Json).usage
    if ($u) { $script:Go = $u; $script:GoFails = 0 }
  } catch {
    $script:GoFails++
    if ($script:GoFails -ge 2) { $script:GoKey = $null; $script:Go = $null }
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

    $Root.ToolTip = @(
      "Modelo: $($s.model.providerID)/$($s.model.id)"
      "Entrada: $(Fmt-Tokens ([double]$t.input))"
      "Salida: $(Fmt-Tokens ([double]$t.output))"
      "Razonamiento: $(Fmt-Tokens ([double]$t.reasoning))"
      "Caché leída: $(Fmt-Tokens ([double]$t.cache.read))"
      "Caché escrita: $(Fmt-Tokens ([double]$t.cache.write))"
    ) -join [Environment]::NewLine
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
    $Footnote.Text = "$($d.steps) pasos hoy · caché $(Fmt-Tokens ([double]$t.cache.read))"
  } catch {
    $TodayTokens.Text = '—'
    $TodayCost.Text = '—'
    $Footnote.Text = 'sin datos de hoy'
  }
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
  $txt = @(
    "Sesión: $($SessionTokens.Text) ($($SessionCost.Text))",
    "Hoy: $($TodayTokens.Text) ($($TodayCost.Text))",
    "Go 5h: $($PctRolling.Text)  Semana: $($PctWeekly.Text)  Mes: $($PctMonthly.Text)"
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

    if (-not $script:Auth) { Resolve-Server }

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
        sesId = $script:CurSessionId; sesTok = [Math]::Round($script:CurSessionTokens)
        baseId = $script:TodayBaseId; baseTok = [Math]::Round($script:TodayBaseSessionTokens)
        todayBase = [Math]::Round($script:TodayBaseTokens)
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
    monthly = @{ percent = 91; limited = $true;  resetsAt = (Get-Date).AddDays(20).ToString('o') }
  }
  $ModelText.Text = 'opencode/deepseek-v4.1-flash-free'
  $SessionTokens.Text = Fmt-Tokens 1240000
  $SessionCost.Text = Fmt-Usd 0.42
  $TodayTokens.Text = Fmt-Tokens 8400000
  $TodayCost.Text = Fmt-Usd 1.87
  $Footnote.Text = '312 pasos hoy · caché 41.2 M'
  Set-Online $true
  Apply-Go
  Set-Status
} else {
  Update-Local
  Update-Today
  Start-GoFetch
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
