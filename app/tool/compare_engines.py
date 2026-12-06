"""Differential test: runs the SAME scenarios through the Python engine and the Dart
engine and checks that results and resulting files are identical.

    python app/tool/compare_engines.py            (needs `dart` on PATH)

Why: Android/iOS use the Dart engine, desktop uses the Python one. This proves they agree.
"""
import hashlib, json, os, shutil, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend"))
from sfo.service import Service, Job, ServiceError   # noqa: E402
from sfo.engine import EngineError                    # noqa: E402

DART = os.environ.get("DART", "dart")


class PyEngine:
    def __init__(self, data):
        self.svc = Service(Path(data))

    def rpc(self, method, params=None):
        try:
            return {"ok": True, "result": self.svc.call(method, params or {}, Job(1, lambda e: None))}
        except (EngineError, ServiceError) as e:
            return {"ok": False, "error": {"code": e.code}}

    def close(self):
        pass


class DartProc:
    def __init__(self, data):
        self.p = subprocess.Popen([DART, "run", str(ROOT / "app/tool/engine_cli.dart"), str(data)],
                                  cwd=ROOT / "app", stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True, encoding="utf-8", bufsize=1)
        assert json.loads(self.p.stdout.readline())["event"] == "ready"
        self.n = 0

    def rpc(self, method, params=None):
        self.n += 1
        self.p.stdin.write(json.dumps({"id": self.n, "method": method, "params": params or {}}) + "\n")
        self.p.stdin.flush()
        while True:
            m = json.loads(self.p.stdout.readline())
            if m.get("id") == self.n and "ok" in m:
                if not m["ok"]:
                    return {"ok": False, "error": {"code": m["error"]["code"]}}
                return m

    def close(self):
        self.p.stdin.close(); self.p.wait(timeout=20)
        for s in (self.p.stdout, self.p.stderr):
            s.close()


def norm(obj, root):
    s = json.dumps(obj, sort_keys=True, ensure_ascii=False).replace(str(root), "<ROOT>")
    d = json.loads(s)
    def strip(o):
        if isinstance(o, dict):
            for k in ("id", "created_at", "undone_at", "path", "data_dir", "version", "platform"):
                o.pop(k, None)
            for v in o.values(): strip(v)
        elif isinstance(o, list):
            for v in o: strip(v)
    strip(d)
    return d


def listing(root):
    out = {}
    for p in sorted(Path(root).rglob("*")):
        rel = str(p.relative_to(root)).replace(os.sep, "/")
        if p.is_symlink(): out[rel] = "symlink"
        elif p.is_file(): out[rel] = hashlib.sha256(p.read_bytes()).hexdigest()[:10]
        elif p.is_dir(): out[rel] = "dir"
    return out


def build(root, files, links=()):
    root.mkdir(parents=True)
    for rel, content in files.items():
        p = root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(content.encode())
    for name, target in links:
        os.symlink(root / target, root / name)


SCENARIOS = {}
def scenario(f): SCENARIOS[f.__name__] = f; return f

WEIRD = {n: n * 2 for n in [
    "a.jpg", "PHOTO.JPG", "b.PDF", "c.tar.gz", "Backup.TAR.GZ", "d.tgz", "my.report.v2.final.pdf", "1.5.2.zip",
    "release-1.5", ".gitignore", ".config.json", "Makefile", "README", "a..txt", "name.", "..hidden",
    "मेरो फोटो 1.JPG", "my résumé (final).docx", "movie.mp4.crdownload", "x.tmp", "desktop.ini", "Thumbs.db",
    "weird.zzz", "song.MP3", "script.py", "App.java", "x.cc", "style.SCSS", "data.parquet", "e.7z", "f.heic",
]}

@scenario
def classification_zoo(e, root, links):
    pass

@scenario
def collisions(e, root, links):
    pass

def run_steps(e, root, steps):
    log = []
    for method, params in steps:
        params = {k: (str(root) if v == "<ROOT>" else v) for k, v in params.items()}
        r = e.rpc(method, params)
        log.append((method, norm(r, root)))
    return log


CASES = [
 ("classification_zoo", WEIRD, [("symlink_a", "a.jpg")], lambda: [
    ("analyze", {"folder": "<ROOT>"}), ("organize", {"folder": "<ROOT>"}), ("get_history", {})], True),
 ("collisions", {"Images/photo.png": "OLD", "photo.png": "NEW", "Archives/x.tar.gz": "O", "x.tar.gz": "N",
                 "a.png": "1", "sub1/a.png": "2", "sub2/deep/a.png": "3"}, [], lambda: [
    ("analyze", {"folder": "<ROOT>", "include_subfolders": True}),
    ("organize", {"folder": "<ROOT>", "include_subfolders": True}), ("get_history", {})], True),
 ("recursive_pruning", {"Images/old.png": "x", "node_modules/x/y.js": "y", ".git/o/z.txt": "z",
                        "Projects/__pycache__/m.py": "m", "Projects/notes.txt": "n", "Projects/Images/shot.png": "s",
                        "top.png": "t", "venv/lib/q.py": "q"}, [], lambda: [
    ("analyze", {"folder": "<ROOT>", "include_subfolders": True}),
    ("organize", {"folder": "<ROOT>", "include_subfolders": True})], True),
 ("category_blocked_by_file", {"Images": "I am a file", "a.png": "1", "b.pdf": "2"}, [], lambda: [
    ("analyze", {"folder": "<ROOT>"}), ("organize", {"folder": "<ROOT>"})], True),
 ("custom_rules_and_skip", {"notes.md": "n", "a.xyz": "x", "b.bak": "b", "c.qqq": "c", "d.PSD": "d"}, [], lambda: [
    ("set_config", {"patch": {"custom_rules": {".xyz": "Special", "psd": "images"}, "unknown_handling": "skip",
                              "ignored_extensions": ["BAK"]}}),
    ("analyze", {"folder": "<ROOT>"}), ("organize", {"folder": "<ROOT>"}), ("get_categories", {})], True),
 ("settings_validation", {"a.png": "1"}, [], lambda: [
    ("set_config", {"patch": {"theme": "neon"}}), ("set_config", {"patch": {"unknown_handling": "delete"}}),
    ("set_config", {"patch": {"include_subfolders": "yes"}}), ("set_config", {"patch": {"custom_rules": {".a": "../evil"}}}),
    ("set_config", {"patch": {"custom_rules": {".a": "CON"}}}), ("set_config", {"patch": {"ignored_extensions": "x"}}),
    ("set_config", {"patch": "no"}), ("get_config", {}), ("reset_config", {}), ("bogus_method", {})], False),
 ("root_validation", {"file.txt": "f"}, [], lambda: [
    ("analyze", {"folder": ""}), ("analyze", {"folder": "<ROOT>/missing"}), ("analyze", {"folder": "<ROOT>/file.txt"}),
    ("analyze", {"folder": "/"}), ("analyze", {"folder": "/etc"}), ("analyze", {"folder": "/tmp"}),
    ("analyze", {"folder": "/usr/bin"})], False),
 ("hidden_setting_off", {".notes.txt": "n", "a.png": "a"}, [], lambda: [
    ("set_config", {"patch": {"ignore_hidden": False}}), ("analyze", {"folder": "<ROOT>"})], False),
]


def main():
    bad = 0
    for name, files, links, steps_fn, with_undo in CASES:
        res = {}
        for kind, factory in (("python", PyEngine), ("dart", DartProc)):
            base = Path(tempfile.mkdtemp())
            root = base / "Downloads"
            build(root, files, links)
            e = factory(base / "data")
            (base / "data").mkdir(exist_ok=True)
            log = run_steps(e, root, steps_fn())
            if with_undo:
                hist = e.rpc("get_history")
                entries = hist.get("result", {}).get("entries", [])
                after = listing(root)
                undo_log = []
                if entries:
                    uid = entries[0]["id"]
                    undo_log.append(norm(e.rpc("undo", {"id": uid}), root))
                    undo_log.append(norm(e.rpc("undo", {"id": uid}), root))      # double undo
                    undo_log.append(norm(e.rpc("get_history"), root))
                res[kind] = (log, after, undo_log, listing(root))
            else:
                res[kind] = (log, listing(root))
            e.close()
            shutil.rmtree(base, ignore_errors=True)
        ok = res["python"] == res["dart"]
        print(("PASS " if ok else "FAIL ") + name)
        if not ok:
            bad += 1
            py, dt = res["python"], res["dart"]
            for i, (a, b) in enumerate(zip(py, dt)):
                if a != b:
                    print("  section", i); print("  python:", json.dumps(a, ensure_ascii=False, sort_keys=True)[:1500])
                    print("  dart:  ", json.dumps(b, ensure_ascii=False, sort_keys=True)[:1500]); break
    print("\nALL SCENARIOS IDENTICAL" if not bad else f"\n{bad} scenario(s) differ")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
