"""Package for servers and menu: all in temporary folders, no real service and no network."""
import contextlib
import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest
import zipfile
from pathlib import Path
from unittest import mock

import package
from homelhub_agent import VERSION, core, install, service, tui
from homelhub_agent.config import Config

TOKEN = "t" * 32


class FakeService(service.Linux):
    def __init__(self, config, linger=True):
        super().__init__(config)
        self.root, self.calls, self.lingers, self.can_linger = False, [], linger, True

    def _ctl(self, *args):
        self.calls.append(args[0])
        return mock.Mock(returncode=0, stdout="", stderr="")

    @property
    def _unit_file(self):
        return self.folder.parent / "unit"

    def extra(self):
        return {"linger": self.lingers}

    def linger(self, on):
        if not self.can_linger:
            raise service.Fail("no")
        self.lingers = on


class Script(tui.Term):
    """In place of the person: to each question, the expected answer."""
    def __init__(self, *answers):
        self.answers, self.seen = list(answers), []

    def _next(self, title):
        self.seen.append(title)
        if not self.answers:
            raise EOFError
        return self.answers.pop(0)

    def choose(self, title, items, text="", at=0):
        want = self._next(f"{title}: {text}")
        if want is None:
            return None
        found = [i for i, (label, _) in enumerate(items) if label.startswith(want)]
        assert found, f"{want!r} is not among {items}"
        return found[0]

    def ask(self, title, text, default="", check=None, path=False):
        want = self._next(title)
        want = default if want == "" else want
        assert want is None or not (check and check(want)), check and check(want)
        return want

    def page(self, title, text="", body=None):
        self.seen.append(f"{title}: {text}")
        if body:
            with contextlib.redirect_stdout(io.StringIO()) as out:
                body()
            self.seen.append(out.getvalue())

    def wait(self, text):
        pass


class Temp(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        env = {k: v for k, v in os.environ.items() if k not in ("XDG_DATA_HOME", "HOMELHUB_AGENT_DIR")}
        env.update(HOME=str(self.tmp), XDG_CONFIG_HOME=str(self.tmp / "cfg"), HOMELHUB_UNIT="homelhub-test.service")
        self.patch(mock.patch.dict(os.environ, env, clear=True))

    def patch(self, p):
        out = p.start()
        self.addCleanup(p.stop)
        return out


@unittest.skipIf(os.geteuid() == 0, "as root it would write in /usr/local")
class InstallTest(Temp):
    def build(self, version="1.0.10"):
        out = self.tmp / f"{version}.pyz"
        with mock.patch.object(package, "WHEELS", {}), contextlib.redirect_stdout(io.StringIO()):
            package.main(out, version)
        return out

    def run_package(self, file, *args):
        return subprocess.run([sys.executable, str(file), *args], stdin=subprocess.DEVNULL, capture_output=True, text=True)

    def test_install_update_and_remove(self):
        r = self.run_package(self.build())
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("1.0.10 installed", r.stdout)
        command = self.tmp / ".local/bin/homelhub-agent"
        self.assertTrue(os.access(command, os.X_OK))
        # From a folder with names that would cause confusion.
        (self.tmp / "json.py").write_text("raise SystemExit('took the wrong one')")
        out = subprocess.run([str(command), "--version"], cwd=self.tmp, capture_output=True, text=True)
        self.assertEqual((out.stdout.strip(), out.stderr), (VERSION, ""))
        self.assertFalse((self.tmp / "cfg").exists())       # installing does not turn on or configure anything

        r = subprocess.run([str(command), "update", str(self.build("1.0.11"))], capture_output=True, text=True)
        self.assertIn("1.0.11 updated", r.stdout, r.stderr)
        self.assertEqual(install.package(install.target())["build"], 11)
        self.assertEqual([p.name for p in (self.tmp / ".local/share").iterdir()], ["homelhub-agent"])

        cfg = self.tmp / "cfg/homelhub-agent"
        cfg.mkdir(parents=True)
        for name in ("config.json", "key.pem", "mine.txt"):
            (cfg / name).write_text("{}")
        r = subprocess.run([str(command), "uninstall", "--purge"], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(command.exists() or install.target().exists())
        self.assertEqual([p.name for p in cfg.iterdir()], ["mine.txt"])       # only what is ours

    def test_never_overwrites_what_is_not_ours(self):
        file = self.build()
        install.target().mkdir(parents=True)
        (install.target() / "mine.txt").write_text("x")
        self.assertIn("is not from HomeLhub", self.run_package(file).stderr)
        self.assertEqual(os.listdir(install.target()), ["mine.txt"])
        (install.target() / "mine.txt").unlink()
        install.target().rmdir()
        install.launcher().parent.mkdir(parents=True)
        install.launcher().write_text("#!/bin/sh\n")
        self.assertIn("is not from HomeLhub", self.run_package(file).stderr)
        self.assertEqual(install.launcher().read_text(), "#!/bin/sh\n")

    def test_refuses_where_the_app_manages_the_agent(self):
        app = self.tmp / "app/agent"
        (app / "homelhub_agent").mkdir(parents=True)
        unit = self.tmp / "cfg/systemd/user/homelhub-test.service"
        unit.parent.mkdir(parents=True)
        unit.write_text(f"[Service]\nWorkingDirectory={app}\n")
        r = self.run_package(self.build())
        self.assertIn("This device", r.stderr)
        self.assertFalse(install.target().exists())
        (app / "homelhub_agent").rmdir()                    # app uninstalled: it can be done
        self.assertEqual(self.run_package(self.build()).returncode, 0)

    def test_broken_package_changes_nothing(self):
        self.run_package(self.build())
        bad = self.tmp / "bad.pyz"
        with zipfile.ZipFile(bad, "w") as z:
            z.writestr("other.txt", "x")
        with self.assertRaises(service.Fail):
            install.unpack(bad)
        self.assertEqual(install.package(install.target())["build"], 10)
        self.assertEqual(len(os.listdir(self.tmp / ".local/share")), 1)

    def test_old_python(self):
        with self.assertRaises(SystemExit) as e, mock.patch.object(sys, "version_info", (3, 9)):
            exec(package.MAIN, {})
        self.assertIn("3.10", str(e.exception))

    def test_libraries_for_this_processor(self):
        names = ["wheels/" + p.rpartition("/")[2] for p in package.WHEELS]
        for libc, cpu, bits, want in (("glibc", "x86_64", 64, "manylinux_2_28_x86_64"), ("glibc", "aarch64", 64, "manylinux_2_28_aarch64"),
                                      ("", "x86_64", 64, "musllinux_1_2_x86_64"), ("", "aarch64", 64, "musllinux_1_2_aarch64"),
                                      ("glibc", "armv7l", 32, None), ("glibc", "aarch64", 32, None), ("glibc", "riscv64", 64, None)):
            with mock.patch("platform.libc_ver", return_value=(libc, "")), mock.patch("platform.machine", return_value=cpu), \
                    mock.patch.object(sys, "maxsize", 2 ** (bits - 1) - 1):
                got = [n for n in install._wheels(names) if "psutil" in n]
                self.assertEqual([want in n for n in got], [True] if want else [], (libc, cpu, bits))
                self.assertTrue(any("qrcode" in n for n in install._wheels(names)))

    def release(self, build, data=b"", digest=None, url=None):
        url = url or f"https://github.com/{install.REPO}/releases/download/v1.0.{build}/homelhub-agent.pyz"
        info = {"tag_name": f"v1.0.{build}", "assets": [{"name": "homelhub-agent.pyz", "browser_download_url": url, "digest": digest}]}
        return lambda u: io.BytesIO(json.dumps(info).encode() if "api.github.com" in u else data)

    def test_update_from_published_version(self):
        self.patch(mock.patch.object(install, "package", return_value={"version": "1.0.10", "build": 10}))
        ran = self.patch(mock.patch.object(install, "_install", return_value="done"))
        data = b"pacchetto"
        good = "sha256:" + __import__("hashlib").sha256(data).hexdigest()
        with mock.patch.object(install, "_get", self.release(10)):
            self.assertIn("already have the latest", install.update())
        with mock.patch.object(install, "_get", self.release(11, data, "sha256:0000")), self.assertRaises(service.Fail):
            install.update()
        with mock.patch.object(install, "_get", self.release(11, data, good, "https://example.com/x.pyz")), self.assertRaises(service.Fail):
            install.update()
        ran.assert_not_called()
        with mock.patch.object(install, "_get", self.release(11, data, good)):
            self.assertEqual(install.update(), "done")


class MenuTest(Temp):
    def setUp(self):
        super().setUp()
        self.path = self.tmp / "conf/config.json"
        self.share = self.tmp / "Photos"
        self.share.mkdir()
        self.up = self.patch(mock.patch.object(tui, "answers", return_value=True))
        self.nets = self.patch(mock.patch.object(tui, "addresses", return_value=[("192.168.1.9", "eth0"), ("8.8.4.4", "eth1")]))
        self.patch(mock.patch.object(tui, "free_port", return_value=8003))
        self.patch(mock.patch("sys.stdout", io.StringIO()))

    def menu(self, *answers, **kw):
        svc = kw.pop("svc", None) or FakeService(self.path, **kw)
        term = Script(*answers)
        m = tui.Menu(self.path, term, svc)
        m.run()
        self.assertEqual(term.answers, [], "answers left over")
        return m

    def saved(self):
        return json.loads(self.path.read_text())

    def test_first_time(self):
        m = self.menu("nas", "192.168.1.9", str(self.share), "Continue", None, "Exit", linger=False)
        c = self.saved()
        self.assertEqual((c["name"], c["listen"], c["port"], c["tls"]), ("nas", ["192.168.1.9", "127.0.0.1"], 8003, "required"))
        self.assertEqual((c["shared_dirs"], c["writable_dirs"], c["modules"]), ({"Photos": str(self.share)}, [], ["dashboard", "services", "processes", "files", "commands", "terminal"]))
        self.assertGreater(len(c["token"]), 40)
        self.assertTrue(m.service.lingers and m.service.wanted["on"])       # or it would turn off when leaving SSH
        self.assertIn("restart", m.service.calls)
        self.assertEqual(os.stat(self.path).st_mode & 0o777, 0o600)
        self.assertEqual(os.stat(self.path.parent).st_mode & 0o777, 0o700)

    def test_leaving_halfway_writes_nothing(self):
        for answers in ([None], ["nas", None], ["nas", "192.168.1.9", None], ["nas", "192.168.1.9", "", None]):
            self.menu(*answers)
            self.assertFalse(self.path.parent.exists())

    def test_public_address_needs_a_yes(self):
        m = self.menu("nas", "All networks", "No", "8.8.4.4", "It is fine", "", "Continue", None, "Exit")
        self.assertEqual(self.saved()["listen"], ["8.8.4.4", "127.0.0.1"])
        self.assertIn("Reachable from the Internet: 8.8.4.4", m.term.seen[-1])

    def test_without_permission_to_stay_on(self):
        svc = FakeService(self.path, linger=False)
        svc.can_linger = False
        m = self.menu("nas", "192.168.1.9", "", "Continue", None, "Exit", svc=svc)
        self.assertIn("enable-linger", m.term.seen[-1])
        self.assertTrue(svc.wanted["on"])

    def test_changes(self):
        self.menu("nas", "192.168.1.9", "", "Continue", None, "Exit")
        token = self.saved()["token"]
        self.menu("Folders", "Add", str(self.share), "Add", str(self.share), "Photos 2", "Allow", "Photos", "Stop sharing", None,
                  "Modules", "Marketplace", "Media", "Install", None, "Files", "Turn off", "Services", "Uninstall", "Uninstall",
                  "Commands", "Set up", "Add", "Backup", "echo hello", "Backup", "Do not ask", None,
                  "Remote", "Allow", None,
                  "Network", "Port", "9000", "Name", "home", "Change", "Change", None, "Start with", "Turn off", "Exit")
        c = self.saved()
        self.assertEqual((c["shared_dirs"], c["writable_dirs"]), ({"Photos 2": str(self.share)}, ["Photos 2"]))
        self.assertEqual((c["modules"], c["port"], c["name"]), (["dashboard", "processes", "commands", "terminal", "media"], 9000, "home"))
        self.assertIs(c["remote_install"], True)
        command, = json.loads((self.path.parent / "modules-data/commands/commands.json").read_text())
        self.assertEqual((command["name"], command["run"], command["ask"]), ("Backup", "echo hello", False))
        self.assertFalse((self.path.parent / "modules/services").exists())
        self.assertNotEqual(c["token"], token)
        w = service.Service(self.path).wanted
        self.assertEqual((w["on"], w["auto"]), (False, False))

    def test_connect_page(self):
        self.menu("nas", "192.168.1.9", "", "Continue", None, "Exit")
        m = self.menu("Connect", "Another", "home.example.com", "Exit")
        page = m.term.seen[-2]
        self.assertIn("home.example.com", page)
        self.assertIn(self.saved()["token"], page)

    def test_without_systemd(self):
        real = os.path.isdir
        with mock.patch.object(service.os.path, "isdir", lambda p: p != "/run/systemd/system" and real(p)):
            m = self.menu("nas", "192.168.1.9", "", "Continue", "Exit")
        self.assertIn("homelhub-agent run", m.term.seen[-1])
        self.assertFalse(m.service.wanted["on"])

    def test_failure_shows_the_reason(self):
        self.menu("nas", "192.168.1.9", "", "Continue", None, "Exit")
        (self.path.parent / "agent.log").write_text("--- 1\nListening on x\n--- 2\nCannot listen on x: in use\n--- 3\nAgent\n")
        self.up.return_value = False
        self.assertIn("Cannot listen on x: in use", self.menu("Exit").term.seen[-1])

    def test_problem_checks(self):
        self.assertIsNone(tui.folder_problem(str(self.share)))
        for bad in ("relative/x", "/not/there"):
            self.assertTrue(tui.folder_problem(bad))
        self.assertTrue(tui.port_problem("0") and tui.port_problem("70000") and tui.port_problem("abc"))
        self.assertIsNone(tui.port_problem("8000"))


class KeysTest(unittest.TestCase):
    def test_keys(self):
        r, w = os.pipe()
        self.addCleanup(os.close, r)
        t = tui.Term.__new__(tui.Term)
        t.fd = r
        os.write(w, b"\x1b[B\x1b[A\x1bOBj\nx")       # two arrows that arrive together stay two
        self.assertEqual([t.key() for _ in range(6)], ["down", "up", "down", "down", "enter", "x"])
        os.write(w, b"\x1b")
        self.assertEqual(t.key(), "back")
        os.close(w)
        with self.assertRaises(EOFError):               # SSH connection dropped
            t.key()


class AnswersTest(unittest.TestCase):
    def test_token_goes_only_to_our_certificate(self):
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            data = {"token": TOKEN, "tls": "required", "listen": ["127.0.0.1"], "port": 0}
            mine, other = Config(Path(a) / "config.json", data), Config(Path(b) / "config.json", data)
            servers = [core.Server(core.Agent(c, []), "127.0.0.1", 0) for c in (mine, other)]
            for s in servers:
                threading.Thread(target=s.serve_forever, daemon=True).start()
            mine["port"] = servers[0].server_port
            self.assertTrue(tui.answers(mine))
            mine["port"] = servers[1].server_port       # someone else on our port
            self.assertFalse(tui.answers(mine))
            for s in servers:
                s.shutdown()
                s.server_close()
            self.assertFalse(tui.answers(mine))


if __name__ == "__main__":
    unittest.main()
