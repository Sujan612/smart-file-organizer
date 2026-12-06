"""Extension parsing and file classification.

Everything here is pure (no disk access) so it is easy to test.

Fixes over the original script:
  * compound extensions (".tar.gz" is Archives, not ".gz")
  * case-insensitive matching (".JPG" == ".jpg")
  * user-defined rules that override or extend the built-in map
  * validation so a rule can never produce an unsafe folder name
"""

from __future__ import annotations

import json
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Tuple

MAX_SUFFIX_PARTS = 3          # ".tar.gz" has 2 parts; we look at up to 3
OTHERS_CATEGORY = "Others"

DEFAULT_IGNORED_EXTENSIONS = [
    ".crdownload", ".part", ".partial", ".tmp", ".temp",
    ".download", ".opdownload", ".!ut", ".aria2",
]

# Files that belong to the OS / file manager. Never touched, in any mode.
SYSTEM_FILE_NAMES = {"desktop.ini", "thumbs.db", "ehthumbs.db", ".ds_store"}

_INVALID_NAME_CHARS = set('<>:"/\\|?*')
_RESERVED_WINDOWS_NAMES = (
    {"con", "prn", "aux", "nul"}
    | {f"com{i}" for i in range(1, 10)}
    | {f"lpt{i}" for i in range(1, 10)}
)


class RuleError(ValueError):
    """Raised when a user-supplied rule or setting is invalid."""


# --------------------------------------------------------------------------- #
# Validation
# --------------------------------------------------------------------------- #
def validate_category_name(name: object) -> str:
    if not isinstance(name, str):
        raise RuleError("Category name must be text.")
    name = name.strip()
    if not name:
        raise RuleError("Category name cannot be empty.")
    if len(name) > 64:
        raise RuleError("Category name is too long (max 64 characters).")
    if name in (".", ".."):
        raise RuleError("Category name cannot be '.' or '..'.")
    if any(c in _INVALID_NAME_CHARS or ord(c) < 32 for c in name):
        raise RuleError('Category name cannot contain any of < > : " / \\ | ? *')
    if name.endswith((".", " ")):
        raise RuleError("Category name cannot end with a dot or space.")
    if name.split(".")[0].lower() in _RESERVED_WINDOWS_NAMES:
        raise RuleError(f"'{name}' is a reserved name on Windows.")
    return name


def normalize_extension(ext: object) -> str:
    """'JPG' / '.JPG' -> '.jpg'. Raises RuleError for anything unusable."""
    if not isinstance(ext, str):
        raise RuleError("Extension must be text.")
    ext = ext.strip().lower()
    if not ext:
        raise RuleError("Extension cannot be empty.")
    if not ext.startswith("."):
        ext = "." + ext
    if len(ext) > 32:
        raise RuleError("Extension is too long.")
    body = ext[1:]
    if any(c.isspace() or c in _INVALID_NAME_CHARS or ord(c) < 32 for c in body):
        raise RuleError(f"'{ext}' is not a valid extension.")
    parts = body.split(".")
    if any(p == "" for p in parts) or len(parts) > MAX_SUFFIX_PARTS:
        raise RuleError(f"'{ext}' is not a valid extension.")
    return ext


# --------------------------------------------------------------------------- #
# Extension parsing
# --------------------------------------------------------------------------- #
def candidate_suffixes(filename: str) -> List[Tuple[str, str, str]]:
    """All possible extensions of ``filename``, longest first.

    Returns ``[(key, ext_original_case, stem), ...]`` where ``key`` is the
    lowercase extension used for lookups.

        "backup.tar.gz" -> [(".tar.gz", ".tar.gz", "backup"), (".gz", ".gz", "backup.tar")]
        ".gitignore"    -> []
        "photo.JPG"     -> [(".jpg", ".JPG", "photo")]
    """
    lead = len(filename) - len(filename.lstrip("."))   # leading dots are not an extension
    body = filename[lead:]
    if not body or body.endswith(".") or "." not in body:
        return []
    parts = body.split(".")
    out: List[Tuple[str, str, str]] = []
    for k in range(min(len(parts) - 1, MAX_SUFFIX_PARTS), 0, -1):
        ext_parts = parts[-k:]
        if any(p == "" for p in ext_parts):
            continue
        ext_len = 1 + sum(len(p) for p in ext_parts) + (k - 1)
        ext = filename[len(filename) - ext_len:]
        stem = filename[: len(filename) - ext_len]
        if stem:
            out.append((ext.lower(), ext, stem))
    return out


def split_name(filename: str) -> Tuple[str, str]:
    """(stem, ext) used when a unique ' (1)' suffix has to be inserted.

    Always splits on the *shortest* real suffix unless the longer one is a
    known compound; callers that know the matched extension should use
    Classification.stem / .ext instead.
    """
    cands = candidate_suffixes(filename)
    if not cands:
        return filename, ""
    _, ext, stem = cands[-1]
    return stem, ext


# --------------------------------------------------------------------------- #
# Rule set
# --------------------------------------------------------------------------- #
def load_default_map() -> Dict[str, str]:
    base = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent.parent))
    candidates = [Path(__file__).resolve().parent / "categories.json", base / "sfo" / "categories.json"]
    for path in candidates:
        if path.is_file():
            with open(path, "r", encoding="utf-8") as fh:
                data = json.load(fh)
            return {normalize_extension(k): validate_category_name(v) for k, v in data.items()}
    raise FileNotFoundError("categories.json is missing from the backend package")


@dataclass(frozen=True)
class Classification:
    category: Optional[str]        # None -> unknown type
    stem: str
    ext: str                       # original-case extension ('' if none)
    ignored_reason: Optional[str]  # None, "system_file" or "ignored_type"


class RuleSet:
    def __init__(
        self,
        defaults: Dict[str, str],
        custom: Optional[Dict[str, str]] = None,
        ignored_extensions: Iterable[str] = (),
        unknown_handling: str = "others",
    ) -> None:
        self.unknown_handling = unknown_handling
        canonical: Dict[str, str] = {}            # lowercase category -> spelling to use

        def canon(cat: str) -> str:
            return canonical.setdefault(cat.lower(), cat)

        self.map: Dict[str, str] = {}
        for ext, cat in defaults.items():
            self.map[ext] = canon(cat)
        for ext, cat in (custom or {}).items():   # custom wins over defaults
            self.map[normalize_extension(ext)] = canon(validate_category_name(cat))
        canon(OTHERS_CATEGORY)
        self.ignored = {normalize_extension(e) for e in ignored_extensions}
        self.category_names_lower = {c.lower() for c in canonical.values()}
        self.others = canonical[OTHERS_CATEGORY.lower()]

    def classify(self, filename: str) -> Classification:
        if filename.lower() in SYSTEM_FILE_NAMES:
            return Classification(None, filename, "", "system_file")
        cands = candidate_suffixes(filename)
        for key, _, _ in cands:
            if key in self.ignored:
                return Classification(None, filename, "", "ignored_type")
        for key, ext, stem in cands:                # longest match first
            cat = self.map.get(key)
            if cat is not None:
                return Classification(cat, stem, ext, None)
        if cands:
            _, ext, stem = cands[-1]
            return Classification(None, stem, ext, None)
        return Classification(None, filename, "", None)

    def category_for_unknown(self) -> Optional[str]:
        return self.others if self.unknown_handling == "others" else None

    def grouped(self) -> Dict[str, List[str]]:
        groups: Dict[str, List[str]] = {}
        for ext, cat in self.map.items():
            groups.setdefault(cat, []).append(ext)
        return {c: sorted(v) for c, v in sorted(groups.items(), key=lambda kv: kv[0].lower())}
