"""The agent inside the Android app: started by AgentService.kt, in a process of its own."""
import contextlib
import io
import json
import os

from . import cli, core, logfile
from .config import Config


def run(folder, service):
    """Does not return as long as the agent is running. If it cannot start it tells the service, which closes."""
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


def manage(folder, args):
    """The commands given on PCs with  python -m homelhub_agent,  asked by the app. args is JSON; returns what they print,
    or raises an exception with the reason."""
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        try:
            cli.main(["--config", os.path.join(folder, "config.json"), *json.loads(args)])
        except SystemExit as e:
            raise RuntimeError(str(e))
    return out.getvalue()
