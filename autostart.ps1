#requires -Version 5.1
<#
  Alta/baja del overlay en el inicio de Windows.
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File autostart.ps1
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File autostart.ps1 -Remove
#>
param([switch]$Remove)

$ErrorActionPreference = 'Stop'
$startup = [Environment]::GetFolderPath('Startup')
$lnk = Join-Path $startup 'OpenCode Usage Overlay.lnk'
$vbs = Join-Path $PSScriptRoot 'watch-opencode.vbs'

if ($Remove) {
  if (Test-Path $lnk) { Remove-Item $lnk -Force; "Quitado: $lnk" }
  else { "No estaba instalado." }
  exit 0
}

if (-not (Test-Path $vbs)) { throw "No encuentro $vbs" }

$sh = New-Object -ComObject WScript.Shell
$sc = $sh.CreateShortcut($lnk)
$sc.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'
$sc.Arguments = '"' + $vbs + '"'
$sc.WorkingDirectory = $PSScriptRoot
$sc.Description = 'Widget de uso de OpenCode'
$sc.WindowStyle = 7
$sc.Save()
"Inicio automatico instalado: $lnk"
