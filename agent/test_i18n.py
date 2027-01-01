"""The Italian translations, and who decides the language: the request, the command line, or the terminal."""
import ast
import contextlib
import io
import json
import re
import tempfile
import threading
import unittest
import urllib.request
from pathlib import Path
from unittest import mock

from homelhub_agent import cli, core, custom, i18n, loader, market
from homelhub_agent.config import Config
from homelhub_agent.i18n import again, for_request, local, t, use
from homelhub_agent.lang_it import ITALIAN

AGENT = Path(loader.__file__).parent
TOKEN = "t" * 32


def sources():
    for f in AGENT.rglob("*.py"):
        if f.name not in ("lang_it.py", "i18n.py"):
            yield f, ast.parse(f.read_text(encoding="utf-8"))


class Translations(unittest.TestCase):
    def test_none_is_missing(self):
        missing = set()
        for f, tree in sources():
            for n in ast.walk(tree):
                if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id == "t":
                    a = n.args[0]       # t("text"), or t("one" if condition else "other")
                    for c in (a.body, a.orelse) if isinstance(a, ast.IfExp) else (a,):
                        if isinstance(c, ast.Constant) and c.value not in ITALIAN:
                            missing.add((f.name, c.value))
        self.assertEqual(missing, set())
        self.assertIn(custom.WARNING, ITALIAN)

    def test_none_is_left_over(self):
        used = {n.value for _, tree in sources() for n in ast.walk(tree) if isinstance(n, ast.Constant) and isinstance(n.value, str)}
        self.assertEqual([k for k in ITALIAN if k not in used], [])

    def test_same_values(self):
        def values(s):
            return set(re.findall(r"\{(\w+)\}", s))
        self.assertEqual([k for k, v in ITALIAN.items() if values(k) != values(v)], [])

    def test_module_json(self):
        for f in market.CATALOG.glob("*/module.json"):
            info = json.loads(f.read_text(encoding="utf-8"))
            mine = info["translations"]["it"]
            self.assertEqual(set(mine), {"name", "category", "description", "details", "can"}, f)
            self.assertEqual(len(mine["can"]), len(info["can"]), f)
        self.addCleanup(use, "en")
        use("it")
        self.assertEqual(market.profiles()["phone"]["name"], "Telefono")


class Language(unittest.TestCase):
    def tearDown(self):
        for_request(None)
        use("en")

    def test_text(self):
        use("it")
        self.assertEqual(t("Remove {name}?", name="{x} {name}"), "Togliere {x} {name}?")      # the values are not read again
        kept = t("Failed. {e}", e=t("Unknown module"))
        use("en")
        self.assertEqual((kept, again(kept)), ("Non riuscito. Modulo sconosciuto", "Failed. Unknown module"))
        self.assertEqual(again(loader.Bad(t("Unknown module"))), "Unknown module")
        self.assertEqual((again("as it is"), again(None), again(OSError(2, "no"))), ("as it is", None, "[Errno 2] no"))

    def test_who_decides(self):
        for header, expected in (("it", "it"), ("it-IT,it;q=0.9", "it"), ("fr", "en"), ("", "en"), (None, "en")):
            for_request(header)
            self.assertEqual(i18n.language(), expected, header)
        for_request(None)
        for env, expected in (({"LANG": "it_IT.UTF-8"}, "it"), ({"LANG": "it_IT.UTF-8", "LC_ALL": "C"}, "en"), ({}, "en")):
            with mock.patch.dict("os.environ", env, clear=True):
                use(None)
                self.assertEqual(i18n.language(), expected, env)

    def test_old_and_odd_modules(self):
        old = {"name": "Mio", "can": ["Cose"]}
        odd = [{"name": "A", "translations": x} for x in (3, {"it": 3}, {"it": {"name": 3}}, {"it": {}})]
        use("it")
        self.assertEqual((local(old, "name"), local(old, "can"), local(old, "author")), ("Mio", ["Cose"], None))
        self.assertEqual([local(x, "name") for x in odd], ["A"] * 4)
        self.assertEqual(local({"name": "A", "translations": {"it": {"name": "B"}}}, "name"), "B")

    def test_command_line(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.dict("os.environ", {"LANG": "it_IT.UTF-8"}):
            config = ["--config", f"{tmp}/config.json"]

            def out(*args):
                text = io.StringIO()
                with contextlib.redirect_stdout(text), contextlib.suppress(SystemExit):
                    cli.main([*config, *args])
                return text.getvalue()
            self.assertIn("Nome:", out("config"))
            self.assertIn("Name:", out("--lang", "en", "config"))
            self.assertIn("installa un modulo", out("--help"))
            self.assertIn("installs a module", out("--lang", "en", "--help"))
            out("new", "mine")
            self.assertIn('"Aggiungi"', (Path(tmp) / "modules/mine/module.py").read_text(encoding="utf-8"))

    def test_two_requests_together(self):
        with tempfile.TemporaryDirectory() as tmp:
            config = Config(Path(tmp) / "config.json", {
                "token": TOKEN, "listen": ["127.0.0.1"], "port": 0, "tls": "off", "shared_dirs": {}, "modules": ["media"]})
            config.save()
            with contextlib.redirect_stdout(io.StringIO()):
                agent = core.Agent(config, loader.load(config))
            agent.modules[0].state, agent.modules[0].error = "error", t("Unknown module")       # written before anyone asks
            server = core.Server(agent, "127.0.0.1", 0)
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.addCleanup(server.server_close)
            self.addCleanup(server.shutdown)
            seen = {}

            def ask(lang):
                for _ in range(20):
                    r = urllib.request.Request(f"http://127.0.0.1:{server.server_address[1]}/modules",
                                               headers={"Authorization": f"Bearer {TOKEN}", "Accept-Language": lang})
                    with urllib.request.urlopen(r, timeout=5) as answer:
                        d = json.load(answer)
                    files = next(m for m in d["modules"] if m["id"] == "files")
                    seen.setdefault(lang, set()).add((files["name"], agent_error(d)))

            def agent_error(d):
                return next(m["error"] for m in d["modules"] if m["error"])
            both = [threading.Thread(target=ask, args=(lang,)) for lang in ("en", "it")]
            for x in both:
                x.start()
            for x in both:
                x.join()
            self.assertEqual(seen, {"en": {("Files", "Unknown module")}, "it": {("File", "Modulo sconosciuto")}})

    def test_the_app_recognises_the_log(self):
        """Why the agent does not start: the app and the menu look for these phrases in the log."""
        root = Path(__file__).resolve().parent
        sources = [(root / x).read_text(encoding="utf-8") for x in
                   ("homelhub_agent/core.py", "homelhub_agent/tui.py", "../app/lib/local_agent.dart")]
        for phrase in ("Cannot listen", "Encrypted connection not", "Listening on"):
            for code in sources:
                self.assertIn(phrase, code)
        for code in (sources[0], sources[2]):
            self.assertIn("already in use", code)


if __name__ == "__main__":
    unittest.main()
