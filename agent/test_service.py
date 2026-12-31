"""Servizio e passaggio dall'agent di prima: file finti, nessun servizio vero viene toccato."""
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from homelhub_agent import cli, core, logfile, service

TOKEN = "vecchio-token-di-prova"
UNIT = """[Service]
User=qualcuno
WorkingDirectory={agent}
ExecStart={agent}/.venv/bin/python agent.py --host 100.64.0.9
"""
TASK = """<?xml version="1.0" encoding="UTF-16"?><Task><Settings><Enabled>{on}</Enabled></Settings>
<Triggers><LogonTrigger><Enabled>true</Enabled></LogonTrigger></Triggers>
<Actions><Exec><Command>wscript.exe</Command>
<Arguments>"C:\\Cose &amp; altro\\homeLhub\\autostart\\windows\\run-agent.vbs" 100.64.0.12</Arguments></Exec></Actions></Task>"""


class Fake(service.Linux):
    """Come quello vero, ma segna i comandi invece di darli."""
    active, refuse = "active", False

    def __init__(self, config):
        super().__init__(config)
        self.calls = []

    @property
    def _unit_file(self):
        return self.folder / "unit"

    def _ctl(self, *args):
        self.calls.append(" ".join(args))
        return mock.Mock(returncode=0, stdout="", stderr="")

    def extra(self):
        return {}

    def retire(self, old):
        if self.refuse:
            raise service.Fail("Autorizzazione non concessa")
        self.calls.append("retire")
        self.active = "inactive"


class ServiceTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.old = self.tmp / "vecchio"
        self.old.mkdir()
        (self.old / "agent_config.json").write_text(json.dumps(
            {"token": TOKEN, "name": "pc", "port": 8000, "shared_dirs": {"Foto": "/x/Foto"}, "writable_dirs": ["Foto"]}))
        (self.old / "cert.pem").write_text("certificato")
        (self.old / "key.pem").write_text("chiave")
        unit = self.tmp / "device-agent.service"
        unit.write_text(UNIT.format(agent=self.old))
        self.s = Fake(self.tmp / "nuovo/config.json")
        self.s.OLD = unit
        run = mock.patch.object(service, "_run", lambda *a, **k: mock.Mock(
            returncode=0, stdout=self.s.active if "is-active" in a else "disabled", stderr=""))
        run.start()
        self.addCleanup(run.stop)

    def test_start_stop_auto(self):
        s = self.s
        s.start()
        self.assertEqual(s.calls, ["daemon-reload", f"enable {s.unit}", f"restart {s.unit}"])
        text = s._unit_file.read_text()
        self.assertIn(f'"{s.config}" "run" "--log"', text)
        self.assertIn("WantedBy=default.target", text)
        s.calls.clear()
        s.auto(False)
        self.assertEqual(s.calls, [f"disable {s.unit}"])
        s.calls.clear()
        s.stop()
        self.assertEqual(s.calls, [f"disable {s.unit}", f"stop {s.unit}"])
        self.assertEqual((s.status()["on"], s.status()["auto"]), (False, False))
        s.calls.clear()
        s.resume()                          # era spento: resta spento
        self.assertEqual(s.calls, [])

    def test_special_characters_in_unit(self):
        s = Fake(self.tmp / 'con spazi 100% "$HOME"/config.json')
        self.assertIn('con spazi 100%% \\"$$HOME\\"/config.json"', s._unit_text())

    def test_takeover(self):
        s = self.s
        self.assertEqual(s.status()["old"], {"folder": str(self.old), "listen": "100.64.0.9", "active": True, "port": 8000})
        s.takeover()
        new = json.loads(s.config.read_text())
        self.assertEqual((new["token"], new["shared_dirs"], new["writable_dirs"]), (TOKEN, {"Foto": "/x/Foto"}, ["Foto"]))
        self.assertEqual(new["listen"], ["100.64.0.9", "127.0.0.1"])     # l'app lo raggiunge da qui
        self.assertNotIn("tls", new)                                     # chi entrava in chiaro entra ancora
        self.assertEqual((s.folder / "cert.pem").read_text(), "certificato")
        self.assertEqual(os.stat(s.config).st_mode & 0o777, 0o600)
        self.assertEqual(os.stat(s.folder / "key.pem").st_mode & 0o777, 0o600)
        self.assertEqual(os.stat(s.folder).st_mode & 0o777, 0o700)
        self.assertEqual(s.calls[0], "retire")                           # prima si libera la porta
        self.assertIsNone(s.status()["old"])
        self.assertTrue((self.old / "agent_config.json").exists())       # quello di prima resta com'era

    def test_takeover_refused_changes_nothing(self):
        self.s.refuse = True
        with self.assertRaises(service.Fail):
            self.s.takeover()
        self.assertFalse(self.s.folder.exists())
        self.assertEqual(self.s.calls, [])

    def test_takeover_keeps_previous_configuration(self):
        self.s.folder.mkdir()
        self.s.config.write_text('{"token": "di-prima-di-prima-di-prima"}')
        self.s.takeover()
        self.assertIn("di-prima", (self.s.folder / "config.json.prima").read_text())

    def test_unreadable_old_configuration(self):
        (self.old / "agent_config.json").write_text("{")
        with self.assertRaises(service.Fail):
            self.s.takeover()
        self.assertEqual(self.s.calls, [])

    def test_missing_old_configuration(self):
        (self.old / "agent_config.json").unlink()
        self.assertIsNone(self.s.status()["old"])
        with self.assertRaises(service.Fail):
            self.s.takeover()
        self.assertEqual(sorted(p.name for p in self.old.iterdir()), ["cert.pem", "key.pem"])   # non si crea nulla

    def test_windows_task(self):
        self.assertEqual(service.old_task(TASK.format(on="true")),
                         {"folder": "C:\\Cose & altro\\homeLhub\\agent", "listen": "100.64.0.12", "active": True})
        self.assertFalse(service.old_task(TASK.format(on="false"))["active"])
        self.assertIsNone(service.old_task("<Task><Arguments>altro.exe</Arguments></Task>"))

    def test_errors_reach_the_app(self):
        with mock.patch.object(service, "Linux", Fake), mock.patch("sys.stderr") as err:
            with self.assertRaises(SystemExit) as e:
                service.main(str(self.s.config), "firewall")
        self.assertEqual(e.exception.code, 1)
        self.assertIn("non adatto", "".join(c.args[0] for c in err.write.call_args_list))

    def test_supervise(self):
        with mock.patch.object(service, "supervise") as sup:
            cli.main(["--config", "x.json", "run", "--log", "--supervise"])
        self.assertEqual(sup.call_args[0][0][-4:], ["--config", "x.json", "run", "--log"])


class LogTest(unittest.TestCase):
    def test_rotation(self):
        with tempfile.TemporaryDirectory() as d, mock.patch.object(logfile, "MAX", 100):
            log = logfile.Log(os.path.join(d, "agent.log"))
            for i in range(30):
                log.write(f"riga {i:03} è\n")
            log.file.close()
            self.assertIn("riga 029", Path(d, "agent.log").read_text(encoding="utf-8"))
            self.assertLess(Path(d, "agent.log").stat().st_size, 200)
            self.assertTrue(Path(d, "agent.log.1").exists())


class PortTest(unittest.TestCase):
    def test_busy_port_has_a_fixed_message(self):
        with mock.patch.object(core, "Server", side_effect=OSError(10048, "Di norma e' consentito un solo utilizzo")):
            with self.assertRaises(SystemExit) as e:
                core._bind(None, "0.0.0.0", 8000)
        self.assertIn("la porta e' gia' occupata", str(e.exception))


if __name__ == "__main__":
    unittest.main()
