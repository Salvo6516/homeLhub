"""From the root of the repository: python -m unittest discover -s agent"""
import errno
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from homelhub_agent.catalog.files import fileops as ops
from homelhub_agent.config import Config, why_closed


class FileOps(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        t = Path(tmp.name).resolve()
        self.a, self.b, self.ro, self.out = (t / n for n in ("a", "b", "ro", "outside"))
        for d in (self.a, self.b, self.ro, self.out):
            d.mkdir()
        (self.out / "secret.txt").write_text("secret")
        (self.a / "one.txt").write_text("one")
        (self.a / "dir" / "sub").mkdir(parents=True)
        (self.a / "dir" / "sub" / "Perché.txt").write_text("two")
        (self.ro / "fixed.txt").write_text("fixed")
        self.cfg = {"shared_dirs": {"A": str(self.a), "B": str(self.b), "RO": str(self.ro)},
                    "writable_dirs": ["A", "B"]}

    def fails(self, code, fn, *args):
        with self.assertRaises(ops.FileError) as c:
            fn(self.cfg, *args)
        self.assertEqual(c.exception.code, code)

    def link(self, name, target):
        try:
            os.symlink(target, self.a / name)
        except OSError:
            self.skipTest("links not available")

    def test_read_only(self):
        self.fails(403, ops.rename, "RO", "fixed.txt", "x")
        self.fails(403, ops.delete, "RO", "fixed.txt")
        self.fails(403, ops.move, "RO", "fixed.txt", "A", "")
        self.fails(403, ops.copy, "A", "one.txt", "RO", "")
        self.fails(403, ops.empty_trash, "RO")
        ops.copy(self.cfg, "RO", "fixed.txt", "A", "")
        self.assertEqual((self.a / "fixed.txt").read_text(), "fixed")
        del self.cfg["writable_dirs"]
        self.fails(403, ops.delete, "A", "one.txt")

    def test_folders_with_the_keys(self):
        home = self.out
        (home / ".ssh").mkdir()
        (home / "Documents").mkdir()
        (home / "Documents" / "a.txt").write_text("a")
        agent = home / ".config" / "homelhub-agent" / "config.json"
        with mock.patch.dict(os.environ, {"HOME": str(home), "USERPROFILE": str(home), "XDG_CONFIG_HOME": ""}):
            for bad in (home, home.parent, home.anchor, home / ".ssh", home / ".config", agent.parent, "~"):
                self.assertTrue(why_closed(bad, agent), bad)
            self.assertIsNone(why_closed(home / "Documents", agent))
            self.assertTrue(why_closed(agent.parent / "modules" / "x", agent))
            self.assertIsNone(why_closed(self.a, self.a.parent / "config.json"))
            self.assertTrue(why_closed(self.a, self.a / "config.json"))     # wherever the configuration is
            cfg = Config(agent, {"shared_dirs": {"Home": str(home), "Doc": str(home / "Documents")}, "writable_dirs": ["Home", "Doc"]})
            self.cfg = cfg
            self.fails(403, ops.resolve, "Home", "Documents/a.txt")
            self.fails(403, ops.delete, "Home", "Documents/a.txt")
            self.fails(403, ops.copy, "Home", ".ssh", "Doc", "")
            self.fails(403, ops.move, "Doc", "a.txt", "Home", "")
            self.assertTrue(ops.resolve(cfg, "Doc", "a.txt"))
            link = home / "Documents" / "loop"
            try:
                os.symlink(home, link)
            except OSError:
                return
            self.assertTrue(why_closed(link, agent))

    def test_paths(self):
        for rel in ("../outside/secret.txt", "dir/../../outside/secret.txt"):
            self.fails(403, ops.delete, "A", rel)
            self.fails(403, ops.copy, "A", rel, "B", "")
        self.fails(403, ops.move, "A", "one.txt", "B", "../outside")
        for rel in ("", ".", "/", ".."):
            self.fails(400, ops.delete, "A", rel)
        for name in ("", "..", "a/b", "a\\b", ops.TRASH, ops.TRASH.upper()):
            self.fails(400, ops.rename, "A", "one.txt", name)
        self.assertTrue((self.out / "secret.txt").exists())

    def test_rename_and_move_without_overwriting(self):
        (self.a / "two.txt").write_text("two")
        (self.b / "one.txt").write_text("other")
        self.fails(409, ops.rename, "A", "one.txt", "two.txt")
        self.fails(409, ops.move, "A", "one.txt", "B", "")
        self.fails(400, ops.move, "A", "dir", "A", "dir/sub")
        self.fails(400, ops.copy, "A", "dir", "A", "dir")
        ops.rename(self.cfg, "A", "one.txt", "three.txt")
        ops.move(self.cfg, "A", "three.txt", "B", "")
        self.assertEqual((self.b / "three.txt").read_text(), "one")
        self.assertEqual((self.b / "one.txt").read_text(), "other")

    def test_copy(self):
        self.assertEqual(ops.copy(self.cfg, "A", "one.txt", "A", ""), {"name": "one (1).txt"})
        self.link("dir/escape", self.out)
        ops.copy(self.cfg, "A", "dir", "B", "")
        self.assertEqual((self.b / "dir/sub/Perché.txt").read_text(), "two")
        self.assertFalse(os.path.lexists(self.b / "dir/escape"))

    def test_link(self):
        self.link("escape", self.out)
        self.fails(403, ops.copy, "A", "escape", "B", "")
        self.fails(403, ops.delete, "A", "escape/secret.txt")
        ops.delete(self.cfg, "A", "escape")
        ops.empty_trash(self.cfg, "A")
        self.assertFalse(os.path.lexists(self.a / "escape"))
        self.assertTrue((self.out / "secret.txt").exists())

    def test_trash(self):
        ops.delete(self.cfg, "A", "dir/sub/Perché.txt")
        ops.delete(self.cfg, "A", "dir")
        ops.delete(self.cfg, "A", "one.txt")
        items = {i["name"]: i for i in ops.trash_list(self.cfg, "A")["items"]}
        self.assertEqual(set(items), {"Perché.txt", "dir", "one.txt"})
        self.assertEqual(os.listdir(self.a), [ops.TRASH])
        self.fails(403, ops.search, "A", ops.TRASH, "one")
        self.fails(403, ops.delete, "A", ops.TRASH)
        self.fails(400, ops.restore, "A", "../..")
        (self.a / "one.txt").write_text("new")
        self.assertEqual(ops.restore(self.cfg, "A", items["one.txt"]["id"]), {"path": "one (1).txt"})
        ops.restore(self.cfg, "A", items["Perché.txt"]["id"])      # its folder is no longer there
        self.assertEqual((self.a / "dir/sub/Perché.txt").read_text(), "two")
        self.assertEqual((self.a / "one.txt").read_text(), "new")
        ops.empty_trash(self.cfg, "A")
        self.assertEqual(ops.trash_list(self.cfg, "A")["items"], [])
        self.assertTrue((self.a / "one.txt").exists())

    def test_nested_shared_folder(self):
        self.cfg["shared_dirs"]["Sub"] = str(self.a / "dir" / "sub")
        for fn, args in ((ops.delete, ()), (ops.rename, ("x",)), (ops.move, ("B", ""))):
            self.fails(409, fn, "A", "dir", *args)

    def test_another_disk(self):
        real = os.rename

        def rename(src, dst):
            if not Path(src).name.endswith(".part"):
                raise OSError(errno.EXDEV, "another disk")
            real(src, dst)

        with mock.patch.object(ops.os, "rename", rename):
            ops.move(self.cfg, "A", "dir", "B", "")
            self.assertFalse((self.a / "dir").exists())
            self.assertEqual((self.b / "dir/sub/Perché.txt").read_text(), "two")
            # Failed copy: the original stays and no pieces are left.
            with mock.patch.object(ops.shutil, "copyfile", side_effect=OSError(errno.ENOSPC, "full")):
                self.fails(507, ops.move, "B", "dir", "A", "")
                self.fails(507, ops.delete, "B", "dir")
        self.assertTrue((self.b / "dir/sub/Perché.txt").exists())
        self.assertEqual(sorted(os.listdir(self.a)), ["one.txt"])
        self.assertEqual(ops.trash_list(self.cfg, "B")["items"], [])

    def test_search(self):
        r = ops.search(self.cfg, "A", "", "PERCHE\u0301")
        self.assertEqual([(i["parent"], i["name"]) for i in r["items"]], [("dir/sub", "Perché.txt")])
        self.fails(400, ops.search, "A", "", " ")
        self.link("loop", self.a)
        with mock.patch.object(ops, "MAX_RESULTS", 1):
            r = ops.search(self.cfg, "A", "", "t")
        self.assertEqual((len(r["items"]), r["truncated"]), (1, True))

    def test_thumbnail(self):
        try:
            from PIL import Image
        except ImportError:
            self.fails(501, ops.thumb, "A", "one.txt")
            return
        Image.new("RGBA", (1000, 500), (255, 0, 0, 128)).save(self.a / "x.png")
        self.assertTrue(ops.thumb(self.cfg, "A", "x.png").startswith(b"\xff\xd8"))
        self.fails(415, ops.thumb, "A", "one.txt")


if __name__ == "__main__":
    unittest.main()
