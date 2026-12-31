"""I vecchi nomi (agent.py, agent_android.py, qr.py) usati dagli avvii automatici gia' installati.

Avviano l'agent nuovo con la configurazione di sempre, agent_config.json in questa cartella.
"""
import sys
from pathlib import Path

from homelhub_agent.cli import main

CONFIG = Path(__file__).with_name("agent_config.json")


def start(command):
    main(["--config", str(CONFIG), command, *sys.argv[1:]])
