@echo off
rem Avvia l'agent e lo rilancia se si ferma (es. Tailscale non ancora pronto al logon).
rem Uso: run-agent.bat IP_TAILSCALE     (questo file sta in autostart\windows, l'agent in ..\..\agent)
set HOST=%~1
if "%HOST%"=="" echo Manca l'IP Tailscale: run-agent.bat 100.x.y.z & exit /b 1
cd /d "%~dp0..\..\agent"
set PY=python
if exist ".venv\Scripts\python.exe" set PY=.venv\Scripts\python.exe
:loop
echo [%date% %time%] avvio agent su %HOST% >> agent.log
%PY% agent.py --host %HOST% >> agent.log 2>&1
echo [%date% %time%] agent terminato (codice %errorlevel%), riprovo tra 5 secondi >> agent.log
ping -n 6 127.0.0.1 >nul
goto loop
