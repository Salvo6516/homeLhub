"""From the root of the repository: agent/.venv/bin/python -m unittest discover -s agent"""
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from homelhub_agent.catalog.media import android as media_lite, pc as media
from homelhub_agent.core import HttpError

A, B = b"\xff\xd8\xff" + b"A" * 50, b"\x89PNG" + b"B" * 50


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

    def art(self, key=None):
        return media.art({"key": key} if key else {}).body

    def test_two_players(self):
        key = media._lin_status("spotify")["art"]
        other = media._lin_status()["art"]          # the mini-player does not name the player: it takes VLC
        self.assertNotEqual(key, other)
        self.assertEqual(self.art(key), A)
        self.assertEqual(self.art(other), B)
        self.assertEqual(self.art(), B)       # old app: the last one
        with self.assertRaises(HttpError):
            self.art("unknown")

    def test_cache(self):
        with mock.patch.object(media, "_set_art", wraps=media._set_art) as reads:
            for _ in range(3):
                media._lin_status("spotify")
                media._lin_status("vlc")
            self.assertEqual(reads.call_count, 2)   # switching between players does not read the files again
        first = media._lin_status("spotify")["art"]
        for i in range(media.KEEP_ART + 1):
            self.urls["vlc"] = self.file(f"n{i}", B + bytes([i]))
            media._lin_status("vlc")
        self.assertEqual(len(media._arts), media.KEEP_ART)
        self.assertNotIn(first, media._arts)
        self.assertEqual(media._lin_status("spotify")["art"], first)    # expired: read again
        self.assertEqual(self.art(first), A)


class Kind(unittest.TestCase):
    def test_clues(self):
        k = media.kind_of
        for want, got in (
            ("video", k("chromium.instance12", "https://www.youtube.com/watch?v=x")),
            ("music", k("chromium", "https://music.youtube.com/watch?v=x")),
            ("music", k("firefox", "https://open.spotify.com/track/x", "Disk")),
            ("video", k("chromium")),                       # a browser without an album
            ("music", k("chromium", "", "Disk")),
            ("video", k("Chrome", told="music")),           # Windows: browsers say music for everything
            ("video", k("vlc", "file:///video/Film.MKV")),
            ("music", k("vlc", "file:///music/track.flac")),
            ("music", k("spotify")), ("music", k("Plexamp")), ("video", k("totem")),
            ("video", k("Player", told="video")), ("music", k("Player", told="music")),
            (None, k("vlc")), (None, k(None, None, None)),
            (None, k("vlc", "https://fake-youtube.com/x")),
        ):
            self.assertEqual(want, got)

    def test_windows_without_type(self):
        self.assertIsNone(media._win_kind(mock.Mock(playback_type=None)))
        self.assertEqual(media._win_kind(mock.Mock(playback_type=2)), "video")

    def test_android(self):
        req = lambda kind: mock.Mock(json=lambda: {"available": True, "state": "playing", "kind": kind})
        for sent, want in (("video", "video"), ("music", "music"), ("other", None), (None, None), ([], None)):
            media_lite.receive(req(sent))
            self.assertEqual(media_lite._session["data"]["kind"], want)
        media_lite._session.update(data=None, art=None, at=0.0)


class CoversAndroid(unittest.TestCase):
    def test_key(self):
        with mock.patch.dict(media_lite._session, data={"art": "k"}, art=A, at=media_lite.time.monotonic()):
            self.assertEqual(media_lite.art("k"), A)
            self.assertEqual(media_lite.art(), A)
            with self.assertRaises(HttpError):
                media_lite.art("old")       # the track changed in the meantime


if __name__ == "__main__":
    unittest.main()
