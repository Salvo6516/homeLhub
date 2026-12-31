"""L'agent dentro l'app Android: lo avvia AgentService.kt, in un processo a parte."""
import os
import sys
import time

from . import cli, core
from .config import Config

MAX_LOG = 200_000


class _Log:
    def __init__(self, path):
        self.path = path
        self.file = open(path, "a", encoding="utf-8", errors="replace")

    def write(self, text):
        if self.file.tell() > MAX_LOG:
            self.file.close()
            os.replace(self.path, f"{self.path}.1")
            self.file = open(self.path, "w", encoding="utf-8", errors="replace")
        self.file.write(text)
        self.file.flush()
        return len(text)

    def flush(self):
        self.file.flush()


def run(folder, service):
    """Non ritorna finche' l'agent e' attivo. Se non puo' partire lo dice al servizio, che si chiude."""
    failed = service.failed
    sys.stdout = sys.stderr = _Log(os.path.join(folder, "agent.log"))
    print(f"--- {time.strftime('%F %T')}")
    core.fatal = failed
    try:
        cli.run(Config.load(os.path.join(folder, "config.json")))
    except SystemExit as e:
        print(e)
        failed(str(e))
    except Exception as e:
        print(f"{type(e).__name__}: {e}")
        failed(f"{type(e).__name__}: {e}")
