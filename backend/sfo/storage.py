"""Config + undo-history persistence. Plain JSON files, written atomically."""

from __future__ import annotations

import copy
import json
import logging
import os
import sys
import threading
from pathlib import Path
from typing import Any, Dict, List, Optional

from .rules import (
    DEFAULT_IGNORED_EXTENSIONS,
    RuleError,
    normalize_extension,
    validate_category_name,
)

log = logging.getLogger("sfo.storage")

MAX_HISTORY_ENTRIES = 25
THEMES = ("system", "light", "dark")
UNKNOWN_MODES = ("others", "skip")

DEFAULT_CONFIG: Dict[str, Any] = {
    "include_subfolders": False,
    "ignore_hidden": True,
    "unknown_handling": "others",
    "ignored_extensions": list(DEFAULT_IGNORED_EXTENSIONS),
    "custom_rules": {},
    "theme": "system",
    "last_folder": "",
}


def data_dir() -> Path:
    override = os.environ.get("SFO_DATA_DIR")
    if override:
        path = Path(override)
    elif sys.platform == "win32":
        path = Path(os.environ.get("APPDATA", Path.home() / "AppData" / "Roaming")) / "SmartFileOrganizer"
    elif sys.platform == "darwin":
        path = Path.home() / "Library" / "Application Support" / "SmartFileOrganizer"
    else:
        path = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share")) / "smart-file-organizer"
    path.mkdir(parents=True, exist_ok=True)
    return path


def _atomic_write(path: Path, payload: Any) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump(payload, fh, ensure_ascii=False, indent=1)
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, path)


def _read_json(path: Path, default: Any) -> Any:
    if not path.exists():
        return copy.deepcopy(default)
    try:
        with open(path, "r", encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError) as exc:
        backup = path.with_suffix(path.suffix + ".corrupt")
        log.warning("%s unreadable (%s); moved to %s", path.name, exc, backup.name)
        try:
            os.replace(path, backup)
        except OSError:
            pass
        return copy.deepcopy(default)


# --------------------------------------------------------------------------- #
# Config
# --------------------------------------------------------------------------- #
def validate_config(raw: Dict[str, Any]) -> Dict[str, Any]:
    """Return a fully valid config built from ``raw``. Raises RuleError on bad input."""
    cfg = copy.deepcopy(DEFAULT_CONFIG)
    for key in ("include_subfolders", "ignore_hidden"):
        if key in raw:
            if not isinstance(raw[key], bool):
                raise RuleError(f"'{key}' must be true or false.")
            cfg[key] = raw[key]
    if "unknown_handling" in raw:
        if raw["unknown_handling"] not in UNKNOWN_MODES:
            raise RuleError("unknown_handling must be 'others' or 'skip'.")
        cfg["unknown_handling"] = raw["unknown_handling"]
    if "theme" in raw:
        if raw["theme"] not in THEMES:
            raise RuleError("theme must be 'system', 'light' or 'dark'.")
        cfg["theme"] = raw["theme"]
    if "last_folder" in raw:
        if not isinstance(raw["last_folder"], str):
            raise RuleError("last_folder must be text.")
        cfg["last_folder"] = raw["last_folder"]
    if "ignored_extensions" in raw:
        items = raw["ignored_extensions"]
        if not isinstance(items, list) or len(items) > 200:
            raise RuleError("ignored_extensions must be a list of at most 200 items.")
        cfg["ignored_extensions"] = sorted({normalize_extension(e) for e in items})
    if "custom_rules" in raw:
        rules = raw["custom_rules"]
        if not isinstance(rules, dict) or len(rules) > 500:
            raise RuleError("custom_rules must be a mapping of at most 500 rules.")
        cfg["custom_rules"] = {
            normalize_extension(k): validate_category_name(v) for k, v in rules.items()
        }
    return cfg


class ConfigStore:
    def __init__(self, directory: Path) -> None:
        self._path = directory / "config.json"
        self._lock = threading.RLock()

    def load(self) -> Dict[str, Any]:
        with self._lock:
            raw = _read_json(self._path, {})
            if not isinstance(raw, dict):
                raw = {}
            # Be forgiving on load: drop invalid fields instead of failing to start.
            good: Dict[str, Any] = {}
            for key, value in raw.items():
                try:
                    validate_config({key: value})
                    good[key] = value
                except RuleError:
                    log.warning("ignoring invalid config field %r", key)
            return validate_config(good)

    def update(self, patch: Dict[str, Any]) -> Dict[str, Any]:
        with self._lock:
            merged = {**self.load(), **patch}
            cfg = validate_config(merged)
            _atomic_write(self._path, cfg)
            return cfg

    def reset(self) -> Dict[str, Any]:
        with self._lock:
            keep = self.load().get("last_folder", "")
            cfg = validate_config({"last_folder": keep})
            _atomic_write(self._path, cfg)
            return cfg


# --------------------------------------------------------------------------- #
# History (undo journal)
# --------------------------------------------------------------------------- #
class HistoryStore:
    def __init__(self, directory: Path) -> None:
        self._path = directory / "history.json"
        self._lock = threading.RLock()

    def _load(self) -> List[Dict[str, Any]]:
        data = _read_json(self._path, [])
        return [e for e in data if isinstance(e, dict) and "id" in e] if isinstance(data, list) else []

    def upsert(self, entry: Dict[str, Any]) -> None:
        with self._lock:
            entries = [e for e in self._load() if e["id"] != entry["id"]]
            entries.insert(0, entry)
            entries.sort(key=lambda e: e.get("created_at", ""), reverse=True)
            _atomic_write(self._path, entries[:MAX_HISTORY_ENTRIES])

    def get(self, entry_id: str) -> Optional[Dict[str, Any]]:
        with self._lock:
            return next((e for e in self._load() if e["id"] == entry_id), None)

    def list_summaries(self) -> List[Dict[str, Any]]:
        with self._lock:
            out = []
            for e in self._load():
                s = {k: v for k, v in e.items() if k not in ("moves", "created_dirs")}
                s["move_count"] = len(e.get("moves", []))
                out.append(s)
            return out

    def clear(self) -> None:
        with self._lock:
            _atomic_write(self._path, [])
