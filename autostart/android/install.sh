#!/data/data/com.termux/files/usr/bin/sh
# Installa lo script di avvio per Termux:Boot.
#   sh install.sh NOME_DISPOSITIVO IP_TAILSCALE      es.  sh install.sh mio-telefono 100.x.y.z
# La cartella dell'agent e' quella di questa repo (../../agent).
set -e
[ $# -eq 2 ] || { echo "Uso: sh install.sh NOME IP_TAILSCALE"; exit 1; }
NAME="$1"; HOST="$2"
HERE=$(cd "$(dirname "$0")" && pwd)
AGENT_DIR=$(cd "$HERE/../../agent" && pwd)
[ -f "$AGENT_DIR/agent_android.py" ] || { echo "agent_android.py non trovato in $AGENT_DIR"; exit 1; }

mkdir -p "$HOME/.termux/boot"
OUT="$HOME/.termux/boot/start-agent.sh"
sed -e "s|@AGENT_DIR@|$AGENT_DIR|g" -e "s|@HOST@|$HOST|g" -e "s|@NAME@|$NAME|g" \
    "$HERE/start-agent.sh.template" > "$OUT"
chmod +x "$OUT"
echo "Installato in $OUT"
echo "Provalo subito con: sh $OUT   poi: tail ~/agent.log"
