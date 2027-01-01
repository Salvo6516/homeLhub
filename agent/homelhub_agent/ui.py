"""
The blocks a module describes its page with: the app draws them with its own look.

    from homelhub_agent import ui

A block the app does not know is ignored, so a new module works with an old app too.
level can be "warn" or "bad".
"""
from .core import HttpError

MAX_BLOCKS = 300


class Problem(HttpError):
    """To raise in an action that fails: the app shows the text."""
    def __init__(self, text):
        super().__init__(409, str(text))


def _block(kind, **values):
    return {"type": kind, **{k: v for k, v in values.items() if v is not None}}


def title(text):
    return _block("title", text=str(text))


def text(text, mono=False):
    """mono: characters all of the same width, for what is in columns."""
    return _block("text", text=str(text), mono=mono or None)


def value(label, value, unit=None, detail=None, level=None):
    """A number or a word in large type."""
    return _block("value", label=label, value=str(value), unit=unit, detail=detail, level=level)


def bar(label, percent, detail=None, level=None):
    """A bar from 0 to 100."""
    return _block("bar", label=label, value=percent, detail=detail, level=level)


def items(items, empty=None):
    """A list of item(). empty: what to say if it is empty."""
    return _block("list", items=list(items), empty=empty)


def item(title, detail=None, level=None, buttons=()):
    return _block("item", title=str(title), detail=detail, level=level, buttons=list(buttons) or None)


def button(label, action, value=None, confirm=None):
    """confirm: the question to ask first. The action also receives what is typed in the fields of the page."""
    return _block("button", label=label, action=action, value=value, confirm=confirm)


def field(id, label, value="", hint=None, secret=False):
    """A text field. Read by the action of a button, in fields[id]."""
    return _block("field", id=id, label=label, value=str(value), hint=hint, secret=secret or None)


def switch(label, action, on, detail=None):
    """The action receives True or False."""
    return _block("switch", label=label, action=action, on=bool(on), detail=detail)


def choice(label, action, value, options):
    """options: a list of values, or a dictionary {value: label}. The action receives the chosen value."""
    pairs = options.items() if isinstance(options, dict) else ((o, o) for o in options)
    return _block("choice", label=label, action=action, value=value, options=[{"value": v, "label": str(n)} for v, n in pairs])


# Richer parts, which the app draws by itself asking the paths of the module for the data (README, "Creating a
# module").
def stats():
    """The measures of the device. Needs GET /stats."""
    return _block("stats")


def files():
    """File manager. Needs /roots, /list, /download and the other paths of the File module."""
    return _block("files")


def media():
    """The player. Needs GET /status and /art, POST /command."""
    return _block("media")


def notifications():
    """A list of notifications. Needs GET /list, and POST /dismiss if the entries have an id: they can be deleted."""
    return _block("notifications")


def terminal():
    """A command line over SSH. Needs GET /ssh: where the server is and its fingerprints."""
    return _block("terminal")


def clean(blocks):
    """Accepts a single block too; None is skipped, so one can write  ui.text(...) if error else None"""
    blocks = [blocks] if isinstance(blocks, dict) else blocks or []
    return [b for b in blocks if isinstance(b, dict)][:MAX_BLOCKS]
