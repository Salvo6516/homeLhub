"""The service: fake files, no real service is touched."""
import os
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from homelhub_agent import cli, core, install, logfile, service


class Fake(service.Linux):
    """Like the real one, but it notes the commands instead of giving them."""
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


class ServiceTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.s = Fake(self.tmp / "new/config.json")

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
        s.resume()                          # it was off: it stays off
        self.assertEqual(s.calls, [])

    def test_special_characters_in_unit(self):
        s = Fake(self.tmp / "with spaces 100% \"$HOME\"/config.json")
        self.assertIn("with spaces 100%% \\\"$$HOME\\\"/config.json\"", s._unit_text())

    def test_errors_reach_the_app(self):
        with mock.patch.object(service, "Linux", Fake), mock.patch("sys.stderr") as err:
            with self.assertRaises(SystemExit) as e:
                service.main(str(self.s.config), "firewall")
        self.assertEqual(e.exception.code, 1)
        self.assertIn("not suitable", "".join(c.args[0] for c in err.write.call_args_list))

    def test_supervise(self):
        with mock.patch.object(service, "supervise") as sup:
            cli.main(["--config", "x.json", "run", "--log", "--supervise"])
        self.assertEqual(sup.call_args[0][0][-4:], ["--config", "x.json", "run", "--log"])


class AppImageTest(unittest.TestCase):
    """The agent of an AppImage is copied out of it: the disk disappears when the app closes."""
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.agent = self.tmp / "mounted/agent"
        shutil.copytree(install.HOME / "homelhub_agent", self.agent / "homelhub_agent",
                        ignore=shutil.ignore_patterns("__pycache__"))
        (self.agent / "lib/psutil-1").mkdir(parents=True)
        for p in (mock.patch.object(install, "HOME", self.agent), mock.patch.object(service, "HOME", self.agent),
                  mock.patch.dict(os.environ, {"APPDIR": str(self.tmp / "mounted"), "APPIMAGE": str(self.tmp / "x.AppImage"),
                                               "XDG_DATA_HOME": str(self.tmp / "data")})):
            p.start()
            self.addCleanup(p.stop)
        self.stable = self.tmp / "data/homelhub/agent"

    def test_service_starts_from_the_copy(self):
        s = Fake(self.tmp / "config.json")
        s.start()
        self.assertIn(f"WorkingDirectory={self.stable}\n", s._unit_file.read_text())
        self.assertTrue((self.stable / "homelhub_agent/core.py").exists() and (self.stable / "lib/psutil-1").is_dir())
        self.assertEqual(s.owner(), self.stable)
        was = self.stable.stat().st_ino
        s.start()                           # the same version: nothing to copy
        self.assertEqual(self.stable.stat().st_ino, was)
        (self.agent / "homelhub_agent/added.py").write_text("")
        s.start()                           # a newer AppImage
        self.assertTrue((self.stable / "homelhub_agent/added.py").exists())
        self.assertEqual([p.name for p in self.stable.parent.iterdir()], ["agent"])
        s.uninstall()
        self.assertFalse(self.stable.exists() or s._unit_file.exists())

    def test_only_if_it_is_the_one_running(self):
        """A program opened from another AppImage inherits its variables."""
        self.assertTrue(install.from_appimage())
        with mock.patch.dict(os.environ, {"APPDIR": str(self.tmp / "other")}):
            self.assertFalse(install.from_appimage())
            self.assertEqual(Fake(self.tmp / "config.json").home, self.agent)


class LogTest(unittest.TestCase):
    def test_rotation(self):
        with tempfile.TemporaryDirectory() as d, mock.patch.object(logfile, "MAX", 100):
            log = logfile.Log(os.path.join(d, "agent.log"))
            for i in range(30):
                log.write(f"line {i:03} è\n")
            log.file.close()
            self.assertIn("line 029", Path(d, "agent.log").read_text(encoding="utf-8"))
            self.assertLess(Path(d, "agent.log").stat().st_size, 200)
            self.assertTrue(Path(d, "agent.log.1").exists())


class PortTest(unittest.TestCase):
    def test_busy_port_has_a_fixed_message(self):
        with mock.patch.object(core, "Server", side_effect=OSError(10048, "Normally only one use is allowed")):
            with self.assertRaises(SystemExit) as e:
                core._bind(None, "0.0.0.0", 8000)
        self.assertIn("the port is already in use", str(e.exception))


if __name__ == "__main__":
    unittest.main()
