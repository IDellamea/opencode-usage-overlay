' Lanza el overlay en modo "seguir a OpenCode":
' aparece cuando hay un cliente de OpenCode abierto y se oculta cuando se cierra.
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh  = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
cmd = "powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & dir & "\overlay.ps1"" -Watch"
sh.Run cmd, 0, False
