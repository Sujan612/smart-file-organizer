"""The organizing engine: scan -> plan -> execute -> undo.

Design rules
  * ``build_plan`` never touches the disk except to read. Analyze and Organize
    share it, so the preview is exactly what will happen.
  * Nothing is ever overwritten: name clashes get " (1)", " (2)" ...
  * Every move is journaled so a run can be undone, even after a crash.
  * One bad file never stops the run; it is reported and the rest continue.
"""

from __future__ import annotations

import os
import shutil
import sys
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional

from .rules import RuleSet

JOURNAL_FLUSH_EVERY = 250
SKIP_DIR_NAMES = {"node_modules", "__pycache__", "site-packages", "venv", "env"}
_WIN_HIDDEN = 0x2
_WIN_SYSTEM = 0x4

ProgressFn = Callable[[int, int, str], None]
CancelFn = Callable[[], bool]


class EngineError(Exception):
    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


# --------------------------------------------------------------------------- #
# Folder safety
# --------------------------------------------------------------------------- #
def _fold(path: str) -> str:
    """Normalize a path for comparisons on case-insensitive file systems."""
    path = os.path.normpath(path)
    return path.lower() if sys.platform in ("win32", "darwin") else path


def _protected_trees() -> List[str]:
    if sys.platform == "win32":
        keys = ("WINDIR", "SystemRoot", "ProgramFiles", "ProgramFiles(x86)", "ProgramW6432", "ProgramData")
        return [_fold(os.environ[k]) for k in keys if os.environ.get(k)]
    return [_fold(p) for p in ("/bin", "/sbin", "/usr", "/etc", "/lib", "/lib64", "/boot",
                               "/dev", "/proc", "/sys", "/System", "/Library", "/Applications")]


def _protected_exact() -> List[str]:
    if sys.platform == "win32":
        users = os.path.join(os.environ.get("SystemDrive", "C:") + os.sep, "Users")
        return [_fold(users)]
    return [_fold(p) for p in ("/var", "/home", "/Users", "/opt", "/tmp", "/root", "/mnt", "/media")]


def validate_root(path: object) -> str:
    if not isinstance(path, str) or not path.strip():
        raise EngineError("invalid_folder", "Choose a folder first.")
    root = os.path.abspath(os.path.expanduser(path.strip().strip('"')))
    if not os.path.exists(root):
        raise EngineError("folder_not_found", f"This folder does not exist: {root}")
    if not os.path.isdir(root):
        raise EngineError("not_a_folder", "That path is a file, not a folder.")
    if os.path.dirname(root) == root:
        raise EngineError("protected_folder", "A whole drive can't be organized. Pick a folder inside it.")
    folded = _fold(root)
    if folded in _protected_exact() or any(
        folded == t or folded.startswith(t + os.sep) for t in _protected_trees()
    ):
        raise EngineError("protected_folder", "System folders can't be organized.")
    if not os.access(root, os.R_OK | os.W_OK | os.X_OK):
        raise EngineError("no_permission", "You don't have permission to change this folder.")
    return root


# --------------------------------------------------------------------------- #
# Planning
# --------------------------------------------------------------------------- #
@dataclass
class Move:
    src: str
    name: str
    category: str
    size: int
    dest_dir: str
    dest: str
    renamed: bool = False

    def public(self) -> Dict[str, Any]:
        return {
            "name": self.name,
            "category": self.category,
            "size": self.size,
            "final_name": os.path.basename(self.dest),
            "renamed": self.renamed,
            "source_dir": os.path.dirname(self.src),
        }


@dataclass
class Plan:
    root: str
    include_subfolders: bool
    moves: List[Move] = field(default_factory=list)
    skipped: List[Dict[str, str]] = field(default_factory=list)
    skipped_counts: Dict[str, int] = field(default_factory=dict)

    def skip(self, path: str, name: str, reason: str) -> None:
        self.skipped_counts[reason] = self.skipped_counts.get(reason, 0) + 1
        if len(self.skipped) < 500:
            self.skipped.append({"name": name, "reason": reason, "path": path})


def _is_hidden(name: str, st: Optional[os.stat_result]) -> bool:
    if name.startswith("."):
        return True
    attrs = getattr(st, "st_file_attributes", 0) if st is not None else 0
    return bool(attrs & (_WIN_HIDDEN | _WIN_SYSTEM))


def _is_link(entry: "os.DirEntry[str]") -> bool:
    if entry.is_symlink():
        return True
    is_junction = getattr(entry, "is_junction", None)
    return bool(is_junction()) if is_junction else False


def _unique_dest(dest_dir: str, name: str, stem: str, ext: str, taken: set) -> tuple:
    candidate = name
    n = 0
    while _fold(os.path.join(dest_dir, candidate)) in taken or os.path.lexists(os.path.join(dest_dir, candidate)):
        n += 1
        if n > 100000:
            raise EngineError("too_many_duplicates", f"Too many files named like {name}.")
        candidate = f"{stem} ({n}){ext}"
    return os.path.join(dest_dir, candidate), n > 0


def build_plan(
    root: str,
    rules: RuleSet,
    include_subfolders: bool,
    ignore_hidden: bool = True,
    should_cancel: Optional[CancelFn] = None,
) -> Plan:
    plan = Plan(root=root, include_subfolders=include_subfolders)
    taken: set = set()
    blocked_cache: Dict[str, bool] = {}
    stack = [root]

    while stack:
        if should_cancel and should_cancel():
            raise EngineError("cancelled", "Cancelled.")
        current = stack.pop()
        try:
            with os.scandir(current) as it:
                entries = sorted(it, key=lambda e: e.name.lower())
        except OSError:
            plan.skip(current, os.path.basename(current) or current, "unreadable")
            continue

        subdirs: List[str] = []
        for entry in entries:
            name = entry.name
            try:
                is_dir = entry.is_dir(follow_symlinks=False)
                is_file = entry.is_file(follow_symlinks=False)
                link = _is_link(entry)
            except OSError:
                plan.skip(entry.path, name, "unreadable")
                continue

            if is_dir and not link:
                if not include_subfolders:
                    continue
                if name.startswith(".") or name.lower() in SKIP_DIR_NAMES:
                    continue
                if current == root and name.lower() in rules.category_names_lower:
                    continue                      # already-organized folder
                subdirs.append(entry.path)
                continue
            if link:
                if is_file or entry.is_symlink():
                    plan.skip(entry.path, name, "symlink")
                continue
            if not is_file:
                continue                          # sockets, devices, ...

            try:
                st = entry.stat(follow_symlinks=False)
            except OSError:
                plan.skip(entry.path, name, "unreadable")
                continue

            cls = rules.classify(name)
            if cls.ignored_reason:
                plan.skip(entry.path, name, cls.ignored_reason)
                continue
            if ignore_hidden and _is_hidden(name, st):
                plan.skip(entry.path, name, "hidden")
                continue

            category = cls.category or rules.category_for_unknown()
            if category is None:
                plan.skip(entry.path, name, "unknown_type")
                continue

            dest_dir = os.path.join(root, category)
            if dest_dir not in blocked_cache:
                blocked_cache[dest_dir] = os.path.exists(dest_dir) and not os.path.isdir(dest_dir)
            if blocked_cache[dest_dir]:
                plan.skip(entry.path, name, "blocked")
                continue

            dest, renamed = _unique_dest(dest_dir, name, cls.stem, cls.ext, taken)
            taken.add(_fold(dest))
            plan.moves.append(Move(entry.path, name, category, st.st_size, dest_dir, dest, renamed))

        stack.extend(reversed(subdirs))           # keep alphabetical order

    return plan


def summarize(plan: Plan, item_limit: int = 1000) -> Dict[str, Any]:
    cats: Dict[str, Dict[str, Any]] = {}
    for m in plan.moves:
        c = cats.setdefault(m.category, {"category": m.category, "count": 0, "size": 0})
        c["count"] += 1
        c["size"] += m.size
    categories = sorted(cats.values(), key=lambda c: (-c["count"], c["category"].lower()))
    return {
        "folder": plan.root,
        "include_subfolders": plan.include_subfolders,
        "total_count": len(plan.moves),
        "total_size": sum(m.size for m in plan.moves),
        "renamed_count": sum(1 for m in plan.moves if m.renamed),
        "categories": categories,
        "items": [m.public() for m in plan.moves[:item_limit]],
        "items_truncated": len(plan.moves) > item_limit,
        "skipped_counts": dict(plan.skipped_counts),
        "skipped": plan.skipped[:200],
    }


# --------------------------------------------------------------------------- #
# Execution
# --------------------------------------------------------------------------- #
def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def execute_plan(
    plan: Plan,
    journal: Callable[[Dict[str, Any]], None],
    progress: Optional[ProgressFn] = None,
    should_cancel: Optional[CancelFn] = None,
    mover: Callable[[str, str], Any] = shutil.move,
) -> Dict[str, Any]:
    entry: Dict[str, Any] = {
        "id": uuid.uuid4().hex[:12],
        "created_at": _now(),
        "folder": plan.root,
        "include_subfolders": plan.include_subfolders,
        "moved": 0,
        "failed": 0,
        "skipped": sum(plan.skipped_counts.values()),
        "bytes": 0,
        "cancelled": False,
        "undone": False,
        "created_dirs": [],
        "moves": [],
    }
    errors: List[Dict[str, str]] = []
    done_dirs: set = set()
    taken: set = set()
    total = len(plan.moves)
    since_flush = 0

    try:
        for i, mv in enumerate(plan.moves):
            if should_cancel and should_cancel():
                entry["cancelled"] = True
                break
            if progress:
                progress(i, total, mv.name)
            try:
                if mv.dest_dir not in done_dirs:
                    if not os.path.isdir(mv.dest_dir):
                        os.makedirs(mv.dest_dir)
                        entry["created_dirs"].append(mv.dest_dir)
                    done_dirs.add(mv.dest_dir)
                dest = mv.dest
                if os.path.lexists(dest) or _fold(dest) in taken:   # appeared since planning
                    stem, ext = _stem_ext(mv)
                    dest, _ = _unique_dest(mv.dest_dir, os.path.basename(dest), stem, ext, taken)
                if not os.path.lexists(mv.src):
                    raise FileNotFoundError("file disappeared before it could be moved")
                mover(mv.src, dest)
                taken.add(_fold(dest))
                entry["moves"].append({"src": mv.src, "dst": dest})
                entry["moved"] += 1
                entry["bytes"] += mv.size
                since_flush += 1
            except Exception as exc:              # noqa: BLE001 - one bad file must not stop the run
                entry["failed"] += 1
                errors.append({"name": mv.name, "error": _explain(exc)})
            if since_flush >= JOURNAL_FLUSH_EVERY:
                journal(entry)
                since_flush = 0
        if progress:
            progress(total if not entry["cancelled"] else entry["moved"] + entry["failed"], total, "")
    finally:
        if entry["moves"]:
            journal(entry)                        # survives even if we crash right here

    return {"entry": entry, "errors": errors[:200], "error_count": len(errors)}


def _stem_ext(mv: Move) -> tuple:
    from .rules import split_name
    return split_name(os.path.basename(mv.dest))


def _explain(exc: BaseException) -> str:
    if isinstance(exc, PermissionError):
        return "Permission denied, or the file is open in another program."
    if isinstance(exc, FileNotFoundError):
        return "The file is no longer there."
    if isinstance(exc, FileExistsError):
        return "A file with that name already exists."
    if isinstance(exc, OSError) and getattr(exc, "errno", None) == 28:
        return "Not enough free disk space."
    return str(exc) or exc.__class__.__name__


# --------------------------------------------------------------------------- #
# Undo
# --------------------------------------------------------------------------- #
def undo_entry(
    entry: Dict[str, Any],
    progress: Optional[ProgressFn] = None,
    should_cancel: Optional[CancelFn] = None,
    mover: Callable[[str, str], Any] = shutil.move,
) -> Dict[str, Any]:
    if entry.get("undone"):
        raise EngineError("already_undone", "This run was already undone.")
    moves = list(entry.get("moves", []))
    restored = missing = failed = 0
    errors: List[Dict[str, str]] = []
    remaining: List[Dict[str, str]] = []
    total = len(moves)

    for i, mv in enumerate(reversed(moves)):
        if should_cancel and should_cancel():
            remaining.append(mv)
            remaining.extend(reversed(moves[: total - i - 1]))
            break
        src, dst = mv["src"], mv["dst"]
        if progress:
            progress(i, total, os.path.basename(dst))
        try:
            if not os.path.lexists(dst):
                missing += 1
                continue
            target = src
            if os.path.lexists(target):           # original spot is taken: don't overwrite
                stem, ext = _split_for_undo(os.path.basename(src))
                n = 1
                while os.path.lexists(os.path.join(os.path.dirname(src), f"{stem} (restored {n}){ext}")):
                    n += 1
                target = os.path.join(os.path.dirname(src), f"{stem} (restored {n}){ext}")
            os.makedirs(os.path.dirname(target), exist_ok=True)
            mover(dst, target)
            restored += 1
        except Exception as exc:                  # noqa: BLE001
            failed += 1
            remaining.append(mv)
            errors.append({"name": os.path.basename(dst), "error": _explain(exc)})

    for d in reversed(entry.get("created_dirs", [])):
        try:
            os.rmdir(d)                           # only succeeds when empty
        except OSError:
            pass

    fully_done = not remaining
    if progress:
        progress(total, total, "")
    return {
        "restored": restored,
        "missing": missing,
        "failed": failed,
        "errors": errors[:200],
        "complete": fully_done,
        "remaining_moves": list(reversed(remaining)),
    }


def _split_for_undo(name: str) -> tuple:
    from .rules import split_name
    return split_name(name)
