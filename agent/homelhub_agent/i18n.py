"""The language of the texts. The code contains the English ones, lang_it.py the translations. The log is always in English.

Every request can have its own (Accept-Language): two phones in different languages each see theirs.
"""
import contextvars
import os

from .lang_it import ITALIAN

LANGUAGES = {"en": {}, "it": ITALIAN}
_request = contextvars.ContextVar("language", default=None)
_default = "en"


def language():
    """en or it: a module of one's own can use it to choose its texts."""
    return _request.get() or _default


def _known(tag):
    """it from "it", "it-IT,it;q=0.9" or "it_IT.UTF-8"; None if it is not one of ours."""
    tag = (tag or "").strip()[:2].lower()
    return tag if tag in LANGUAGES else None


def for_request(header):
    """The language of this request, which has a thread of its own."""
    _request.set(_known(header))


def use(tag):
    """The language of this program: what was asked for, or the one of the terminal if tag is None."""
    global _default
    if tag is None:
        tag = next((v for v in map(os.environ.get, ("LC_ALL", "LC_MESSAGES", "LANG")) if v), "")
    _default = _known(tag) or "en"


class Text(str):
    """A translated text that remembers where it comes from: those kept aside are translated again when shown."""
    source = None


def t(text, **values):
    """text in the current language, with the {names} replaced. What it receives is never read as a template."""
    out = LANGUAGES[language()].get(text, text)
    if values:
        parts = out.split("{")
        for i, p in enumerate(parts[1:], 1):
            name, closed, rest = p.partition("}")
            parts[i] = f"{again(values[name])}{rest}" if closed and name in values else "{" + p
        out = "".join(parts)
    out = Text(out)
    out.source = text, values
    return out


def again(text):
    """In the current language, if it comes from t(). Of an exception, its text."""
    if isinstance(text, Exception):
        text = text.args[0] if len(text.args) == 1 and isinstance(text.args[0], Text) else str(text)
    return t(text.source[0], **text.source[1]) if isinstance(text, Text) and text.source else text


def local(info, key):
    """An entry of module.json, or of a profile, in the current language if "translations" has it."""
    translations = info.get("translations")
    mine = translations.get(language()) if isinstance(translations, dict) else None
    found = mine.get(key) if isinstance(mine, dict) else None
    return found if found and isinstance(found, type(info.get(key, found))) else info.get(key)
