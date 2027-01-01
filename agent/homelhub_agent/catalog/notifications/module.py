from homelhub_agent.core import HttpError
from homelhub_agent.i18n import t
from homelhub_agent.system import SYSTEM

if SYSTEM == "android":
    from . import android as here
else:
    from . import pc as here


def dismiss(req):
    """The ids of what was on screen arrive, even for "all": a notification that just came in stays."""
    body = req.json()
    ids = body.get("ids") if isinstance(body, dict) else None
    if not isinstance(ids, list) or not all(isinstance(i, str) for i in ids):
        raise HttpError(400, t("Invalid request"))
    here.dismiss(set(ids))
    return here.status()


def setup(ctx):
    here.setup(ctx)
    ctx.post("/dismiss", dismiss)
