"""Request dispatcher used by the stdio server (and directly by the tests)."""

from __future__ import annotations

import os
import sys
import threading
import time
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

from . import engine
from .engine import EngineError
from .rules import RuleError, RuleSet, load_default_map
from .storage import ConfigStore, HistoryStore, data_dir

VERSION = "1.0.0"
LONG_METHODS = {"analyze", "organize", "undo"}
EmitFn = Callable[[Dict[str, Any]], None]


class ServiceError(Exception):
    def __init__(self, code: str, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


class Job:
    def __init__(self, request_id: Any, emit: EmitFn) -> None:
        self.id = request_id
        self.cancel_event = threading.Event()
        self._emit = emit
        self._last = 0.0

    def cancelled(self) -> bool:
        return self.cancel_event.is_set()

    def progress(self, phase: str) -> Callable[[int, int, str], None]:
        def report(done: int, total: int, current: str) -> None:
            now = time.monotonic()
            if done < total and now - self._last < 0.05:
                return                              # throttle to ~20 events/s
            self._last = now
            self._emit({"event": "progress", "id": self.id, "phase": phase,
                        "done": done, "total": total, "current": current})
        return report


class Service:
    def __init__(self, directory: Optional[Path] = None) -> None:
        self.dir = directory or data_dir()
        self.config = ConfigStore(self.dir)
        self.history = HistoryStore(self.dir)
        self._defaults = load_default_map()
        self._job_lock = threading.Lock()
        self._job: Optional[Job] = None

    # ------------------------------------------------------------------ #
    def rules(self, cfg: Optional[Dict[str, Any]] = None) -> RuleSet:
        cfg = cfg or self.config.load()
        return RuleSet(self._defaults, cfg["custom_rules"], cfg["ignored_extensions"], cfg["unknown_handling"])

    def call(self, method: str, params: Dict[str, Any], job: Optional[Job] = None) -> Any:
        handler = getattr(self, f"m_{method}", None)
        if handler is None:
            raise ServiceError("unknown_method", f"Unknown method '{method}'.")
        try:
            if method in LONG_METHODS:
                return handler(params, job or Job(None, lambda _e: None))
            return handler(params)
        except (EngineError, ServiceError):
            raise
        except RuleError as exc:
            raise ServiceError("invalid_setting", str(exc)) from exc

    # --- job control ---------------------------------------------------- #
    def begin_job(self, job: Job) -> None:
        with self._job_lock:
            if self._job is not None:
                raise ServiceError("busy", "Another operation is still running.")
            self._job = job

    def end_job(self, job: Job) -> None:
        with self._job_lock:
            if self._job is job:
                self._job = None

    def cancel_current(self) -> bool:
        with self._job_lock:
            if self._job is None:
                return False
            self._job.cancel_event.set()
            return True

    # --- simple methods ---------------------------------------------------- #
    def m_ping(self, _p: Dict[str, Any]) -> Dict[str, Any]:
        return {"version": VERSION, "platform": sys.platform, "data_dir": str(self.dir)}

    def m_get_config(self, _p: Dict[str, Any]) -> Dict[str, Any]:
        return self.config.load()

    def m_set_config(self, p: Dict[str, Any]) -> Dict[str, Any]:
        patch = p.get("patch")
        if not isinstance(patch, dict):
            raise ServiceError("bad_request", "'patch' must be an object.")
        return self.config.update(patch)

    def m_reset_config(self, _p: Dict[str, Any]) -> Dict[str, Any]:
        return self.config.reset()

    def m_get_categories(self, _p: Dict[str, Any]) -> Dict[str, Any]:
        return {"categories": self.rules().grouped()}

    def m_cancel(self, _p: Dict[str, Any]) -> Dict[str, Any]:
        return {"cancelling": self.cancel_current()}

    def m_get_history(self, _p: Dict[str, Any]) -> Dict[str, Any]:
        return {"entries": self.history.list_summaries()}

    def m_clear_history(self, _p: Dict[str, Any]) -> Dict[str, Any]:
        self.history.clear()
        return {"ok": True}

    def m_quick_folders(self, _p: Dict[str, Any]) -> Dict[str, Any]:
        home = Path.home()
        out: List[Dict[str, str]] = []
        for label in ("Downloads", "Desktop", "Documents"):
            for base in (home, home / "OneDrive"):
                path = base / label
                if path.is_dir():
                    out.append({"label": label, "path": str(path)})
                    break
        return {"folders": out}

    # --- long methods ------------------------------------------------------ #
    def _plan_for(self, p: Dict[str, Any], job: Job):
        cfg = self.config.load()
        root = engine.validate_root(p.get("folder"))
        include = p.get("include_subfolders", cfg["include_subfolders"])
        if not isinstance(include, bool):
            raise ServiceError("bad_request", "'include_subfolders' must be true or false.")
        plan = engine.build_plan(root, self.rules(cfg), include, cfg["ignore_hidden"], job.cancelled)
        return cfg, plan

    def m_analyze(self, p: Dict[str, Any], job: Job) -> Dict[str, Any]:
        _, plan = self._plan_for(p, job)
        return engine.summarize(plan)

    def m_organize(self, p: Dict[str, Any], job: Job) -> Dict[str, Any]:
        cfg, plan = self._plan_for(p, job)          # re-plan: never trust a stale preview
        result = engine.execute_plan(plan, self.history.upsert, job.progress("organize"), job.cancelled)
        entry = result["entry"]
        if entry["moves"] or entry["failed"]:
            self.history.upsert(entry)
        try:
            self.config.update({"last_folder": plan.root})
        except (OSError, RuleError):
            pass
        return {
            "id": entry["id"],
            "folder": plan.root,
            "moved": entry["moved"],
            "failed": entry["failed"],
            "skipped": entry["skipped"],
            "bytes": entry["bytes"],
            "cancelled": entry["cancelled"],
            "errors": result["errors"],
            "can_undo": bool(entry["moves"]),
        }

    def m_undo(self, p: Dict[str, Any], job: Job) -> Dict[str, Any]:
        entry_id = p.get("id")
        entry = self.history.get(entry_id) if isinstance(entry_id, str) else None
        if entry is None:
            raise ServiceError("not_found", "That run is no longer in the history.")
        result = engine.undo_entry(entry, job.progress("undo"), job.cancelled)
        entry["moves"] = result["remaining_moves"]
        if result["complete"]:
            entry["undone"] = True
            entry["undone_at"] = engine._now()
        self.history.upsert(entry)
        result.pop("remaining_moves")
        return result
