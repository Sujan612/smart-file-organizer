# Architecture

How the app is put together and why. For requirements and the roadmap see [PLANNING.md](PLANNING.md).

## The idea in one picture

The UI never touches files itself. It talks to an `Engine` interface, and which engine sits behind it depends on the platform.

```
                      Flutter UI (screens, widgets)
                                 |
                          AppController          <- ChangeNotifier, the only state holder
                                 |
                       Engine  (engine_api.dart)  <- one contract
              ___________________|____________________
             |                   |                    |
       BackendClient         DartEngine          PreviewEngine
      Windows/macOS/Linux   Android / iOS             Web
             |                                  (classify only,
   child process: python server.py              organize/undo return
   JSON lines over stdin/stdout                 "web_preview_only")
             |
       backend/sfo  (rules, storage, engine, service)
```

Why three engines: a Python process cannot run on a phone or in a browser, and a browser cannot move local files at all. Rather than drop those platforms, the Dart engine re-implements the same rules, and the web build only previews.

`engine_factory.dart` picks the engine at startup with `createEngine()`.

## Python backend (`backend/`)

| File | Job |
|---|---|
| `server.py` | Reads one JSON request per line from stdin, writes replies and progress events to stdout |
| `sfo/rules.py` | Pure functions: extension parsing, classification, name validation. No file access |
| `sfo/engine.py` | Builds the plan, moves files, writes the undo journal, undoes runs |
| `sfo/storage.py` | `config.json` and `history.json`, written atomically (temp file, then rename) |
| `sfo/service.py` | Method dispatch, one-job-at-a-time lock, cancellation, error codes |
| `sfo/categories.json` | Default extension-to-category table |

### Protocol

One JSON object per line.

```
-> {"id": 7, "method": "analyze", "params": {"folder": "C:\\Users\\me\\Downloads"}}
<- {"event": "progress", "id": 7, "done": 120, "total": 480}
<- {"id": 7, "ok": true, "result": { ... }}
<- {"id": 8, "ok": false, "error": {"code": "protected_folder", "message": "..."}}
```

The server prints `{"event":"ready"}` once when it is up. Methods: `ping, get_config, set_config, reset_config, get_categories, quick_folders, analyze, organize, undo, cancel, get_history, clear_history`.

Error codes the UI knows about: `cancelled, busy, folder_not_found, not_a_folder, protected_folder, no_permission, invalid_setting, already_undone, not_found, internal, unsupported_platform, web_preview_only`.

I chose stdin/stdout over a local HTTP server because there are no ports, no firewall prompt, and nothing to start or stop separately: the process lives and dies with the app.

## Sorting algorithm

1. List the folder (optionally walk subfolders). Skip symlinks, hidden files, system files, unfinished downloads (`.crdownload`, `.part`, ...) and ignored types.
2. For each file, try the longest extension candidate first: `a.b.tar.gz` tries `.b.tar.gz`, `.tar.gz`, `.gz` (up to 3 parts). Matching is case-insensitive. The first hit in the rules table wins.
3. No match: `Others`, or leave the file in place if that option is on.
4. Destination is `<folder>/<Category>/<name>`. If that exists (or another file in the same plan wants it), the name becomes `name (1).ext`, `name (2).ext`, and so on.
5. A file already inside its own category folder is not moved again.

The preview runs steps 1 to 5 without touching anything. Organize executes exactly that plan.

## Undo and safety

- Every move is written to a journal entry (`from`, `to`) as it happens. The run is saved to `history.json` even when it was cancelled or crashed half-way.
- Undo moves files back in reverse order. If the original spot is now taken, the file returns as `name (restored 1).ext`. Nothing is overwritten and nothing is deleted.
- History keeps the last 25 runs.
- One file failing (locked, permission denied) is recorded and the run continues.
- Drive roots and system folders (Windows, Program Files, ProgramData, the `Users` folder itself, `/usr`, `/etc`, `/System`, ...) are refused with `protected_folder`.
- Category names are validated: no path separators, no reserved Windows names (`CON`, `NUL`, ...), no trailing dots.

## Data on disk

`%APPDATA%\SmartFileOrganizer` on Windows (override with `SFO_DATA_DIR`):

- `config.json`: theme, include-subfolders, hidden/unknown-file options, ignored extensions, custom rules
- `history.json`: runs with their move journals

A corrupt file is replaced by defaults instead of crashing.

## Flutter app (`app/lib/`)

```
main.dart, theme.dart, models.dart, utils.dart
app_controller.dart          state + calls into the engine
engine_factory.dart          picks the engine per platform
engine/                      Engine interface, Dart port of the rules and planner,
                             preview engine, default categories, config/store
backend/backend_client.dart  finds and starts the Python process, speaks the protocol
screens/                     splash, home shell (nav), organize, history, settings
widgets/                     app logo (drawn in code), panel
```

Layout adapts from about 320 px wide: side rail on wide windows, bottom bar on narrow or short ones.

## Keeping three engines honest

The Python and Dart engines must give identical answers. `app/tool/compare_engines.py` runs the same scenarios through both and diffs the results; see [TESTING.md](TESTING.md).
