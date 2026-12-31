"""L'agent dentro l'app Android: lo avvia AgentService.kt, in un processo a parte."""
import os

from . import cli, core, logfile
from .config import Config


def run(folder, service):
    """Non ritorna finche' l'agent e' attivo. Se non puo' partire lo dice al servizio, che si chiude."""
    failed = service.failed
    logfile.redirect(folder)
    core.fatal = failed
    try:
        cli.run(Config.load(os.path.join(folder, "config.json")))
    except SystemExit as e:
        print(e)
        failed(str(e))
    except Exception as e:
        print(f"{type(e).__name__}: {e}")
        failed(f"{type(e).__name__}: {e}")
