# Avvio automatico degli agent

**Non serve più.** L'avvio automatico si imposta dall'app (**Questo dispositivo**) o, sui server, dal menu di `homelhub-agent`: vedi [`docs/Installare_agent.md`](../docs/Installare_agent.md). Questi script restano solo finché qualche dispositivo li usa ancora.

Gli script non contengono utenti, percorsi o IP: si passano all'installazione.
Ogni agent ascolta solo sull'IP Tailscale indicato (`--host`) e riprova da solo se Tailscale non è ancora pronto.

| Sistema | Cartella | Meccanismo |
|---|---|---|
| Linux | `linux/` | servizio systemd generato da un template |
| Windows | `windows/` | attività pianificata + VBS (finestra nascosta) + loop di riprovo |
| Android | `android/` | Termux:Boot, script generato da un template |

Prerequisito comune: dipendenze installate (`pip install -r agent/requirements.txt`; su Android solo Python e, per la batteria, Termux:API).

## Linux
Serve il venv in `agent/.venv`. Dalla cartella `autostart/linux`, come utente normale (usa `sudo` da solo):
```
sh install.sh                 # IP preso da `tailscale ip -4`
sh install.sh 100.x.y.z       # oppure indicato a mano
```
Il servizio gira con l'utente che lancia lo script. Log: `journalctl -u device-agent -b`.

## Windows
PowerShell come amministratore, da `autostart\windows`:
```
.\install-task.ps1                    # IP preso da `tailscale ip -4`
.\install-task.ps1 -HostIp 100.x.y.z  # oppure indicato a mano
```
Usa `agent\.venv\Scripts\python.exe` se esiste, altrimenti `python` dal PATH. Log: `agent\agent.log` (cresce senza limite: svuotalo ogni tanto con l'agent fermo).
Fermare: `Stop-ScheduledTask -TaskName homeLhubAgent`, poi controlla `Get-Process python`.
La temperatura CPU su Windows richiede LibreHardwareMonitor avviato a parte, come amministratore, con il Remote Web Server attivo.

## Android
Termux e Termux:Boot (stessa fonte, es. GitHub), Termux:Boot aperto almeno una volta, ottimizzazione batteria disattivata. Da Termux, nella repo:
```
sh autostart/android/install.sh NOME 100.x.y.z
```
Su Android non c'è `tailscale ip`, quindi l'IP va passato. Log: `~/agent.log`. Dopo un riavvio il telefono esegue gli script solo dopo il primo sblocco.

## Note
`.gitattributes` mantiene gli a-capo giusti (LF per `.sh` e template, CRLF per `.bat`, `.vbs`, `.ps1`).
