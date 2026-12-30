"""Dalla radice del repository: agent/.venv/bin/python -m unittest discover -s agent"""
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest import mock

try:
    # Quello vero creerebbe agent_config.json: qui basta il nome.
    with mock.patch.dict(sys.modules, {"fileshare": types.SimpleNamespace(require_token=lambda: None)}):
        import media
except ImportError:
    media = None        # Termux: niente FastAPI
import media_lite

A, B = b"\xff\xd8\xff" + b"A" * 50, b"\x89PNG" + b"B" * 50


@unittest.skipIf(media is None, "serve FastAPI")
class Covers(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.urls = {"spotify": self.file("a", A), "vlc": self.file("b", B)}
        media._arts.clear()
        media._art_urls.clear()
        for p in (mock.patch.object(media, "_run", self.run_cmd),
                  mock.patch.object(media.shutil, "which", lambda x: x if x == "playerctl" else None)):
            p.start()
            self.addCleanup(p.stop)

    def file(self, name, data):
        (self.dir / name).write_bytes(data)
        return (self.dir / name).as_uri()

    def run_cmd(self, cmd, timeout=3):
        if cmd[1] == "-l":
            return 0, "\n".join(self.urls)
        player, what = cmd[2], cmd[3]
        if what == "status":
            return 0, "Playing" if player == "vlc" else "Paused"
        if cmd[-1] == "mpris:artUrl":
            return 0, self.urls[player]
        return 0, f"{player}\tT\tA\tL\t1000000" if what == "metadata" else "1"

    def test_due_lettori(self):
        key = media._lin_status("spotify")["art"]
        other = media._lin_status()["art"]          # il mini-player non indica il lettore: prende VLC
        self.assertNotEqual(key, other)
        self.assertEqual(media.art(key).body, A)
        self.assertEqual(media.art(other).body, B)
        self.assertEqual(media.art().body, B)       # app vecchia: l'ultima
        with self.assertRaises(media.HTTPException):
            media.art("sconosciuta")

    def test_cache(self):
        with mock.patch.object(media, "_set_art", wraps=media._set_art) as reads:
            for _ in range(3):
                media._lin_status("spotify")
                media._lin_status("vlc")
            self.assertEqual(reads.call_count, 2)   # alternare i lettori non rilegge i file
        first = media._lin_status("spotify")["art"]
        for i in range(media.KEEP_ART + 1):
            self.urls["vlc"] = self.file(f"n{i}", B + bytes([i]))
            media._lin_status("vlc")
        self.assertEqual(len(media._arts), media.KEEP_ART)
        self.assertNotIn(first, media._arts)
        self.assertEqual(media._lin_status("spotify")["art"], first)    # scaduta: si rilegge
        self.assertEqual(media.art(first).body, A)


class CoversAndroid(unittest.TestCase):
    def test_chiave(self):
        with mock.patch.dict(media_lite._session, data={"art": "k"}, art=A, at=media_lite.time.monotonic()):
            self.assertEqual(media_lite.art("k"), A)
            self.assertEqual(media_lite.art(), A)
            with self.assertRaises(media_lite.fs.HttpError):
                media_lite.art("vecchia")       # il brano e' cambiato nel frattempo


if __name__ == "__main__":
    unittest.main()
