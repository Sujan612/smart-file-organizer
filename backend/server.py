"""stdio JSON-lines server. The Flutter app spawns this process.

Protocol (one JSON object per line, UTF-8):
  app -> server : {"id": 1, "method": "analyze", "params": {...}}
  server -> app : {"id": 1, "ok": true,  "result": {...}}
                  {"id": 1, "ok": false, "error": {"code": "...", "message": "..."}}
                  {"event": "ready", "version": "..."}                 (once, on startup)
                  {"event": "progress", "id": 1, "phase": "organize", "done": 3, "total": 90, "current": "a.png"}

stdout is reserved for the protocol. Logs go to stderr.
When stdin closes (the app exited) the server cancels any running job and quits.
"""

from __future__ import annotations

import json
import logging
import os
import sys
import threading
import traceback
from typing import Any, Dict

from sfo.engine import EngineError
from sfo.service import LONG_METHODS, VERSION, Job, Service, ServiceError

_out_lock = threading.Lock()
log = logging.getLogger("sfo.server")


def emit(message: Dict[str, Any]) -> None:
    line = json.dumps(message, ensure_ascii=True, separators=(",", ":"))
    with _out_lock:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()


def _error(request_id: Any, code: str, message: str) -> None:
    emit({"id": request_id, "ok": False, "error": {"code": code, "message": message}})


def _run(service: Service, request_id: Any, method: str, params: Dict[str, Any], job: Job | None) -> None:
    reply: Dict[str, Any]
    try:
        result = service.call(method, params, job)
        reply = {"id": request_id, "ok": True, "result": result}
    except (EngineError, ServiceError) as exc:
        reply = {"id": request_id, "ok": False, "error": {"code": exc.code, "message": exc.message}}
    except Exception as exc:  # noqa: BLE001
        log.error("unhandled error in %s:\n%s", method, traceback.format_exc())
        reply = {"id": request_id, "ok": False,
                 "error": {"code": "internal", "message": f"{exc.__class__.__name__}: {exc}"}}
    finally:
        # Release the job slot BEFORE replying: a client that sends its next request the
        # instant it sees this reply must never be told "busy".
        if job is not None:
            service.end_job(job)
    emit(reply)


def main() -> int:
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")  # type: ignore[attr-defined]
        except (AttributeError, ValueError):
            pass
    logging.basicConfig(stream=sys.stderr, level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")

    service = Service()
    worker: threading.Thread | None = None
    emit({"event": "ready", "version": VERSION})

    for raw in sys.stdin:
        raw = raw.strip()
        if not raw:
            continue
        try:
            request = json.loads(raw)
        except ValueError:
            _error(None, "bad_request", "Request was not valid JSON.")
            continue
        if not isinstance(request, dict) or not isinstance(request.get("method"), str):
            _error(request.get("id") if isinstance(request, dict) else None, "bad_request",
                   "Request needs a 'method'.")
            continue

        request_id = request.get("id")
        method = request["method"]
        params = request.get("params")
        if params is None:
            params = {}
        if not isinstance(params, dict):
            _error(request_id, "bad_request", "'params' must be an object.")
            continue

        if method in LONG_METHODS:
            job = Job(request_id, emit)
            try:
                service.begin_job(job)
            except ServiceError as exc:
                _error(request_id, exc.code, exc.message)
                continue
            worker = threading.Thread(target=_run, args=(service, request_id, method, params, job), daemon=True)
            worker.start()
        else:
            _run(service, request_id, method, params, None)

    # stdin closed: the app is gone. Stop cleanly so the journal is flushed.
    service.cancel_current()
    if worker is not None:
        worker.join(timeout=10)
    return 0


if __name__ == "__main__":
    sys.exit(main())
