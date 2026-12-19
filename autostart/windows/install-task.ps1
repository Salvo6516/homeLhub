# Crea (o sostituisce) l'attivita' pianificata dell'agent. PowerShell come amministratore:
#   .\install-task.ps1 [-HostIp 100.x.y.z]
# Senza -HostIp prova `tailscale ip -4`.
param([string]$HostIp)
$ErrorActionPreference = "Stop"

if (-not $HostIp) {
    try { $HostIp = (& tailscale ip -4 | Select-Object -First 1).Trim() } catch { }
}
if (-not $HostIp) { throw "IP Tailscale non rilevato: usa .\install-task.ps1 -HostIp 100.x.y.z" }

$vbs = Join-Path $PSScriptRoot "run-agent.vbs"
$a = New-ScheduledTaskAction -Execute "wscript.exe" -Argument "`"$vbs`" $HostIp" -WorkingDirectory $PSScriptRoot
$t = New-ScheduledTaskTrigger -AtLogOn
$s = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
Register-ScheduledTask -TaskName "homeLhubAgent" -Action $a -Trigger $t -Settings $s -RunLevel Highest -Force
Start-ScheduledTask -TaskName "homeLhubAgent"
Write-Host "Task creato e avviato su $HostIp. Log: ..\..\agent\agent.log"
