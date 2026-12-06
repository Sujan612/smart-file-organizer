"""Run from the backend folder:  python -m unittest discover -s tests -v"""

import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

BACKEND = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(BACKEND))

from sfo import engine, rules  # noqa: E402
from sfo.engine import EngineError  # noqa: E402
from sfo.service import Job, Service, ServiceError  # noqa: E402
from sfo.storage import ConfigStore, HistoryStore, validate_config  # noqa: E402


def make_ruleset(custom=None, ignored=None, unknown="others"):
    return rules.RuleSet(rules.load_default_map(), custom or {}, ignored if ignored is not None
                         else rules.DEFAULT_IGNORED_EXTENSIONS, unknown)


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


class TempCase(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name) / "Downloads"
        self.root.mkdir()
        self.data = Path(self._tmp.name) / "appdata"
        self.data.mkdir()

    def touch(self, rel, content=None):
        p = self.root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes((content if content is not None else rel).encode())
        return p

    def service(self):
        return Service(self.data)

    def listing(self):
        return sorted(str(p.relative_to(self.root)).replace(os.sep, "/")
                      for p in self.root.rglob("*") if p.is_file())


# --------------------------------------------------------------------------- #
class TestExtensions(unittest.TestCase):
    def test_original_bug_tar_gz(self):
        # the exact case from the original test.py
        c = make_ruleset().classify("forge-ai-chat.tar.gz")
        self.assertEqual((c.category, c.stem, c.ext), ("Archives", "forge-ai-chat", ".tar.gz"))

    def test_all_compound_defaults(self):
        rs = make_ruleset()
        for name in ["a.tar.bz2", "a.tar.xz", "a.tar.zst", "a.tgz", "a.tbz2"]:
            self.assertEqual(rs.classify(name).category, "Archives", name)

    def test_case_insensitive(self):
        rs = make_ruleset()
        self.assertEqual(rs.classify("PHOTO.JPG").category, "Images")
        self.assertEqual(rs.classify("Backup.TAR.GZ").category, "Archives")
        self.assertEqual(rs.classify("Backup.TAR.GZ").ext, ".TAR.GZ")   # original case kept

    def test_many_dots_and_versions(self):
        rs = make_ruleset()
        self.assertEqual(rs.classify("my.report.v2.final.pdf").category, "Documents")
        self.assertEqual(rs.classify("1.5.2.zip").category, "Archives")
        self.assertIsNone(rs.classify("release-1.5").category)             # '.5' unknown

    def test_dotfiles_and_no_extension(self):
        rs = make_ruleset()
        for name in [".gitignore", ".bashrc", "Makefile", "README", "..hidden", "name."]:
            c = rs.classify(name)
            self.assertIsNone(c.category, name)
            self.assertEqual(c.ext, "", name)
        self.assertEqual(rs.classify(".config.json").category, "Data")

    def test_double_dot_and_odd_names(self):
        rs = make_ruleset()
        c = rs.classify("a..txt")
        self.assertEqual((c.category, c.stem), ("Documents", "a."))
        self.assertEqual(rs.classify("   .png").category, "Images")        # name is spaces + .png
        self.assertEqual(rs.classify("नेपाली फाइल.pdf").category, "Documents")

    def test_ignored_and_system(self):
        rs = make_ruleset()
        self.assertEqual(rs.classify("movie.mp4.crdownload").ignored_reason, "ignored_type")
        self.assertEqual(rs.classify("x.tmp").ignored_reason, "ignored_type")
        self.assertEqual(rs.classify("desktop.ini").ignored_reason, "system_file")
        self.assertEqual(rs.classify("Thumbs.db").ignored_reason, "system_file")

    def test_custom_rules_override_and_extend(self):
        rs = make_ruleset({".pdf": "Reading", ".xyz": "Special"})
        self.assertEqual(rs.classify("a.pdf").category, "Reading")
        self.assertEqual(rs.classify("a.XYZ").category, "Special")

    def test_custom_category_case_is_canonicalized(self):
        rs = make_ruleset({".abc": "images"})
        self.assertEqual(rs.classify("a.abc").category, "Images")

    def test_longest_match_wins(self):
        rs = make_ruleset({".gz": "Gzip"})
        self.assertEqual(rs.classify("x.tar.gz").category, "Archives")
        self.assertEqual(rs.classify("x.gz").category, "Gzip")

    def test_validation(self):
        bad_cats = ["", "  ", "a/b", "a\\b", "..", ".", "con", "NUL.txt", "x" * 65, "bad:", "trail.", "q?"]
        for c in bad_cats:
            with self.assertRaises(rules.RuleError, msg=repr(c)):
                rules.validate_category_name(c)
        for e in ["", ".", "a b", "a/b", "..x", "x..", ".a.b.c.d", 5]:
            with self.assertRaises(rules.RuleError, msg=repr(e)):
                rules.normalize_extension(e)
        self.assertEqual(rules.normalize_extension("JPG"), ".jpg")
        self.assertEqual(rules.normalize_extension(" .Tar.GZ "), ".tar.gz")

    def test_original_json_map_fully_preserved(self):
        original_path = Path("/mnt/project/extension_to_category.json")
        if not original_path.exists():
            self.skipTest("original map not available")
        with open(original_path, encoding="utf-8") as fh:
            original = json.load(fh)
        current = rules.load_default_map()
        self.assertGreaterEqual(len(current), len(original))
        for ext, cat in original.items():
            self.assertEqual(current[ext], cat, ext)


# --------------------------------------------------------------------------- #
class TestPlanning(TempCase):
    def plan(self, **kw):
        rs = kw.pop("rules", make_ruleset())
        return engine.build_plan(str(self.root), rs, kw.pop("recursive", False), kw.pop("hidden", True))

    def test_basic_categories(self):
        for n in ["a.jpg", "b.PDF", "c.mp3", "d.zip", "e.py", "f.unknownext", "g"]:
            self.touch(n)
        plan = self.plan()
        got = {m.name: m.category for m in plan.moves}
        self.assertEqual(got, {"a.jpg": "Images", "b.PDF": "Documents", "c.mp3": "Music", "d.zip": "Archives",
                               "e.py": "Python", "f.unknownext": "Others", "g": "Others"})

    def test_unknown_skip_mode(self):
        self.touch("a.jpg"); self.touch("weird.qqq")
        plan = self.plan(rules=make_ruleset(unknown="skip"))
        self.assertEqual([m.name for m in plan.moves], ["a.jpg"])
        self.assertEqual(plan.skipped_counts, {"unknown_type": 1})

    def test_hidden_ignored_symlink_and_dirs(self):
        self.touch("a.jpg"); self.touch(".secret.txt"); self.touch("dl.crdownload"); self.touch("desktop.ini")
        (self.root / "SomeDir").mkdir()
        self.touch("SomeDir/inner.png")
        os.symlink(self.root / "a.jpg", self.root / "link.jpg")
        plan = self.plan()
        self.assertEqual([m.name for m in plan.moves], ["a.jpg"])
        self.assertEqual(plan.skipped_counts, {"hidden": 1, "ignored_type": 1, "system_file": 1, "symlink": 1})

    def test_hidden_files_included_when_setting_off(self):
        self.touch(".notes.txt")
        self.assertEqual([m.name for m in self.plan(hidden=False).moves], [".notes.txt"])

    def test_windows_hidden_attribute(self):
        p = self.touch("a.jpg")
        real = os.DirEntry.stat if hasattr(os.DirEntry, "stat") else None
        self.assertIsNotNone(real)
        self.assertTrue(engine._is_hidden("a.jpg", mock.Mock(st_file_attributes=0x2)))
        self.assertTrue(engine._is_hidden("a.jpg", mock.Mock(st_file_attributes=0x4)))
        self.assertFalse(engine._is_hidden("a.jpg", mock.Mock(st_file_attributes=0x20)))
        self.assertFalse(engine._is_hidden("a.jpg", os.stat(p)))

    def test_collision_with_existing_file_in_destination(self):
        self.touch("Images/photo.png", "OLD")
        self.touch("photo.png", "NEW")
        plan = self.plan()
        self.assertEqual(os.path.basename(plan.moves[0].dest), "photo (1).png")
        self.assertTrue(plan.moves[0].renamed)

    def test_collision_compound_extension_keeps_extension(self):
        self.touch("Archives/x.tar.gz", "OLD"); self.touch("x.tar.gz", "NEW")
        self.assertEqual(os.path.basename(self.plan().moves[0].dest), "x (1).tar.gz")

    def test_collision_between_sources_recursive(self):
        self.touch("a.png", "1"); self.touch("sub1/a.png", "2"); self.touch("sub2/deep/a.png", "3")
        names = sorted(os.path.basename(m.dest) for m in self.plan(recursive=True).moves)
        self.assertEqual(names, ["a (1).png", "a (2).png", "a.png"])

    def test_recursive_prunes_organized_and_dev_folders(self):
        self.touch("Images/old.png"); self.touch("node_modules/x/y.js"); self.touch(".git/objects/z.txt")
        self.touch("Projects/__pycache__/m.py"); self.touch("Projects/notes.txt"); self.touch("top.png")
        got = sorted(m.name for m in self.plan(recursive=True).moves)
        self.assertEqual(got, ["notes.txt", "top.png"])

    def test_nested_category_named_folder_is_not_pruned(self):
        self.touch("Projects/Images/shot.png")
        self.assertEqual([m.name for m in self.plan(recursive=True).moves], ["shot.png"])

    def test_non_recursive_ignores_subfolders(self):
        self.touch("sub/a.png"); self.touch("b.png")
        self.assertEqual([m.name for m in self.plan().moves], ["b.png"])

    def test_category_name_taken_by_a_file_is_blocked_not_crashing(self):
        self.touch("Images", "i am a file")      # extension-less file named like a category
        self.touch("a.png"); self.touch("b.pdf")
        plan = self.plan()
        self.assertEqual(sorted(m.name for m in plan.moves), ["Images", "b.pdf"])  # a.png blocked
        self.assertEqual(plan.skipped_counts, {"blocked": 1})

    def test_unicode_and_spaces(self):
        self.touch("मेरो फोटो 1.JPG"); self.touch("my résumé (final).docx")
        got = {m.name: m.category for m in self.plan().moves}
        self.assertEqual(got, {"मेरो फोटो 1.JPG": "Images", "my résumé (final).docx": "Documents"})

    def test_deterministic_order(self):
        for n in ["b.png", "a.png", "C.png"]:
            self.touch(n)
        self.assertEqual([m.name for m in self.plan().moves], ["a.png", "b.png", "C.png"])

    def test_cancel_during_planning(self):
        self.touch("a.png")
        with self.assertRaises(EngineError) as cm:
            engine.build_plan(str(self.root), make_ruleset(), False, True, lambda: True)
        self.assertEqual(cm.exception.code, "cancelled")

    def test_unreadable_subfolder_is_reported_and_skipped(self):
        self.touch("ok.png"); self.touch("locked/x.png")
        real = os.scandir
        def fake(path):
            if str(path).endswith("locked"):
                raise PermissionError("nope")
            return real(path)
        with mock.patch("sfo.engine.os.scandir", side_effect=fake):
            plan = self.plan(recursive=True)
        self.assertEqual([m.name for m in plan.moves], ["ok.png"])
        self.assertEqual(plan.skipped_counts, {"unreadable": 1})


# --------------------------------------------------------------------------- #
class TestRootValidation(TempCase):
    def test_errors(self):
        cases = [("", "invalid_folder"), (None, "invalid_folder"), (str(self.root / "nope"), "folder_not_found"),
                 (os.path.abspath(os.sep), "protected_folder"), ("/usr/bin", "protected_folder"),
                 ("/etc", "protected_folder"), ("/tmp", "protected_folder"), ("/home", "protected_folder")]
        for value, code in cases:
            with self.assertRaises(EngineError, msg=repr(value)) as cm:
                engine.validate_root(value)
            self.assertEqual(cm.exception.code, code, repr(value))
        f = self.touch("file.txt")
        with self.assertRaises(EngineError) as cm:
            engine.validate_root(str(f))
        self.assertEqual(cm.exception.code, "not_a_folder")

    def test_accepts_normal_folder_with_quotes_and_spaces(self):
        d = self.root / "My Folder"; d.mkdir()
        self.assertEqual(engine.validate_root(f'  "{d}"  '), str(d))

    @unittest.skipIf(os.geteuid() == 0 if hasattr(os, "geteuid") else True, "root ignores permissions")
    def test_read_only_folder(self):
        d = self.root / "ro"; d.mkdir(); d.chmod(0o500)
        self.addCleanup(lambda: d.chmod(0o700))
        with self.assertRaises(EngineError) as cm:
            engine.validate_root(str(d))
        self.assertEqual(cm.exception.code, "no_permission")


# --------------------------------------------------------------------------- #
class TestOrganizeAndUndo(TempCase):
    def organize(self, svc=None, **params):
        svc = svc or self.service()
        return svc, svc.call("organize", {"folder": str(self.root), **params}, Job(1, lambda e: None))

    def test_end_to_end_and_content_integrity(self):
        files = {"a.jpg": "img", "b.pdf": "doc", "c.tar.gz": "arc", "d.unknown": "oth", "e.PNG": "img2"}
        for n, c in files.items():
            self.touch(n, c)
        before = {n: sha(self.root / n) for n in files}
        _, res = self.organize()
        self.assertEqual((res["moved"], res["failed"]), (5, 0))
        self.assertEqual(self.listing(), ["Archives/c.tar.gz", "Documents/b.pdf", "Images/a.jpg", "Images/e.PNG",
                                          "Others/d.unknown"])
        for n, cat in [("a.jpg", "Images"), ("b.pdf", "Documents"), ("c.tar.gz", "Archives"),
                       ("d.unknown", "Others"), ("e.PNG", "Images")]:
            self.assertEqual(sha(self.root / cat / n), before[n])

    def test_idempotent_second_run(self):
        self.touch("a.jpg")
        svc, _ = self.organize()
        _, again = self.organize(svc)
        self.assertEqual(again["moved"], 0)
        self.assertEqual(self.listing(), ["Images/a.jpg"])

    def test_never_overwrites(self):
        self.touch("Images/p.png", "OLD"); self.touch("p.png", "NEW")
        self.organize()
        self.assertEqual((self.root / "Images/p.png").read_text(), "OLD")
        self.assertEqual((self.root / "Images/p (1).png").read_text(), "NEW")

    def test_undo_restores_everything_and_removes_created_dirs(self):
        for n in ["a.jpg", "b.pdf", "c.zip"]:
            self.touch(n)
        svc, res = self.organize()
        out = svc.call("undo", {"id": res["id"]}, Job(2, lambda e: None))
        self.assertEqual((out["restored"], out["failed"], out["missing"]), (3, 0, 0))
        self.assertEqual(self.listing(), ["a.jpg", "b.pdf", "c.zip"])
        self.assertEqual(sorted(p.name for p in self.root.iterdir()), ["a.jpg", "b.pdf", "c.zip"])
        self.assertTrue(svc.history.get(res["id"])["undone"])

    def test_undo_keeps_preexisting_category_folder(self):
        self.touch("Images/keep.png"); self.touch("new.png")
        svc, res = self.organize()
        svc.call("undo", {"id": res["id"]}, Job(2, lambda e: None))
        self.assertTrue((self.root / "Images/keep.png").exists())
        self.assertTrue((self.root / "new.png").exists())

    def test_double_undo_rejected(self):
        self.touch("a.jpg")
        svc, res = self.organize()
        svc.call("undo", {"id": res["id"]}, Job(2, lambda e: None))
        with self.assertRaises(EngineError) as cm:
            svc.call("undo", {"id": res["id"]}, Job(3, lambda e: None))
        self.assertEqual(cm.exception.code, "already_undone")

    def test_undo_when_original_spot_is_taken_does_not_overwrite(self):
        self.touch("a.jpg", "ORIGINAL")
        svc, res = self.organize()
        self.touch("a.jpg", "NEWER")                       # user created a new file in the old spot
        svc.call("undo", {"id": res["id"]}, Job(2, lambda e: None))
        self.assertEqual((self.root / "a.jpg").read_text(), "NEWER")
        self.assertEqual((self.root / "a (restored 1).jpg").read_text(), "ORIGINAL")

    def test_undo_when_file_was_deleted_afterwards(self):
        self.touch("a.jpg"); self.touch("b.jpg")
        svc, res = self.organize()
        (self.root / "Images/a.jpg").unlink()
        out = svc.call("undo", {"id": res["id"]}, Job(2, lambda e: None))
        self.assertEqual((out["restored"], out["missing"]), (1, 1))
        self.assertTrue(out["complete"])

    def test_undo_unknown_id(self):
        with self.assertRaises(ServiceError) as cm:
            self.service().call("undo", {"id": "nope"}, Job(1, lambda e: None))
        self.assertEqual(cm.exception.code, "not_found")

    def test_undo_recursive_restores_nested_locations(self):
        self.touch("a.png", "1"); self.touch("sub/a.png", "2"); self.touch("sub/deep/n.txt", "3")
        svc, res = self.organize(include_subfolders=True)
        self.assertEqual(res["moved"], 3)
        svc.call("undo", {"id": res["id"]}, Job(2, lambda e: None))
        self.assertEqual(self.listing(), ["a.png", "sub/a.png", "sub/deep/n.txt"])
        self.assertEqual((self.root / "sub/a.png").read_text(), "2")

    def test_one_failing_file_does_not_stop_the_run(self):
        for n in ["a.jpg", "b.jpg", "c.jpg"]:
            self.touch(n)
        real = shutil.move
        def flaky(src, dst):
            if src.endswith("b.jpg"):
                raise PermissionError("locked")
            return real(src, dst)
        plan = engine.build_plan(str(self.root), make_ruleset(), False)
        saved = []
        res = engine.execute_plan(plan, saved.append, mover=flaky)
        self.assertEqual((res["entry"]["moved"], res["entry"]["failed"]), (2, 1))
        self.assertIn("Permission denied", res["errors"][0]["error"])
        self.assertTrue((self.root / "b.jpg").exists())
        self.assertEqual(len(res["entry"]["moves"]), 2)
        self.assertTrue(saved)                              # journal written

    def test_file_deleted_between_preview_and_move(self):
        self.touch("a.jpg"); self.touch("b.jpg")
        plan = engine.build_plan(str(self.root), make_ruleset(), False)
        (self.root / "a.jpg").unlink()
        res = engine.execute_plan(plan, lambda e: None)
        self.assertEqual((res["entry"]["moved"], res["entry"]["failed"]), (1, 1))

    def test_destination_appears_after_planning(self):
        self.touch("p.png", "NEW")
        plan = engine.build_plan(str(self.root), make_ruleset(), False)
        self.touch("Images/p.png", "RACE")
        engine.execute_plan(plan, lambda e: None)
        self.assertEqual((self.root / "Images/p.png").read_text(), "RACE")
        self.assertEqual((self.root / "Images/p (1).png").read_text(), "NEW")

    def test_cancel_mid_run_keeps_undo_journal(self):
        for i in range(20):
            self.touch(f"f{i:02}.jpg")
        svc = self.service()
        job = Job(1, lambda e: None)
        calls = {"n": 0}
        real_progress = job.progress
        def progress(phase):
            inner = real_progress(phase)
            def f(done, total, current):
                calls["n"] += 1
                if done == 7:
                    job.cancel_event.set()
                inner(done, total, current)
            return f
        job.progress = progress
        res = svc.call("organize", {"folder": str(self.root)}, job)
        self.assertTrue(res["cancelled"])
        # cancel is requested while file #7 is being reported; that file finishes, then the run stops
        self.assertEqual(res["moved"], 8)
        self.assertEqual(len(list((self.root / "Images").iterdir())), 8)
        out = svc.call("undo", {"id": res["id"]}, Job(2, lambda e: None))
        self.assertEqual(out["restored"], 8)
        self.assertEqual(len([p for p in self.root.iterdir() if p.is_file()]), 20)

    def test_progress_events_end_with_total(self):
        for i in range(30):
            self.touch(f"f{i}.txt")
        events = []
        svc = self.service()
        svc.call("organize", {"folder": str(self.root)}, Job(9, events.append))
        self.assertTrue(events)
        self.assertEqual((events[-1]["done"], events[-1]["total"]), (30, 30))
        self.assertTrue(all(e["event"] == "progress" and e["id"] == 9 for e in events))

    def test_nothing_to_do(self):
        _, res = self.organize()
        self.assertEqual(res["moved"], 0)
        self.assertFalse(res["can_undo"])
        self.assertEqual(self.service().call("get_history", {})["entries"], [])

    def test_category_blocked_by_file_reports_and_continues(self):
        self.touch("Images", "file"); self.touch("a.png"); self.touch("b.pdf")
        _, res = self.organize()
        self.assertEqual(res["moved"], 2)           # b.pdf + the extension-less 'Images' file
        self.assertEqual(res["skipped"], 1)

    def test_large_folder_performance(self):
        for i in range(3000):
            (self.root / f"file{i}.{['jpg', 'pdf', 'mp3', 'zip', 'txt', 'xyz'][i % 6]}").write_bytes(b"x")
        svc = self.service()
        t = time.time()
        a = svc.call("analyze", {"folder": str(self.root)}, Job(1, lambda e: None))
        self.assertEqual(a["total_count"], 3000)
        self.assertTrue(a["items_truncated"]); self.assertEqual(len(a["items"]), 1000)
        r = svc.call("organize", {"folder": str(self.root)}, Job(2, lambda e: None))
        u = svc.call("undo", {"id": r["id"]}, Job(3, lambda e: None))
        elapsed = time.time() - t
        self.assertEqual((r["moved"], u["restored"]), (3000, 3000))
        self.assertLess(elapsed, 20)
        self.assertEqual(len(list(self.root.iterdir())), 3000)

    def test_analyze_matches_organize(self):
        for n in ["a.jpg", "b.jpg", "c.pdf", "d.xyz", ".h", "e.tmp"]:
            self.touch(n)
        svc = self.service()
        a = svc.call("analyze", {"folder": str(self.root)}, Job(1, lambda e: None))
        self.assertEqual(a["total_count"], 4)
        self.assertEqual(a["skipped_counts"], {"hidden": 1, "ignored_type": 1})
        self.assertEqual({c["category"]: c["count"] for c in a["categories"]},
                         {"Images": 2, "Documents": 1, "Others": 1})
        self.assertEqual(self.listing().count("a.jpg"), 1)                 # analyze moved nothing
        r = svc.call("organize", {"folder": str(self.root)}, Job(2, lambda e: None))
        self.assertEqual(r["moved"], a["total_count"])


# --------------------------------------------------------------------------- #
class TestStorage(TempCase):
    def test_defaults_and_roundtrip(self):
        store = ConfigStore(self.data)
        cfg = store.load()
        self.assertFalse(cfg["include_subfolders"])
        cfg = store.update({"theme": "dark", "custom_rules": {"XYZ": "Stuff"}})
        self.assertEqual(ConfigStore(self.data).load()["custom_rules"], {".xyz": "Stuff"})
        self.assertEqual(cfg["theme"], "dark")

    def test_invalid_updates_rejected_and_not_saved(self):
        store = ConfigStore(self.data)
        bad = [{"theme": "neon"}, {"unknown_handling": "delete"}, {"include_subfolders": "yes"},
               {"custom_rules": {".a": "../evil"}}, {"custom_rules": {".a": "CON"}},
               {"ignored_extensions": "x"}, {"custom_rules": []}]
        for patch in bad:
            with self.assertRaises(rules.RuleError, msg=str(patch)):
                store.update(patch)
        self.assertEqual(store.load(), validate_config({}))

    def test_corrupt_config_falls_back_to_defaults(self):
        (self.data / "config.json").write_text("{ not json")
        self.assertEqual(ConfigStore(self.data).load(), validate_config({}))
        self.assertTrue((self.data / "config.json.corrupt").exists())

    def test_partially_invalid_config_keeps_good_fields(self):
        (self.data / "config.json").write_text(json.dumps({"theme": "dark", "unknown_handling": "boom"}))
        cfg = ConfigStore(self.data).load()
        self.assertEqual((cfg["theme"], cfg["unknown_handling"]), ("dark", "others"))

    def test_reset_keeps_last_folder(self):
        s = ConfigStore(self.data)
        s.update({"theme": "dark", "last_folder": "/x"})
        cfg = s.reset()
        self.assertEqual((cfg["theme"], cfg["last_folder"]), ("system", "/x"))

    def test_history_cap_ordering_and_corruption(self):
        h = HistoryStore(self.data)
        for i in range(30):
            h.upsert({"id": f"id{i}", "created_at": f"2026-01-01T00:00:{i:02}", "moves": [{"src": "a", "dst": "b"}]})
        entries = h.list_summaries()
        self.assertEqual(len(entries), 25)
        self.assertEqual(entries[0]["id"], "id29")
        self.assertNotIn("moves", entries[0]); self.assertEqual(entries[0]["move_count"], 1)
        (self.data / "history.json").write_text("garbage")
        self.assertEqual(HistoryStore(self.data).list_summaries(), [])

    def test_atomic_write_leaves_no_tmp(self):
        ConfigStore(self.data).update({"theme": "light"})
        self.assertEqual(sorted(p.name for p in self.data.iterdir()), ["config.json"])

    def test_service_set_config_error_is_service_error(self):
        with self.assertRaises(ServiceError) as cm:
            self.service().call("set_config", {"patch": {"theme": "x"}})
        self.assertEqual(cm.exception.code, "invalid_setting")
        with self.assertRaises(ServiceError):
            self.service().call("set_config", {"patch": "no"})
        with self.assertRaises(ServiceError) as cm:
            self.service().call("nope", {})
        self.assertEqual(cm.exception.code, "unknown_method")

    def service(self):
        return Service(self.data)

    def test_custom_rule_changes_real_behavior(self):
        self.touch("notes.md"); self.touch("a.xyz")
        svc = self.service()
        svc.call("set_config", {"patch": {"custom_rules": {".xyz": "Special"}, "unknown_handling": "skip"}})
        res = svc.call("organize", {"folder": str(self.root)}, Job(1, lambda e: None))
        self.assertEqual(res["moved"], 2)
        self.assertTrue((self.root / "Special/a.xyz").exists())
        cats = svc.call("get_categories", {})["categories"]
        self.assertIn(".xyz", cats["Special"])

    def test_quick_folders_only_existing(self):
        fake_home = Path(self._tmp.name) / "home"; (fake_home / "Downloads").mkdir(parents=True)
        with mock.patch("sfo.service.Path.home", return_value=fake_home):
            out = self.service().call("quick_folders", {})["folders"]
        self.assertEqual(out, [{"label": "Downloads", "path": str(fake_home / "Downloads")}])


# --------------------------------------------------------------------------- #
class TestServerProtocol(TempCase):
    """Spawns the real server.py and talks JSON lines, like the Flutter app does."""

    def start(self):
        env = {**os.environ, "SFO_DATA_DIR": str(self.data), "PYTHONUTF8": "1"}
        proc = subprocess.Popen([sys.executable, str(BACKEND / "server.py")], stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env, text=True,
                                encoding="utf-8", bufsize=1)
        def _close():
            proc.kill(); proc.wait()
            for pipe in (proc.stdin, proc.stdout, proc.stderr):
                try:
                    pipe.close()
                except OSError:
                    pass
        self.addCleanup(_close)
        first = json.loads(proc.stdout.readline())
        self.assertEqual(first["event"], "ready")
        return proc

    def rpc(self, proc, method, params=None, rid=1):
        proc.stdin.write(json.dumps({"id": rid, "method": method, "params": params or {}}) + "\n")
        proc.stdin.flush()
        events = []
        while True:
            msg = json.loads(proc.stdout.readline())
            if msg.get("id") == rid and "ok" in msg:
                return msg, events
            events.append(msg)

    def test_full_flow_over_stdio(self):
        self.touch("मेरो.JPG"); self.touch("b.pdf"); self.touch("c.tar.gz")
        p = self.start()
        msg, _ = self.rpc(p, "ping")
        self.assertTrue(msg["ok"])
        msg, _ = self.rpc(p, "analyze", {"folder": str(self.root)}, 2)
        self.assertEqual(msg["result"]["total_count"], 3)
        msg, events = self.rpc(p, "organize", {"folder": str(self.root)}, 3)
        self.assertEqual(msg["result"]["moved"], 3)
        self.assertTrue(any(e["event"] == "progress" for e in events))
        hist, _ = self.rpc(p, "get_history", {}, 4)
        entry_id = hist["result"]["entries"][0]["id"]
        und, _ = self.rpc(p, "undo", {"id": entry_id}, 5)
        self.assertEqual(und["result"]["restored"], 3)
        self.assertEqual(self.listing(), ["b.pdf", "c.tar.gz", "मेरो.JPG"])

    def test_errors_are_reported_not_fatal(self):
        p = self.start()
        p.stdin.write("this is not json\n"); p.stdin.write("[1,2]\n"); p.stdin.write('{"id":7}\n')
        p.stdin.write('{"id":8,"method":"analyze","params":[]}\n'); p.stdin.flush()
        codes = [json.loads(p.stdout.readline())["error"]["code"] for _ in range(4)]
        self.assertEqual(codes, ["bad_request"] * 4)
        msg, _ = self.rpc(p, "analyze", {"folder": str(self.root / "missing")}, 9)
        self.assertEqual(msg["error"]["code"], "folder_not_found")
        msg, _ = self.rpc(p, "bogus", {}, 10)
        self.assertEqual(msg["error"]["code"], "unknown_method")
        msg, _ = self.rpc(p, "ping", {}, 11)
        self.assertTrue(msg["ok"])                      # still alive

    def test_busy_and_cancel_over_stdio(self):
        for i in range(4000):
            (self.root / f"f{i}.txt").write_bytes(b"x")
        p = self.start()
        p.stdin.write(json.dumps({"id": 1, "method": "organize", "params": {"folder": str(self.root)}}) + "\n")
        p.stdin.write(json.dumps({"id": 2, "method": "analyze", "params": {"folder": str(self.root)}}) + "\n")
        p.stdin.write(json.dumps({"id": 3, "method": "cancel"}) + "\n")
        p.stdin.flush()
        got = {}
        while 1 not in got or 2 not in got or 3 not in got:
            m = json.loads(p.stdout.readline())
            if "ok" in m:
                got[m["id"]] = m
        self.assertEqual(got[2]["error"]["code"], "busy")
        self.assertTrue(got[3]["ok"])
        # Cancel can land while planning (-> error "cancelled", nothing moved) or while
        # moving (-> ok with cancelled=true). Both must leave every file intact.
        if got[1]["ok"]:
            self.assertEqual(got[1]["result"]["moved"] < 4000, got[1]["result"]["cancelled"])
        else:
            self.assertEqual(got[1]["error"]["code"], "cancelled")
        self.assertEqual(len([f for f in self.root.rglob("*.txt")]), 4000)
        if got[1]["ok"] and got[1]["result"]["can_undo"]:
            und, _ = self.rpc(p, "undo", {"id": got[1]["result"]["id"]}, 4)
            self.assertTrue(und["ok"])
            self.assertEqual(len(list(self.root.glob("*.txt"))), 4000)

    def test_back_to_back_long_requests_are_never_busy(self):
        # regression: the job slot used to be released *after* the reply was sent
        self.touch("a.jpg")
        p = self.start()
        for i in range(60):
            msg, _ = self.rpc(p, "analyze", {"folder": str(self.root)}, 100 + i)
            self.assertTrue(msg["ok"], msg)

    def test_stdin_close_exits_cleanly(self):
        p = self.start()
        p.stdin.close()
        self.assertEqual(p.wait(timeout=10), 0)

    def test_stdout_contains_only_protocol_lines(self):
        self.touch("a.jpg")
        p = self.start()
        self.rpc(p, "organize", {"folder": str(self.root)}, 2)
        p.stdin.close(); p.wait(timeout=10)
        rest = p.stdout.read()
        for line in rest.splitlines():
            json.loads(line)


if __name__ == "__main__":
    unittest.main()
