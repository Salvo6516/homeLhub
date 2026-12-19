#!/bin/sh
# Genera e abilita il servizio systemd dell'agent per questa macchina.
#   sh install.sh [IP_TAILSCALE]
# Senza argomento usa l'IP di `tailscale ip -4`. L'utente del servizio e' quello che lancia lo script.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
AGENT_DIR=$(cd "$HERE/../../agent" && pwd)
RUN_USER=${SUDO_USER:-$(id -un)}
HOST=${1:-$(tailscale ip -4 2>/dev/null | head -n1)}

[ -n "$HOST" ] || { echo "IP Tailscale non rilevato: passalo come argomento (sh install.sh 100.x.y.z)"; exit 1; }
[ -x "$AGENT_DIR/.venv/bin/python" ] || { echo "Manca il venv: crealo in $AGENT_DIR/.venv (python -m venv .venv && .venv/bin/pip install -r requirements.txt)"; exit 1; }

TMP=$(mktemp)
sed -e "s|@USER@|$RUN_USER|g" -e "s|@AGENT_DIR@|$AGENT_DIR|g" -e "s|@HOST@|$HOST|g" \
    "$HERE/device-agent.service.template" > "$TMP"
echo "--- servizio generato ---"; cat "$TMP"; echo "-------------------------"

sudo install -m 644 "$TMP" /etc/systemd/system/device-agent.service
rm -f "$TMP"
sudo systemctl daemon-reload
sudo systemctl enable --now device-agent
systemctl status device-agent --no-pager || true
