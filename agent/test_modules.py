"""Catalogo, moduli propri, pagine descritte e gestione a distanza: in cartelle temporanee."""
import contextlib
import io
import json
import shutil
import socket
import subprocess
import sys
import unittest
import zipfile
from pathlib import Path
from unittest import mock

import psutil

from homelhub_agent import cli, core, custom, embedded, loader, market, ui
from homelhub_agent.catalog.dashboard import nvidia
from homelhub_agent.catalog.processes import module as processes
from homelhub_agent.catalog.wake import module as wake
from homelhub_agent.config import Config
from test_core import Base

HERE = {i for i in market.ids() if not loader.unsupported(json.loads((market.CATALOG / i / "module.json").read_text()))}


class Modules(Base):
    def setUp(self):
        super().setUp()
        self.config.save()
        self.mods = self.dir / "modules"

    def make(self, id="prova", code="def setup(ctx): pass", **info):
        folder = self.dir / "src" / id
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "module.json").write_text(json.dumps({"id": id, "name": id.title(), **info}))
        (folder / "module.py").write_text(code)
        return folder

    def cli(self, *args):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            cli.main(["--config", str(self.config.path), *args])
        return out.getvalue()

    def restart(self):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            cfg = Config.load(self.config.path)
            self.agent.config, self.agent.modules = cfg, loader.load(cfg)
        self.agent._route()
        return {m.id: m for m in self.agent.modules}

    def do(self, action, value=None, id="prova", **fields):
        return self.ask("POST", f"/m/{id}/do", json.dumps({"action": action, "value": value, "fields": fields}))

    def test_example_end_to_end(self):
        self.cli("new", "prova")
        self.assertEqual(self.restart()["prova"].state, "off")      # di suo non parte
        self.assertEqual(self.ask("GET", "/m/prova/page")[0], 404)
        self.cli("enable", "prova")
        self.restart()
        info = next(m for m in self.ask("GET", "/info")[1]["modules"] if m["id"] == "prova")
        self.assertEqual((info["state"], info["page"], info["custom"]), ("on", True, True))
        page = self.ask("GET", "/m/prova/page")[1]
        self.assertEqual([b["type"] for b in page["blocks"]], ["bar", "title", "list", "field", "button"])
        code, out = self.do("add", text="latte")
        self.assertEqual((code, out["message"], out["page"]["blocks"][2]["items"][0]["title"]), (200, "Aggiunto", "latte"))
        self.assertEqual(self.do("add"), (409, {"detail": "Scrivi qualcosa"}))
        self.assertEqual(self.do("setup")[0], 404)
        self.assertEqual(self.ask("GET", "/m/prova/page", token="x" * 32)[0], 401)
        self.assertEqual(self.ask("POST", "/m/prova/do", "[1]")[0], 400)
        self.assertEqual(self.do("remove", 0)[1]["page"]["blocks"][2]["items"], [])

    def test_routes_stay_inside(self):
        self.cli("add", str(self.make(code="def setup(ctx):\n ctx.get('/info', lambda r: 1)\n ctx.get('/x', lambda r: 2)")))
        self.cli("enable", "prova")
        self.restart()
        self.assertEqual(self.ask("GET", "/info")[1]["name"], "prova")
        self.assertEqual(self.ask("GET", "/m/prova/info")[1], 1)
        self.assertEqual(self.ask("GET", "/x")[0], 404)

    def test_broken_ones_do_not_stop_the_agent(self):
        bad = {"rotto": "1/0", "esce": "raise SystemExit(3)", "manca": "import non_esiste_proprio", "vuoto": ""}
        for id, code in bad.items():
            self.cli("add", str(self.make(id, code)))
            self.cli("enable", id)
        (self.mods / "strano").mkdir()
        (self.mods / "strano/module.json").write_text("{")
        mods = self.restart()
        for id in bad:
            self.assertEqual(mods[id].state, "error", id)
        self.assertIn("non_esiste_proprio", mods["manca"].error)
        self.assertIn("module.json", mods["strano"].error)
        self.assertEqual(mods["files"].state, "on")
        with self.assertRaises(SystemExit):
            self.cli("enable", "strano")
        self.assertIn("strano", self.cli("modules"))

    def test_several_files_and_data(self):
        src = self.make(code="from . import altro\ndef setup(ctx):\n (ctx.data/'x').write_text(altro.CIAO)\n")
        (src / "altro.py").write_text("CIAO = 'ciao'")
        self.cli("add", str(src))
        self.cli("enable", "prova")
        self.assertEqual(self.restart()["prova"].error, None)
        self.assertEqual((self.dir / "modules-data/prova/x").read_text(), "ciao")
        self.assertIn("aggiornato", self.cli("add", str(src)))
        self.assertIn("prova", Config.load(self.config.path)["modules"])        # acceso resta acceso
        self.cli("remove", "prova")
        self.assertFalse((self.mods / "prova").exists())
        self.assertTrue((self.dir / "modules-data/prova/x").exists())
        self.assertNotIn("prova", Config.load(self.config.path)["modules"])

    def test_zip(self):
        file = self.dir / "m.zip"
        with zipfile.ZipFile(file, "w") as z:
            z.writestr("cartella/module.json", json.dumps({"id": "prova", "name": "P"}))
            z.writestr("cartella/module.py", "def setup(ctx): pass")
            z.writestr("../fuori.txt", "x")
        self.cli("add", str(file))
        self.assertEqual(sorted(p.name for p in self.mods.iterdir()), ["dashboard", "files", "media", "notifications", "prova"])
        self.assertFalse((self.dir / "fuori.txt").exists() or (self.dir.parent / "fuori.txt").exists())
        with mock.patch.object(custom, "MAX_SIZE", 3), self.assertRaises(SystemExit):
            self.cli("add", str(file))

    def test_refused(self):
        plain = self.dir / "a/uno.txt"
        for source in (self.make("files"), self.make("Maiuscolo"), self.make("../x"), self.dir / "manca", self.dir / "a", plain):
            with self.assertRaises(SystemExit, msg=str(source)):
                self.cli("add", str(source))
        for args in (("remove", "boh"), ("remove", "../a"), ("new", "media"), ("new", "a b"), ("install", "boh"), ("install", "files"), ("setup", "boh")):
            with self.assertRaises(SystemExit, msg=str(args)):
                self.cli(*args)
        self.assertTrue((self.dir / "a/uno.txt").exists())
        self.assertEqual(len(list(self.mods.glob("*"))), 4)

    # ------------------------------------------------------------ catalogo
    def test_the_catalog_is_sound(self):
        for i in market.ids():
            m = loader.Module(market.CATALOG / i, installed=False)
            self.assertFalse(m.broken, m.error)
            d = m.describe()
            self.assertTrue(all(d[k] for k in ("version", "description", "details", "category", "author", "can", "systems")), i)
        for p in market.profiles().values():
            self.assertLessEqual(set(p["modules"]), set(market.ids()))

    def test_from_the_version_before(self):
        """Accesi o spenti com'erano; senza una scelta, tutti e quattro."""
        mods = self.restart()
        self.assertEqual({i: mods[i].state for i in market.BEFORE}, {"dashboard": "off", "files": "on", "media": "off", "notifications": "off"})
        self.assertFalse(any(m.custom for m in mods.values()))
        cfg = Config.load(self.config.path)
        self.assertEqual((cfg["format"], cfg["modules"], cfg["token"]), (2, ["files"], self.config["token"]))
        del cfg["modules"], cfg["format"]
        cfg.save()
        self.restart()
        self.assertEqual(sorted(Config.load(self.config.path)["modules"]), market.BEFORE)

    def test_services_added_by_hand_is_recognised(self):
        place = self.mods / "services"
        market.place(market.CATALOG / "services", self.config, mark=False)
        cfg = Config.load(self.config.path)
        del cfg["format"]
        cfg["modules"] = ["files", "services"]
        cfg.save()
        (self.dir / "modules-data/services").mkdir(parents=True)
        (self.dir / "modules-data/services/services.json").write_text('[["system", "nginx.service"]]')
        self.assertTrue(loader.Module(place).custom)
        with mock.patch.dict(market.ADOPT, services=loader.digest(place)):
            self.assertFalse(self.restart()["services"].custom)
        self.assertTrue((self.dir / "modules-data/services/services.json").exists())

    def test_first_time_without_a_choice(self):
        cfg = Config.load(self.dir / "nuova/config.json")
        with contextlib.redirect_stdout(io.StringIO()):
            loader.load(cfg)
        self.assertEqual(cfg["modules"], [i for i in market.profiles()["pc"]["modules"] if i in HERE])
        self.assertEqual(Config.load(cfg.path)["modules"], cfg["modules"])

    def test_setup(self):
        conf = ["--config", str(self.dir / "altra/config.json")]
        with contextlib.redirect_stdout(io.StringIO()):
            cli.main([*conf, "setup", "server", "files", "wake"])
        cfg = Config.load(conf[1])
        self.assertEqual((cfg["profile"], cfg["modules"]), ("server", ["files", "wake"]))
        out = json.loads(embedded.manage(self.dir / "altra", '["modules", "--json"]'))
        self.assertEqual([m["id"] for m in out["modules"] if m["installed"]], ["files", "wake"])
        self.assertEqual({m["id"] for m in out["modules"]}, set(market.ids()))
        self.assertEqual(out["profile"], "server")
        with self.assertRaisesRegex(RuntimeError, "boh"):
            embedded.manage(self.dir / "altra", '["install", "boh"]')

    def test_updates_follow_the_agent(self):
        new = self.dir / "catalog"
        shutil.copytree(market.CATALOG, new)
        for i in ("files", "media"):
            with open(new / i / "module.py", "a") as f:
                f.write("\nNEW = 1\n")
        with open(self.mods / "media/module.py", "a") as f:
            f.write("\n# mio\n")
        with mock.patch.object(market, "CATALOG", new):
            mods = self.restart()
        self.assertIn("NEW", (self.mods / "files/module.py").read_text())
        self.assertNotIn("NEW", (self.mods / "media/module.py").read_text())
        self.assertEqual((mods["files"].custom, mods["files"].state, mods["media"].custom), (False, "on", True))

    def test_cannot_pass_for_the_catalog(self):
        """Uno zip con dentro l'impronta giusta resta un modulo di altri."""
        src = self.make()
        (src / loader.MARK).write_text(loader.digest(src))
        self.cli("add", str(src))
        self.assertTrue(self.restart()["prova"].custom)

    def test_unsupported(self):
        for info, why in (({"systems": ["android"]}, "Android"), ({"needs": [{"program": "non-esiste", "name": "Cosa"}]}, "Serve Cosa"),
                          ({"needs": [{"library": "non_esiste"}]}, "non_esiste")):
            self.cli("add", str(self.make(code="1/0", **info)))         # il codice non viene eseguito per saperlo
            self.cli_fails("enable", "prova")
            cfg = Config.load(self.config.path)
            cfg["modules"] = ["files", "prova"]
            cfg.save()
            m = self.restart()["prova"]
            self.assertEqual(m.state, "unsupported")
            self.assertIn(why, m.why)
        self.cli_fails("add", str(self.make(needs=["psutil"])))

    def cli_fails(self, *args):
        with self.assertRaises(SystemExit, msg=str(args)):
            self.cli(*args)

    # ------------------------------------------------------------ a distanza
    def manage(self, id, action, **more):
        return self.ask("POST", "/modules", json.dumps({"id": id, "action": action, **more}))

    def test_switch_from_the_app(self):
        self.cli("new", "prova")
        self.restart()
        self.agent.config["port"] = 1                       # valore di questo solo avvio: non va salvato
        code, out = self.manage("files", "off")
        state = {m["id"]: m["state"] for m in out["modules"]}
        self.assertEqual((code, state["files"]), (200, "off"))
        self.assertEqual(self.ask("GET", "/m/files/roots")[0], 404)
        self.assertEqual(Config.load(self.config.path)["modules"], [])
        self.assertEqual(self.manage("files", "on")[0], 200)
        self.assertEqual(self.ask("GET", "/m/files/roots")[0], 200)
        saved = Config.load(self.config.path)
        self.assertEqual((saved["modules"], saved.port), (["files"], 8000))
        self.assertEqual(self.manage("prova", "on")[0], 403)        # codice di altri: solo dal dispositivo
        self.assertEqual(self.manage("prova", "uninstall")[0], 403)
        for id, action, code in (("boh", "on", 404), ("boh", "install", 404), ("../x", "install", 404), ("files", "x", 400), (1, "on", 400)):
            self.assertEqual(self.manage(id, action)[0], code, (id, action))
        self.assertEqual(self.ask("POST", "/modules", "[]")[0], 400)

    def test_install_from_the_app(self):
        self.assertEqual(self.manage("wake", "install")[0], 403)
        self.assertEqual(self.manage("files", "uninstall")[0], 403)
        self.assertFalse((self.mods / "wake").exists())
        self.cli("config", "remote-install", "on")
        self.restart()
        code, out = self.manage("wake", "install")
        row = next(m for m in out["modules"] if m["id"] == "wake")
        self.assertEqual((code, row["state"], row["installed"], row["page"]), (200, "on", True, True))
        self.assertEqual(self.ask("GET", "/m/wake/page")[0], 200)
        self.assertEqual(self.manage("wake", "install")[0], 409)
        self.assertEqual(self.do("add", id="wake", name="pc", mac="aa-bb-cc-dd-ee-0f")[0], 200)
        ours = next(m for m in self.agent.modules if m.id == "wake")
        row = next(m for m in self.manage("wake", "uninstall")[1]["modules"] if m["id"] == "wake")
        self.assertEqual((row["installed"], row["data"]), (False, True))
        self.assertEqual(self.ask("GET", "/m/wake/page")[0], 404)
        self.assertNotIn("wake", Config.load(self.config.path)["modules"])
        self.manage("wake", "install")
        self.assertIs(next(m for m in self.agent.modules if m.id == "wake"), ours)      # non avviato due volte
        self.assertEqual(self.ask("GET", "/m/wake/page")[1]["blocks"][0]["items"][0]["title"], "pc")
        self.manage("wake", "uninstall", data=True)
        self.assertFalse((self.dir / "modules-data/wake").exists())
        self.assertEqual(self.manage("files", "uninstall")[0], 200)
        self.assertTrue((self.dir / "a/uno.txt").exists())
        self.assertNotIn("files", self.restart())                   # resta tolto

    def test_fixed_pages_travel_with_info(self):
        self.restart()
        row = next(m for m in self.ask("GET", "/info")[1]["modules"] if m["id"] == "files")
        self.assertEqual((row["page"], row["provides"]), ([{"type": "files"}], ["files"]))
        self.assertEqual(self.ask("GET", "/m/files/page")[1]["blocks"], [{"type": "files"}])
        self.assertEqual(self.ask("GET", "/files/roots")[0], 404)

    @unittest.skipUnless("services" in HERE, "systemd")
    def test_services(self):
        """Il modulo del catalogo, con un systemd finto."""
        self.cli("install", "services")
        self.assertEqual(self.restart()["services"].state, "on")
        module, calls = sys.modules["homelhub_module_services"], []

        def ctl(scope, *args, **k):
            calls.append((scope, *args))
            if args[0] == "show":
                names = args[args.index("--") + 1:]
                out = "\n\n".join(f"Id={n}\nLoadState={'loaded' if 'nginx' in n else 'not-found'}\nActiveState=active\nDescription=Web" for n in names)
                return mock.Mock(stdout=out, returncode=0)
            return mock.Mock(returncode=1, stderr="Failed: Interactive authentication required.\n")
        with mock.patch.object(module, "ctl", ctl):
            do = lambda a, v=None, **f: self.do(a, v, "services", **f)     # noqa: E731
            self.assertEqual(do("add", "system", name="manca")[0], 409)
            self.assertEqual(do("add", "system", name="--help")[0], 409)
            row = do("add", "system", name="nginx")[1]["page"]["blocks"][0]["items"][0]
            self.assertEqual((row["title"], row["detail"]), ("nginx", "attivo · Web"))
            self.assertIn("permesso", do("restart", ["system", "nginx.service"])[1]["detail"])
            calls.clear()
            self.assertEqual(do("stop", ["system", "sshd.service"])[0], 409)        # non e' nell'elenco
            self.assertEqual([c for c in calls if "stop" in c], [])
            self.assertEqual(do("forget", ["system", "nginx.service"])[1]["page"]["blocks"][0]["items"], [])


class Blocks(unittest.TestCase):
    def test_clean(self):
        self.assertEqual(ui.clean(None), [])
        self.assertEqual(ui.clean([None, "x", ui.text("a")]), [{"type": "text", "text": "a"}])
        self.assertEqual(ui.clean(ui.title("a"))[0]["type"], "title")
        self.assertEqual(len(ui.clean([ui.text("a")] * 999)), ui.MAX_BLOCKS)
        self.assertEqual(ui.choice("x", "a", 1, {1: "uno"})["options"], [{"value": 1, "label": "uno"}])


class Wake(unittest.TestCase):
    def test_address(self):
        self.assertEqual({wake.clean(x) for x in ("aabbccddeeff", "AA-BB-CC-DD-EE-FF", " aa:bb:cc:dd:ee:ff ", "aabb.ccdd.eeff")},
                         {"AA:BB:CC:DD:EE:FF"})
        self.assertEqual([wake.clean(x) for x in ("", "aabbccddee", "gg:bb:cc:dd:ee:ff")], [None] * 3)

    def test_packet(self):
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.bind(("127.0.0.1", 0))
            s.settimeout(5)
            with mock.patch.multiple(wake, PORT=s.getsockname()[1], broadcasts=lambda: {"127.0.0.1"}):
                wake.send("AA:BB:CC:DD:EE:0F")
            self.assertEqual(s.recv(200), b"\xff" * 6 + bytes.fromhex("aabbccddee0f") * 16)
        self.assertIn("255.255.255.255", wake.broadcasts())

    def test_only_known_ones(self):
        with mock.patch.object(wake, "load", return_value=[]), mock.patch.object(wake, "send") as send:
            self.assertRaises(ui.Problem, wake.wake, "AA:BB:CC:DD:EE:FF", {})
            send.assert_not_called()


class Processes(unittest.TestCase):
    def setUp(self):
        self.p = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"])
        self.addCleanup(self.p.wait)
        self.addCleanup(self.p.kill)
        self.born = psutil.Process(self.p.pid).create_time()

    def test_page(self):
        sort, items = processes.page()
        self.assertEqual(sort["type"], "choice")
        self.assertTrue(0 < len(items["items"]) <= processes.SHOWN)
        self.assertIn("% CPU", items["items"][0]["detail"])

    def test_close(self):
        self.assertIn("chiuso", processes.close([self.p.pid, self.born], {}))
        self.assertIsNotNone(self.p.wait(5))

    def test_refused(self):
        me = psutil.Process()
        with mock.patch.object(processes, "ME", "un altro"):
            self.assertRaises(ui.Problem, processes.close, [self.p.pid, self.born], {})
        for value in ([self.p.pid, self.born - 50], [me.pid, me.create_time()], None, [], ["x", 1], [1, psutil.Process(1).create_time()]):
            with self.assertRaises(ui.Problem, msg=str(value)):
                processes.close(value, {})
        self.assertIsNone(self.p.poll())


class Nvidia(unittest.TestCase):
    def test_without_a_driver(self):
        with mock.patch.multiple(nvidia, _lib=None, _tried=None, _open=mock.Mock(side_effect=OSError)) as _:
            self.assertEqual((nvidia.gpus(), nvidia.gpus()), ([], []))
            self.assertEqual(nvidia._open.call_count, 1)        # non si riprova a ogni lettura

    def test_a_card_that_tells_little(self):
        lib = mock.Mock()
        lib.nvmlInit_v2.return_value = lib.nvmlDeviceGetHandleByIndex_v2.return_value = 0
        for name in ("GetName", "GetUtilizationRates", "GetMemoryInfo", "GetTemperature", "GetPowerUsage"):
            getattr(lib, "nvmlDevice" + name).return_value = 3      # non supportato

        def count(p):
            p._obj.value = 1
            return 0
        lib.nvmlDeviceGetCount_v2.side_effect = count
        with mock.patch.multiple(nvidia, _lib=None, _tried=None, _open=lambda: lib):
            g, = nvidia.gpus()
        self.assertEqual((g["name"], g["usage_percent"], g["vram_usage_percent"]), ("GPU NVIDIA", None, None))


del Base        # importata: i suoi test girano gia' in test_core
if __name__ == "__main__":
    unittest.main()
