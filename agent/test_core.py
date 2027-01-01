"""From the root of the repository: python -m unittest discover -s agent"""
import contextlib
import http.client
import io
import json
import os
import socket
import ssl
import stat
import tempfile
import threading
import time
import unittest

from pathlib import Path
from unittest import mock

import psutil      # noqa: F401  before the test that simulates a missing module, or it would stay half imported

from homelhub_agent import cli, core, loader, market, tls
from homelhub_agent.catalog.dashboard import cpuidle
from homelhub_agent.config import Config

TOKEN = "t" * 32


class Base(unittest.TestCase):
    mode = "required"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name).resolve()
        (self.dir / "a").mkdir()
        (self.dir / "ro").mkdir()
        (self.dir / "a" / "one.txt").write_text("one")
        self.config = Config(self.dir / "config.json", {
            "token": TOKEN, "tls": self.mode, "name": "test", "modules": ["files"],
            "shared_dirs": {"A": str(self.dir / "a"), "RO": str(self.dir / "ro")}, "writable_dirs": ["A"],
            "max_upload_mb": 3})
        self.agent = core.Agent(self.config, loader.load(self.config))
        self.server = core.Server(self.agent, "127.0.0.1", 0)
        self.port = self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": .05}, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def connect(self, secure=True):
        if not secure:
            c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        else:
            ctx = ssl.create_default_context()
            ctx.check_hostname, ctx.verify_mode = False, ssl.CERT_NONE
            c = http.client.HTTPSConnection("127.0.0.1", self.port, timeout=10, context=ctx)
        self.addCleanup(c.close)
        return c

    def ask(self, method, path, body=None, token=TOKEN, conn=None, secure=True, headers=None):
        c = conn or self.connect(secure)
        c.request(method, path, body, {"Authorization": f"Bearer {token}", **(headers or {})})
        r = c.getresponse()
        data = r.read()
        return r.status, json.loads(data) if r.headers["Content-Type"] == "application/json" else data


class Https(Base):
    def test_requests(self):
        code, info = self.ask("GET", "/info")
        self.assertEqual((code, info["name"], info["api"]), (200, "test", 2))
        self.assertEqual(info["tls"]["fingerprint"], self.agent.fingerprint)
        self.assertEqual({m["id"]: m["state"] for m in info["modules"]}["media"], "off")
        self.assertEqual(self.ask("GET", "/m/media/status")[0], 404)      # off: it does not exist
        self.assertEqual(self.ask("GET", "/m/files/download?root=A&path=one.txt"), (200, b"one"))
        self.assertEqual(self.ask("GET", "/m/files/download?root=A&path=../config.json")[0], 403)
        self.assertEqual(self.ask("GET", "/m/files/list?root=A&path=")[1]["items"][0]["name"], "one.txt")

    def test_fingerprint(self):
        c = self.connect()
        c.connect()
        import hashlib
        self.assertEqual(hashlib.sha256(c.sock.getpeercert(True)).hexdigest(), self.agent.fingerprint)
        if os.name != "nt":
            self.assertEqual(stat.S_IMODE((self.dir / "key.pem").stat().st_mode), 0o600)
        again = core.Agent(self.config, [])
        self.assertEqual(again.fingerprint, self.agent.fingerprint)     # does not change at every start

    def test_in_the_clear_refused(self):
        self.assertEqual(self.ask("GET", "/info", secure=False)[0], 426)
        self.assertEqual(self.ask("GET", "/health", secure=False)[0], 426)

    def test_token(self):
        with mock.patch.object(core.time, "sleep") as wait:
            for _ in range(30):
                self.assertEqual(self.ask("GET", "/info", token="wrong")[0], 401)
            self.assertEqual(wait.call_args[0][0], 2.0)
        self.assertEqual(self.ask("GET", "/info", token="")[0], 401)
        self.assertEqual(self.ask("GET", "/info")[0], 200)              # the owner always gets through
        self.assertEqual(self.ask("GET", "/health", token="")[0], 200)

    def test_connection_reused(self):
        c = self.connect()
        c.connect()
        sock = c.sock
        up = "/m/files/upload?root={}&path=&name={}"
        big = b"x" * (2 << 20)
        self.assertEqual(self.ask("PUT", up.format("A", "two"), big, conn=c), (200, {"name": "two", "size": len(big)}))
        # Errors with the body still coming in: the answer arrives and the connection stays good
        self.assertEqual(self.ask("PUT", up.format("A", "two"), big, conn=c)[0], 409)
        self.assertEqual(self.ask("PUT", up.format("RO", "two"), big, conn=c)[0], 403)
        self.assertEqual(self.ask("GET", "/nothing", conn=c)[0], 404)
        self.assertEqual(self.ask("POST", "/m/files/mkdir?root=A&name=n", b"corpo inutile", conn=c)[0], 200)
        self.assertEqual(self.ask("GET", "/info", conn=c)[0], 200)
        self.assertIs(c.sock, sock)
        self.assertEqual((self.dir / "a" / "two").read_bytes(), big)

    def test_upload_too_large_or_interrupted(self):
        c = self.connect()
        c.putrequest("PUT", "/m/files/upload?root=A&name=x")
        c.putheader("Authorization", f"Bearer {TOKEN}")
        c.putheader("Content-Length", str(4 << 20))
        c.endheaders()
        self.assertEqual(c.getresponse().status, 413)
        c = self.connect()
        c.putrequest("PUT", "/m/files/upload?root=A&name=x")
        c.putheader("Authorization", f"Bearer {TOKEN}")
        c.putheader("Content-Length", "1000")
        c.endheaders(b"only a piece")
        c.close()
        for _ in range(50):
            time.sleep(.05)
            left = sorted(p.name for p in (self.dir / "a").iterdir())
            if left == ["one.txt"]:
                break
        self.assertEqual(left, ["one.txt"])         # neither half files nor .part

    def test_stuck_clients(self):
        stuck = [socket.create_connection(("127.0.0.1", self.port)) for _ in range(20)]
        for i, s in enumerate(stuck):
            self.addCleanup(s.close)
            if i % 2:
                s.sendall(b"\x16\x03\x01")          # handshake left halfway
        t = time.monotonic()
        self.assertEqual(self.ask("GET", "/info")[0], 200)
        self.assertLess(time.monotonic() - t, 2)

    def test_too_many_connections(self):
        with mock.patch.object(core, "MAX_PER_CLIENT", 3):
            stuck = [socket.create_connection(("127.0.0.1", self.port)) for _ in range(3)]
            time.sleep(.3)
            with self.assertRaises(OSError):
                self.ask("GET", "/info")
            for s in stuck:
                s.close()
            time.sleep(.3)
            self.assertEqual(self.ask("GET", "/info")[0], 200)
        time.sleep(.3)

    def test_error_of_a_module(self):
        self.agent.routes["GET", "/broken"] = lambda req: 1 / 0
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(self.ask("GET", "/broken"), (500, {"detail": "Internal error of the agent"}))
        self.assertEqual(self.ask("GET", "/info")[0], 200)


class Both(Base):
    mode = "optional"

    def test_same_port(self):
        self.assertEqual(self.ask("GET", "/info", secure=False)[1], self.ask("GET", "/info")[1])


class Setup(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "sub" / "config.json"

    def run_cli(self, *args):
        with contextlib.redirect_stdout(io.StringIO()) as out:
            cli.main(["--config", str(self.path), *args])
        return out.getvalue()

    def test_new(self):
        cfg = Config.load(self.path)
        self.assertEqual((cfg.tls, cfg.listen), ("required", ["127.0.0.1"]))
        self.assertGreater(len(cfg["token"]), 40)
        if os.name != "nt":
            self.assertEqual(stat.S_IMODE(self.path.stat().st_mode), 0o600)
        self.assertEqual(Config.load(self.path), cfg)

    def test_earlier(self):
        self.path.parent.mkdir()
        old = {"token": TOKEN, "shared_dirs": {"D": "/tmp"}, "max_upload_mb": 5}
        self.path.write_text(json.dumps(old))
        self.assertEqual(Config.load(self.path).tls, "optional")
        self.assertEqual(json.loads(self.path.read_text()), old)        # starting it does not change it

    def test_commands(self):
        self.run_cli("config", "listen", "0.0.0.0")
        self.run_cli("config", "tls", "optional")
        self.run_cli("setup", "pc")
        self.run_cli("disable", "media")
        cfg = Config.load(self.path)
        self.assertEqual((cfg.listen, cfg.tls), (["0.0.0.0"], "optional"))
        self.assertNotIn("media", cfg["modules"])
        self.assertIn("files", cfg["modules"])
        token = cfg["token"]
        self.assertNotIn(token, self.run_cli("config") + self.run_cli("config", "new-token"))
        self.assertNotEqual(Config.load(self.path)["token"], token)
        self.assertIn("public", self.run_cli("config", "listen", "8.8.8.8"))
        for bad in (("enable", "dunno"), ("config", "listen", "hello"), ("config", "port", "0"), ("config", "tls", "x")):
            with self.assertRaises(SystemExit):
                self.run_cli(*bad)

    def test_qr(self):
        out = self.run_cli("qr", "--host", "10.0.0.5", "--name", "x", "--text")
        self.assertIn("10.0.0.5", out)
        self.assertIn(tls.fingerprint(self.path.parent / "cert.pem")[:4].upper(), out)

    def test_module_that_does_not_start(self):
        cfg = Config.load(self.path)
        with contextlib.redirect_stdout(io.StringIO()):
            market.prepare(cfg)
            (self.path.parent / "modules/media/module.py").write_text("import really_missing")
            mods = {m.id: m for m in loader.load(cfg)}
        self.assertEqual((mods["media"].state, mods["files"].state), ("error", "on"))
        self.assertFalse(mods["media"].routes)

    def test_certificate_in_every_way(self):
        fail = mock.Mock(side_effect=tls.NoTls)
        for i, make in enumerate((tls._native, tls._openssl, tls._library)):
            d = self.path.parent / str(i)
            d.mkdir(parents=True)
            others = {f.__name__: fail for f in (tls._native, tls._openssl, tls._library) if f is not make}
            with mock.patch.multiple(tls, **others):
                try:
                    cert, key = tls.ensure(d)
                except tls.NoTls:       # that tool is missing here: it must leave nothing half done
                    self.assertNotEqual(make, tls._native)
                    self.assertEqual(list(d.iterdir()), [])
                    continue
            tls.context(cert, key)
            self.assertEqual(sorted(p.name for p in d.iterdir()), ["cert.pem", "key.pem"])


class CpuIdle(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def core(self, n, idle=None, speed=1000):
        d = self.root / f"cpu{n}"
        (d / "cpufreq").mkdir(parents=True, exist_ok=True)
        (d / "cpufreq" / "scaling_cur_freq").write_text(str(speed))
        (d / "cpufreq" / "cpuinfo_max_freq").write_text("1000")
        if idle is not None:
            (d / "cpuidle" / "state0").mkdir(parents=True, exist_ok=True)
            (d / "cpuidle" / "state0" / "time").write_text(str(idle))

    def read(self, reader, at):
        with mock.patch.object(cpuidle.time, "monotonic_ns", lambda: at * 1000), \
                mock.patch.object(cpuidle.os, "sched_setaffinity", mock.Mock(side_effect=OSError), create=True):
            return reader.read()

    def test_usage(self):
        self.core(0, 0)
        self.core(1, 0)
        self.core(2, 0, speed=300)
        r = cpuidle.Reader(str(self.root))
        self.assertEqual(self.read(r, 0), (None, False))
        self.core(0, 750)
        # No update: core 1 is fast, so it is working; 2 is slow, so it is sleeping
        self.assertEqual(self.read(r, 1000), ([25.0, 100.0, 0.0], False))

    def test_estimate(self):
        self.core(0, speed=500)
        r = cpuidle.Reader(str(self.root))
        for _ in range(5):
            self.assertEqual(self.read(r, 0), (None, False))        # fixed frequency: it says nothing
        self.core(0, speed=700)
        self.read(r, 0)
        self.core(0, speed=1000)
        self.assertEqual(self.read(r, 0), ([80.0], True))

    def test_unreadable(self):
        self.assertEqual(self.read(cpuidle.Reader(str(self.root / "dunno")), 0), (None, False))


if __name__ == "__main__":
    unittest.main()
