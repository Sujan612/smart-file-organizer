# Testing

## What exists

| Suite | Command | Covers |
|---|---|---|
| Python unit tests (66) | `cd backend && python -m unittest discover -s tests -v` | Rules, planner, moves, undo, cancel, protected folders, storage, server protocol |
| Dart engine checks (85) | `cd app && dart run tool/engine_check.dart` | The Dart port of the rules and planner |
| Engine comparison | `cd app && python tool/compare_engines.py` | Python and Dart engines on the same 8 scenarios must match exactly |
| Widget test | `cd app && flutter test` | The app logo renders at the requested size |
| Static analysis | `cd app && flutter analyze` | Lints |

## Cases the tests cover

- `.tar.gz`, `.TAR.GZ`, `archive.v2.tar.gz`, `.gitignore`, no extension, trailing dot, Unicode names
- Name clashes in the destination and between two files in the same run
- Cancel mid-run keeps the journal; undo afterwards restores everything
- Undo when the original spot has been taken since
- Symlinks, hidden files, protected folders, folders that do not exist or are files
- Corrupt `config.json` / `history.json`
- Two long requests back to back never report `busy` (a race I found and fixed in `server.py`)

## Honest limits

- The Flutter UI code was not compiled in the environment where I wrote the tests (no Flutter SDK there), so screens are checked by reading and syntax checks, and by running the app on Windows myself. `flutter analyze` and `flutter test` should be run on your machine.
- The Python engine was tested on Linux; the Windows path handling was exercised by running the app.
- macOS and iOS builds have not been run.
- Screenshots in this repo come from the browser preview build, not the desktop app.

## Manual check (5 minutes)

See "First-run checklist" in the README.
