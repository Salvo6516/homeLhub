"""
I blocchi con cui un modulo descrive la sua pagina: l'app li disegna con il suo aspetto.

    from homelhub_agent import ui

Un blocco che l'app non conosce viene ignorato, quindi un modulo nuovo funziona anche con un'app vecchia.
level puo' essere "warn" (attenzione) o "bad" (critico).
"""
from .core import HttpError

MAX_BLOCKS = 300


class Problem(HttpError):
    """Da sollevare in un'azione che non riesce: l'app mostra il testo."""
    def __init__(self, text):
        super().__init__(409, str(text))


def _block(kind, **values):
    return {"type": kind, **{k: v for k, v in values.items() if v is not None}}


def title(text):
    return _block("title", text=str(text))


def text(text, mono=False):
    """mono: caratteri tutti larghi uguali, per cio' che e' incolonnato."""
    return _block("text", text=str(text), mono=mono or None)


def value(label, value, unit=None, detail=None, level=None):
    """Un numero o una parola in grande."""
    return _block("value", label=label, value=str(value), unit=unit, detail=detail, level=level)


def bar(label, percent, detail=None, level=None):
    """Una barra da 0 a 100."""
    return _block("bar", label=label, value=percent, detail=detail, level=level)


def items(items, empty=None):
    """Un elenco di item(). empty: cosa dire se e' vuoto."""
    return _block("list", items=list(items), empty=empty)


def item(title, detail=None, level=None, buttons=()):
    return _block("item", title=str(title), detail=detail, level=level, buttons=list(buttons) or None)


def button(label, action, value=None, confirm=None):
    """confirm: la domanda da fare prima. L'azione riceve anche cio' che e' scritto nei campi della pagina."""
    return _block("button", label=label, action=action, value=value, confirm=confirm)


def field(id, label, value="", hint=None, secret=False):
    """Un campo di testo. Lo legge l'azione di un pulsante, in fields[id]."""
    return _block("field", id=id, label=label, value=str(value), hint=hint, secret=secret or None)


def switch(label, action, on, detail=None):
    """L'azione riceve True o False."""
    return _block("switch", label=label, action=action, on=bool(on), detail=detail)


def choice(label, action, value, options):
    """options: un elenco di valori, o un dizionario {valore: etichetta}. L'azione riceve il valore scelto."""
    pairs = options.items() if isinstance(options, dict) else ((o, o) for o in options)
    return _block("choice", label=label, action=action, value=value, options=[{"value": v, "label": str(n)} for v, n in pairs])


# Parti piu' ricche, che l'app disegna da se' chiedendo i dati ai percorsi del modulo (README, "Creare un modulo").
def stats():
    """Le misure del dispositivo. Serve GET /stats."""
    return _block("stats")


def files():
    """Esplora file. Servono /roots, /list, /download e gli altri percorsi del modulo File."""
    return _block("files")


def media():
    """Il lettore. Servono GET /status e /art, POST /command."""
    return _block("media")


def notifications():
    """Un elenco di notifiche. Serve GET /list, e POST /dismiss se le voci hanno un id: si possono eliminare."""
    return _block("notifications")


def terminal():
    """Una riga di comando via SSH. Serve GET /ssh: dove sta il server e le sue impronte."""
    return _block("terminal")


def clean(blocks):
    """Accetta anche un blocco solo; i None si saltano, cosi' si puo' scrivere  ui.text(...) if errore else None"""
    blocks = [blocks] if isinstance(blocks, dict) else blocks or []
    return [b for b in blocks if isinstance(b, dict)][:MAX_BLOCKS]
