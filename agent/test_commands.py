"""Comandi, impostazioni solo dal dispositivo, Terminale. Il sistema e' finto: nessun test puo' spegnere il computer."""
import contextlib
import io
import json
import os
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from homelhub_agent import cli, loader, ui
from homelhub_agent.catalog.commands import module as commands
from homelhub_agent.catalog.terminal import module as terminal
from homelhub_agent.config import Config
from test_core import Base


def page_of(out):
    return out["page"]["blocks"]


class FakeSystem:
    """Al posto di systemctl, loginctl e busctl."""
    def __init__(self, can="yes"):
        self.can, self.calls, self.fail = can, [], ""

    def __call__(self, *args, timeout=5):
        if args[0] == "busctl":
            return mock.Mock(returncode=0, stdout=f's "{self.can}"\n', stderr="")
        if args[:2] == ("loginctl", "show-user"):
            return mock.Mock(returncode=0, stdout="3\n", stderr="")
        self.calls.append(args)
        return mock.Mock(returncode=1 if self.fail else 0, stdout="", stderr=self.fail)


@unittest.skipIf(sys.platform == "win32", "comandi di sh")
class Commands(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.sys = FakeSystem()
        p = mock.patch.multiple(commands, FILE=Path(tmp.name) / "commands.json", quiet=self.sys, runs={}, _last=None, _can=(-1e9, {}))
        p.start()
        self.addCleanup(p.stop)
        self.addCleanup(lambda: [r.stop() for r in commands.runs.values() if r.active])

    def add(self, run, name="Prova"):
        commands.add(None, {"name": name, "run": run})
        return commands.load()[-1]["id"]

    def wait(self, id):
        until = time.monotonic() + 8
        while commands.runs[id].active and time.monotonic() < until:
            time.sleep(.02)
        self.assertFalse(commands.runs[id].active)
        return commands.runs[id]

    def test_power(self):
        labels = [b["label"] for b in commands.page() if b["type"] == "button"]
        self.assertEqual(labels, ["Spegni", "Riavvia", "Sospendi", "Blocca schermo"])
        self.assertTrue(all(b.get("confirm") for b in commands.page()[:3]))
        self.assertIn("spegnendo", commands.power("off", {}))
        commands.power("lock", {})
        self.assertEqual(self.sys.calls, [("systemctl", "poweroff", "--no-ask-password"), ("loginctl", "lock-session", "3")])
        with mock.patch.object(commands.time, "sleep"):
            commands.suspend()
        self.assertEqual(self.sys.calls[-1][:2], ("systemctl", "suspend"))
        self.sys.fail = "Operation inhibited by pacman"
        with self.assertRaisesRegex(ui.Problem, "inhibited by pacman"):
            commands.power("reboot", {})
        for bad in ("format", None, ["off"], {}):
            self.assertRaises(ui.Problem, commands.power, bad, {})

    def test_power_without_permission(self):
        for can, hint in (("challenge", True), ("no", False), ("na", False)):
            self.sys.can = can
            commands._can = (-1e9, {})
            blocks = commands.page()
            self.assertEqual([b["label"] for b in blocks if b["type"] == "button"], ["Blocca schermo"])
            self.assertEqual(any("permesso" in b.get("text", "") for b in blocks), hint)
            self.assertRaises(ui.Problem, commands.power, "off", {})
        self.assertEqual(self.sys.calls, [])

    def test_run_shows_the_result(self):
        id = self.add("echo perché; pwd; exit 3")
        self.assertEqual(os.stat(commands.FILE).st_mode & 0o777, 0o600)
        said = commands.start(id, {})
        self.wait(id)
        self.assertIn("codice 3", said)
        blocks = commands.page()
        self.assertEqual(blocks[-1]["text"], f"perché\n{os.path.expanduser('~')}")
        item = next(b for b in blocks if b["type"] == "list")["items"][0]
        self.assertEqual((item["level"], item["buttons"][0]["label"]), ("bad", "Avvia"))
        self.assertNotIn("exit 3", json.dumps(blocks))          # il testo del comando non esce dal dispositivo

    def test_one_at_a_time_and_stop(self):
        id = self.add("sleep 30 & sleep 30; echo mai")
        self.assertIn("in corso", commands.start(id, {}))
        self.assertRaisesRegex(ui.Problem, "già in corso", commands.start, id, {})
        group = commands.runs[id].proc.pid
        commands.stop(id, {})
        self.assertIn("Fermato", self.wait(id).words()[0])
        time.sleep(.1)
        with self.assertRaises(ProcessLookupError):              # anche quello lanciato in sottofondo
            os.killpg(group, 0)

    def test_endless_output(self):
        id = self.add("head -c 3000000 /dev/zero | tr '\\0' x; seq 500")
        commands.start(id, {})
        out = self.wait(id).out
        self.assertLessEqual(len(out), commands.LINES)
        self.assertEqual(out[-1], "500")
        self.assertLessEqual(max(map(len, out)), commands.WIDTH)

    def test_only_what_is_listed(self):
        for bad in ("x", None, "echo ciao", ["a"]):
            self.assertRaises(ui.Problem, commands.start, bad, {})
        for fields in ({}, {"name": "x"}, {"run": "x"}):
            self.assertRaises(ui.Problem, commands.add, None, fields)
        commands.FILE.write_text('{"rotto": 1}')
        self.assertEqual(commands.load(), [])


class Settings(Base):
    """Cio' che si decide dal dispositivo non si raggiunge dalla rete."""
    def setUp(self):
        super().setUp()
        self.config.save()
        self.cli("install", "commands")
        with contextlib.redirect_stdout(io.StringIO()):
            self.agent.config = Config.load(self.config.path)
            self.agent.modules = loader.load(self.agent.config)
        self.agent._route()

    def cli(self, *args):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            cli.main(["--config", str(self.config.path), *args])
        return out.getvalue()

    def do(self, action, value=None, **fields):
        return self.ask("POST", "/m/commands/do", json.dumps({"action": action, "value": value, "fields": fields}))

    def test_from_the_network_only_start(self):
        self.assertIn("Backup aggiunto", self.cli("settings", "commands", "add", "name=Backup", "run=echo a=b"))
        for action in ("add", "remove", "ask", "settings"):
            self.assertEqual(self.do(action, name="x", run="touch /tmp/x")[0], 404)
        self.assertEqual(self.ask("GET", "/m/commands/settings")[0], 404)
        d = next(m for m in self.ask("GET", "/info")[1]["modules"] if m["id"] == "commands")
        self.assertIs(d["settings"], True)
        page = json.dumps(self.ask("GET", "/m/commands/page")[1])
        self.assertIn("Backup", page)           # l'agent acceso se ne accorge da solo
        self.assertNotIn("a=b", page)

    def test_app_and_terminal(self):
        r = json.loads(self.cli("settings", "commands", "--json", json.dumps({"action": "add", "fields": {"name": "Uno", "run": "true"}})))
        self.assertEqual(r["message"], "Uno aggiunto")
        item = next(b for b in page_of(r) if b["type"] == "list")["items"][0]
        self.assertEqual((item["title"], item["detail"]), ("Uno", "true"))
        text = self.cli("settings", "commands")
        self.assertIn("settings commands remove " + item["buttons"][1]["value"], text)
        self.assertEqual(json.loads(self.cli("settings", "commands", "--json", "null"))["message"], None)
        self.cli("settings", "commands", "remove", item["buttons"][1]["value"])
        self.assertNotIn("Uno", self.cli("settings", "commands"))

    def test_refusals(self):
        for args, why in ((("commands", "add"), "Scrivi il nome"), (("commands", "boh"), "sconosciuta"), (("boh",), "non è installato")):
            with self.assertRaisesRegex(SystemExit, why):
                self.cli("settings", *args)
        self.cli("enable", "files")
        with self.assertRaisesRegex(SystemExit, "niente da impostare"):
            self.cli("settings", "files")
        self.cli("disable", "commands")
        with self.assertRaisesRegex(SystemExit, "spento"):
            self.cli("settings", "commands")


class Terminal(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)

    def test_port(self):
        self.assertEqual(terminal.port(self.dir), 22)
        (self.dir / "sshd_config").write_text("#Port 1\n  port 2200\nPort 2201\n")
        self.assertEqual(terminal.port(self.dir), 2200)
        (self.dir / "sshd_config.d").mkdir()
        (self.dir / "sshd_config.d/10.conf").write_text("Port=2300\n")
        self.assertEqual(terminal.port(self.dir), 2300)

    def test_fingerprints_like_openssh(self):
        (self.dir / "ssh_host_ed25519_key.pub").write_text(
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4f prova\n")
        (self.dir / "ssh_host_rsa_key.pub").write_text("rotta")
        found = terminal.keys(self.dir)
        self.assertEqual(len(found), 1)
        import shutil
        import subprocess
        if shutil.which("ssh-keygen"):
            said = subprocess.run(["ssh-keygen", "-lf", self.dir / "ssh_host_ed25519_key.pub"], capture_output=True, text=True).stdout
            self.assertIn(found[0], said)

    def test_answer(self):
        import socket
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            s.listen()
            number = s.getsockname()[1]
            self.assertTrue(terminal.running(number))
        self.assertFalse(terminal.running(number))
        with mock.patch.multiple(terminal, FOLDER=self.dir, SYSTEM="linux", running=lambda n: False):
            r = terminal.ssh(None)
        self.assertEqual((r["port"], r["running"], r["keys"]), (22, False, []))
        self.assertIn("systemctl", r["help"])


del Base
if __name__ == "__main__":
    unittest.main()
