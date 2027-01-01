"""Dalla radice del repository: python -m unittest discover -s agent"""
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
        self.a, self.b, self.ro, self.out = (t / n for n in ("a", "b", "ro", "fuori"))
        for d in (self.a, self.b, self.ro, self.out):
            d.mkdir()
        (self.out / "segreto.txt").write_text("segreto")
        (self.a / "uno.txt").write_text("uno")
        (self.a / "dir" / "sub").mkdir(parents=True)
        (self.a / "dir" / "sub" / "Perché.txt").write_text("due")
        (self.ro / "fisso.txt").write_text("fisso")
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
            self.skipTest("collegamenti non disponibili")

    def test_sola_lettura(self):
        self.fails(403, ops.rename, "RO", "fisso.txt", "x")
        self.fails(403, ops.delete, "RO", "fisso.txt")
        self.fails(403, ops.move, "RO", "fisso.txt", "A", "")
        self.fails(403, ops.copy, "A", "uno.txt", "RO", "")
        self.fails(403, ops.empty_trash, "RO")
        ops.copy(self.cfg, "RO", "fisso.txt", "A", "")
        self.assertEqual((self.a / "fisso.txt").read_text(), "fisso")
        del self.cfg["writable_dirs"]
        self.fails(403, ops.delete, "A", "uno.txt")

    def test_cartelle_con_le_chiavi(self):
        home = self.out
        (home / ".ssh").mkdir()
        (home / "Documenti").mkdir()
        (home / "Documenti" / "a.txt").write_text("a")
        agent = home / ".config" / "homelhub-agent" / "config.json"
        with mock.patch.dict(os.environ, {"HOME": str(home), "USERPROFILE": str(home), "XDG_CONFIG_HOME": ""}):
            for bad in (home, home.parent, home.anchor, home / ".ssh", home / ".config", agent.parent, "~"):
                self.assertTrue(why_closed(bad, agent), bad)
            self.assertIsNone(why_closed(home / "Documenti", agent))
            self.assertTrue(why_closed(agent.parent / "modules" / "x", agent))
            self.assertIsNone(why_closed(self.a, self.a.parent / "config.json"))
            self.assertTrue(why_closed(self.a, self.a / "config.json"))     # ovunque stia la configurazione
            cfg = Config(agent, {"shared_dirs": {"Home": str(home), "Doc": str(home / "Documenti")}, "writable_dirs": ["Home", "Doc"]})
            self.cfg = cfg
            self.fails(403, ops.resolve, "Home", "Documenti/a.txt")
            self.fails(403, ops.delete, "Home", "Documenti/a.txt")
            self.fails(403, ops.copy, "Home", ".ssh", "Doc", "")
            self.fails(403, ops.move, "Doc", "a.txt", "Home", "")
            self.assertTrue(ops.resolve(cfg, "Doc", "a.txt"))
            link = home / "Documenti" / "giro"
            try:
                os.symlink(home, link)
            except OSError:
                return
            self.assertTrue(why_closed(link, agent))

    def test_percorsi(self):
        for rel in ("../fuori/segreto.txt", "dir/../../fuori/segreto.txt"):
            self.fails(403, ops.delete, "A", rel)
            self.fails(403, ops.copy, "A", rel, "B", "")
        self.fails(403, ops.move, "A", "uno.txt", "B", "../fuori")
        for rel in ("", ".", "/", ".."):
            self.fails(400, ops.delete, "A", rel)
        for name in ("", "..", "a/b", "a\\b", ops.TRASH, ops.TRASH.upper()):
            self.fails(400, ops.rename, "A", "uno.txt", name)
        self.assertTrue((self.out / "segreto.txt").exists())

    def test_rinomina_e_sposta_senza_sovrascrivere(self):
        (self.a / "due.txt").write_text("due")
        (self.b / "uno.txt").write_text("altro")
        self.fails(409, ops.rename, "A", "uno.txt", "due.txt")
        self.fails(409, ops.move, "A", "uno.txt", "B", "")
        self.fails(400, ops.move, "A", "dir", "A", "dir/sub")
        self.fails(400, ops.copy, "A", "dir", "A", "dir")
        ops.rename(self.cfg, "A", "uno.txt", "tre.txt")
        ops.move(self.cfg, "A", "tre.txt", "B", "")
        self.assertEqual((self.b / "tre.txt").read_text(), "uno")
        self.assertEqual((self.b / "uno.txt").read_text(), "altro")

    def test_copia(self):
        self.assertEqual(ops.copy(self.cfg, "A", "uno.txt", "A", ""), {"name": "uno (1).txt"})
        self.link("dir/fuga", self.out)
        ops.copy(self.cfg, "A", "dir", "B", "")
        self.assertEqual((self.b / "dir/sub/Perché.txt").read_text(), "due")
        self.assertFalse(os.path.lexists(self.b / "dir/fuga"))

    def test_collegamento(self):
        self.link("fuga", self.out)
        self.fails(403, ops.copy, "A", "fuga", "B", "")
        self.fails(403, ops.delete, "A", "fuga/segreto.txt")
        ops.delete(self.cfg, "A", "fuga")
        ops.empty_trash(self.cfg, "A")
        self.assertFalse(os.path.lexists(self.a / "fuga"))
        self.assertTrue((self.out / "segreto.txt").exists())

    def test_cestino(self):
        ops.delete(self.cfg, "A", "dir/sub/Perché.txt")
        ops.delete(self.cfg, "A", "dir")
        ops.delete(self.cfg, "A", "uno.txt")
        items = {i["name"]: i for i in ops.trash_list(self.cfg, "A")["items"]}
        self.assertEqual(set(items), {"Perché.txt", "dir", "uno.txt"})
        self.assertEqual(os.listdir(self.a), [ops.TRASH])
        self.fails(403, ops.search, "A", ops.TRASH, "uno")
        self.fails(403, ops.delete, "A", ops.TRASH)
        self.fails(400, ops.restore, "A", "../..")
        (self.a / "uno.txt").write_text("nuovo")
        self.assertEqual(ops.restore(self.cfg, "A", items["uno.txt"]["id"]), {"path": "uno (1).txt"})
        ops.restore(self.cfg, "A", items["Perché.txt"]["id"])      # la sua cartella non c'e' piu'
        self.assertEqual((self.a / "dir/sub/Perché.txt").read_text(), "due")
        self.assertEqual((self.a / "uno.txt").read_text(), "nuovo")
        ops.empty_trash(self.cfg, "A")
        self.assertEqual(ops.trash_list(self.cfg, "A")["items"], [])
        self.assertTrue((self.a / "uno.txt").exists())

    def test_cartella_condivisa_annidata(self):
        self.cfg["shared_dirs"]["Sub"] = str(self.a / "dir" / "sub")
        for fn, args in ((ops.delete, ()), (ops.rename, ("x",)), (ops.move, ("B", ""))):
            self.fails(409, fn, "A", "dir", *args)

    def test_altro_disco(self):
        real = os.rename

        def rename(src, dst):
            if not Path(src).name.endswith(".part"):
                raise OSError(errno.EXDEV, "altro disco")
            real(src, dst)

        with mock.patch.object(ops.os, "rename", rename):
            ops.move(self.cfg, "A", "dir", "B", "")
            self.assertFalse((self.a / "dir").exists())
            self.assertEqual((self.b / "dir/sub/Perché.txt").read_text(), "due")
            # Copia fallita: l'originale resta e non rimangono pezzi.
            with mock.patch.object(ops.shutil, "copyfile", side_effect=OSError(errno.ENOSPC, "pieno")):
                self.fails(507, ops.move, "B", "dir", "A", "")
                self.fails(507, ops.delete, "B", "dir")
        self.assertTrue((self.b / "dir/sub/Perché.txt").exists())
        self.assertEqual(sorted(os.listdir(self.a)), ["uno.txt"])
        self.assertEqual(ops.trash_list(self.cfg, "B")["items"], [])

    def test_ricerca(self):
        r = ops.search(self.cfg, "A", "", "PERCHE\u0301")
        self.assertEqual([(i["parent"], i["name"]) for i in r["items"]], [("dir/sub", "Perché.txt")])
        self.fails(400, ops.search, "A", "", " ")
        self.link("giro", self.a)
        with mock.patch.object(ops, "MAX_RESULTS", 1):
            r = ops.search(self.cfg, "A", "", "i")
        self.assertEqual((len(r["items"]), r["truncated"]), (1, True))

    def test_miniatura(self):
        try:
            from PIL import Image
        except ImportError:
            self.fails(501, ops.thumb, "A", "uno.txt")
            return
        Image.new("RGBA", (1000, 500), (255, 0, 0, 128)).save(self.a / "x.png")
        self.assertTrue(ops.thumb(self.cfg, "A", "x.png").startswith(b"\xff\xd8"))
        self.fails(415, ops.thumb, "A", "uno.txt")


if __name__ == "__main__":
    unittest.main()
