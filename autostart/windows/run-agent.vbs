' Lancia run-agent.bat con la finestra nascosta. Uso: wscript run-agent.vbs IP_TAILSCALE
' Il True fa restare il task "in esecuzione", cosi' si puo' fermare dal Task Scheduler.
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
host = ""
If WScript.Arguments.Count > 0 Then host = WScript.Arguments(0)
CreateObject("WScript.Shell").Run "cmd /c """"" & dir & "\run-agent.bat"" " & host & """", 0, True
