# Smart File Organizer: Planning Document

Version 1.1 · Owner: Sujan · Platforms: Windows, macOS, Linux (Python engine); Android, iOS (Dart engine); web (preview only)

## 1. Vision and scope

**Problem.** Folders like Downloads fill up with mixed files. Sorting them by hand is slow, and scripts that move files blindly are risky: they overwrite, they split `.tar.gz` wrongly, and they can't be undone.

**Product.** A small desktop app that sorts the loose files in a folder into category folders (Images, Documents, Archives, ...). It always shows a preview first, never overwrites anything, and every run can be undone.

**In scope (v1.0):** folder picker and quick folders, preview, organize with progress and stop, undo, history, settings (theme, hidden files, unknown files, ignored types, custom rules), splash/logo, Windows packaging.

**Platform reach (v1.1):** a Python process cannot run on phones or in a browser, so the app picks an engine per platform (section 5). Browsers cannot move local files at all, so the web build is a preview tool by design.

**Out of scope (v1.0):** cloud sync, scheduling/watch-folder, duplicate detection, sorting by date, multi-language UI, auto-update, Microsoft Store packaging. See the roadmap (section 12).

## 2. Users and key scenarios

| Scenario | Success looks like |
|---|---|
| Clean up Downloads | Pick Downloads, preview, confirm; files land in category folders in seconds |
| "That was a mistake" | History > Undo puts every file back, even after restarting the app |
| Two files with one name | Both survive: the second becomes `name (1).ext` |
| Unusual file types | Go to `Others`, or stay in place if the user prefers |
| Personal conventions | Custom rule `.psd -> Design work` is honored |

## 3. Requirements

### Functional
- F1 Choose a folder by dialog, typing a path, or quick chips (Downloads, Desktop, Documents).
- F2 Preview: counts and sizes per category, files that would be renamed, files that would be left alone and why.
- F3 Organize exactly what the preview showed, with progress, and a Stop button that keeps what was already moved.
- F4 Undo any of the last 25 runs. Undo never overwrites; if the original spot is taken the file comes back as `name (restored 1).ext`.
- F5 Option to include subfolders (files are moved up into category folders).
- F6 Settings persist between launches.
- F7 Classification is correct for compound extensions (`.tar.gz`), any letter case (`.JPG`), names with many dots, Unicode names, and names without extension.

### Non-functional
- N1 **Safety first:** no overwrites, no deletes, protected system folders refused, symlinks never followed.
- N2 **Responsive:** UI never blocks; 3,000 files preview + organize + undo in about 1 second (measured, section 9).
- N3 **Robust:** one failing file never stops a run; corrupt settings/history files fall back to defaults; a crash mid-run still leaves an undo journal.
- N4 **Lean stack:** standard library on the Python side, one Flutter package.
- N5 Accessible: keyboard navigable, reduced-motion respected, light and dark themes.

## 4. Technology decisions

| Layer | Choice | Why | Rejected |
|---|---|---|---|
| UI | Flutter (Dart), Material 3 | Requested; good desktop support | Flet (API churn), Electron (heavy) |
| Core | Python 3.9+, **standard library only** | Requested; your original logic lives here | FastAPI/uvicorn (adds a web server, ports and 3 dependencies for what is a local call) |
| Bridge | Child process, **JSON lines over stdin/stdout** | No ports, no firewall prompts, no sockets; trivial to test | HTTP sidecar, FFI |
| State | `ChangeNotifier` (built into Flutter) | One controller is enough | Riverpod, Bloc |
| Persistence | Two JSON files, written atomically | Human-readable, nothing to install | SQLite |
| Folder dialog | `file_picker` | Flutter has no native folder dialog | none; the only third-party package |
| Packaging | PyInstaller (engine) + `flutter build windows` | Standard | |

## 5. Architecture

```
+--------------------------- Flutter app ---------------------------+
|  Screens: Splash | Organize | History | Settings                  |
|         ^ draw state             | user actions                   |
|  AppController (ChangeNotifier): state + every engine call        |
|         |                                                         |
|  BackendClient: spawns engine, sends/receives JSON lines          |
+----------------------------|--------------------------------------+
                             |  stdin / stdout  (one JSON per line)
+----------------------------v--------------------------------------+
|  server.py   reads lines, runs long jobs on a worker thread       |
|  service.py  methods, one-job-at-a-time, progress throttling      |
|  engine.py   validate_root > build_plan > execute_plan > undo     |
|  rules.py    extension parsing, classification, validation        |
|  storage.py  config.json + history.json (atomic writes)           |
+--------------------------------------------------------------------+
```

**Three engines, one contract.** The UI talks to an abstract `Engine` (`start`, `call`, `dispose`). `createEngine()` chooses:

| Platform | Engine | Notes |
|---|---|---|
| Windows, macOS, Linux | `BackendClient` (Python process) | the original design |
| Android, iOS | `DartEngine` (`lib/engine/`) | a line-for-line port of the Python rules, planner, executor and undo; settings in the app support folder; Android asks for All files access first |
| Web | `PreviewEngine` | classifies the files the user picks; `organize` and `undo` return `web_preview_only` |

The cost of this choice is that the logic exists twice. Two safeguards keep the copies honest: the default category map is generated from the single `categories.json` (`tool/gen_categories.py`), and `tool/compare_engines.py` runs identical scenarios through both engines and fails on any difference.

**Engine discovery (BackendClient):** (1) `backend/sfo_backend.exe` next to the app (release), (2) `SFO_BACKEND` environment override, (3) `backend/server.py` found by walking up from the working directory, run with `python` or `py -3` (development). Each is tried in turn; if all fail, the splash screen explains what was tried and offers Try again.

## 6. Engine protocol

One UTF-8 JSON object per line. `stdout` carries protocol only; logs go to `stderr`.

```
app -> engine   {"id":3,"method":"organize","params":{"folder":"C:\\Users\\me\\Downloads"}}
engine -> app   {"event":"ready","version":"1.0.0"}                       once at start
                {"event":"progress","id":3,"phase":"organize","done":40,"total":128,"current":"a.png"}
                {"id":3,"ok":true,"result":{...}}
                {"id":3,"ok":false,"error":{"code":"folder_not_found","message":"..."}}
```

| Method | Params | Result |
|---|---|---|
| `ping` | | version, platform, data_dir |
| `get_config` / `set_config{patch}` / `reset_config` | | full config |
| `get_categories` | | category -> extensions (built-in + custom) |
| `quick_folders` | | existing Downloads/Desktop/Documents |
| `analyze` (long) | folder, include_subfolders? | summary, items (first 1000), skipped counts |
| `organize` (long) | folder, include_subfolders? | id, moved, failed, skipped, bytes, cancelled, errors, can_undo |
| `undo` (long) | id | restored, missing, failed, complete |
| `cancel` | | whether a job was running |
| `get_history` / `clear_history` | | entries (without move lists) |

Error codes the UI relies on: `cancelled`, `busy`, `folder_not_found`, `not_a_folder`, `protected_folder`, `no_permission`, `invalid_setting`, `already_undone`, `not_found`, `internal`.

## 7. Core algorithm

### 7.1 Classifying a file name
1. System files (`desktop.ini`, `Thumbs.db`, `.DS_Store`) are always left alone.
2. List every possible extension, longest first (`a.b.tar.gz` -> `.b.tar.gz`, `.tar.gz`, `.gz`, up to 3 parts). Lowercase for matching, original case kept for renaming.
3. If any candidate is in the **ignored** list (for example `.crdownload`) the file is left alone.
4. The first candidate found in the rule map wins (so `.tar.gz` beats `.gz`). Custom rules override built-ins.
5. No match: category `Others`, or left in place when "Leave in place" is set.

Fixes versus the original script: `.tar.gz` handled generally (not through a hardcoded list), case-insensitive, hidden/in-progress files skipped, name clashes renamed instead of crashing or overwriting, all moves journaled.

### 7.2 Planning (shared by Preview and Organize)
- Scan with `os.scandir`, sorted by name for repeatable results.
- Skip: hidden (dot-name or Windows hidden/system attribute), symlinks and junctions, unreadable items.
- With subfolders on: never enter `.git`, `node_modules`, `__pycache__`, `venv`, `site-packages`, any dot-folder, or a top-level folder that is already a category folder.
- Destination = `<root>/<category>/<name>`. If taken (on disk or by an earlier planned file) the name becomes `stem (1)ext`, `stem (2)ext`, ... keeping compound extensions intact.
- If a category's folder path is occupied by a *file*, that category is reported as "blocked" instead of crashing.

### 7.3 Executing
- Organize **re-plans** instead of trusting a stale preview.
- Per file: create the category folder if needed, re-check the destination (it may have appeared since planning), move, append `{src, dst}` to the journal. Any exception is recorded against that file and the run continues.
- The journal is saved every 250 moves and in a `finally` block, so a Stop, an exception or a crash still leaves an undoable record.
- Stop is checked between files; the current file always finishes.

### 7.4 Undo
Walk the journal backwards. Missing file: counted, skipped. Original spot occupied: restore as `name (restored 1).ext`. Remove only the category folders this run created, and only if empty. A run is marked undone only when everything was handled; a partial undo can be retried.

## 8. Data model

`config.json` in `%APPDATA%\SmartFileOrganizer` (override with `SFO_DATA_DIR`):

```json
{"include_subfolders": false, "ignore_hidden": true, "unknown_handling": "others",
 "ignored_extensions": [".crdownload", ".part", ".tmp"],
 "custom_rules": {".psd": "Design work"}, "theme": "system", "last_folder": ""}
```

`history.json`: newest first, capped at 25 runs. Each entry: id, created_at (UTC), folder, moved/failed/skipped/bytes, cancelled, undone, created_dirs, and `moves: [{src, dst}]`.

Validation: extensions are normalized (`JPG` -> `.jpg`); folder names reject path separators, `..`, Windows-reserved names (`CON`, `NUL`...), trailing dots/spaces and anything over 64 characters, so a custom rule can never write outside the chosen folder.

## 9. Test plan and results

Backend: `cd backend && python -m unittest discover -s tests -v` (66 tests, standard library only).

| Area | What is covered |
|---|---|
| Extensions | `.tar.gz` and all compound defaults, `.JPG`, many dots, dotfiles, no extension, `a..txt`, Unicode (Nepali) names, custom-rule override, longest-match rule, validation of bad names |
| Planning | categories, unknown handling both ways, hidden/ignored/system/symlink skips, collisions (existing file, between sources, compound extensions), recursion pruning, category folder blocked by a file, unreadable subfolder, deterministic order |
| Safety | drive root, `/etc`, `/usr`, home-level folders refused; missing path; file instead of folder; quotes and spaces in pasted paths |
| Run and undo | content hash identical after move; second run moves nothing; no overwrite; undo restores, removes only created folders, handles taken original spot, deleted files, double undo, recursive restore; one locked file does not stop the run; file vanishing between preview and move; destination appearing after planning; cancel keeps an undoable journal; progress ends at total |
| Storage | defaults, round trip, invalid updates rejected and not saved, corrupt config/history fall back, partial config keeps good fields, atomic write leaves no temp file, history cap and ordering |
| Protocol | real `server.py` over pipes: full flow, malformed requests do not kill the server, busy/cancel, clean exit on stdin close, stdout carries only JSON, 60 back-to-back requests never report "busy" |
| Scale | 3,000 files: preview + organize + undo with all files intact |
| Packaging | PyInstaller one-file engine built and driven over the protocol |

Bugs found by testing and fixed: (1) a malformed `params` value (`[]`) was silently accepted; (2) a race where the engine replied *before* releasing its job slot, so a fast client could receive a false "busy" (reproduced about 1 run in 6, regression test added); (3) the logo's highlight strip poked outside the folder's rounded corners.

Dart engine (Android/iOS): `dart run tool/engine_check.dart` runs 85 checks (classification, failing and vanishing files, destination race, cancel then undo, undo edge cases, corrupt settings/history, protected folders, 3,000 files in about 1 s, web preview). `python tool/compare_engines.py` runs 8 scenarios through both engines (classification zoo, collisions, recursion pruning, blocked category, custom rules, settings validation, folder validation, hidden files) including undo and double undo; results and resulting files must be identical. The comparison was mutation-tested (deliberately breaking the Dart engine made it fail).

Flutter: `flutter test` runs `test/utils_test.dart` (helpers and model parsing). The JSON keys read by the Dart models were cross-checked against real engine output. **Manual UI checklist for first run** is in README.md.

## 10. UI plan

Design: ink (#1B2432) and teal (#0E9F8E) with three index-tab colors (amber, coral, indigo) taken from the logo. Each category gets a stable color. System font, sentence-case labels, one animated moment (the splash).

- **Splash:** logo tabs rise out of the folder, name fades in, "Starting engine" bar; on failure the same screen shows the reason and Try again. Minimum 2.2 s, fades into the app.
- **Organize:** folder field + Browse + quick chips, subfolders switch, Preview changes. Preview panel with colored bars per category, skipped reasons, expandable file list, Move button with confirmation. Progress panel with Stop. Result panel with Undo.
- **History:** run list with Undo and Clear history, both confirmed.
- **Settings:** theme, hidden files, unknown files, ignored types, custom rules, built-in folder list, reset, about.
- Navigation rail on wide windows, bottom bar below 760 px.

## 11. Risks

| Risk | Mitigation |
|---|---|
| Python not installed (dev) | Splash explains and lists what was tried; release bundles the engine |
| Antivirus flags the one-file exe | Build with `--onedir` if needed; sign the release |
| File open in another program | Reported per file; run continues |
| Android Play Store policy on All files access | Distribute as APK; revisit with the Storage Access Framework if a store release is wanted |
| iOS only reaches folders the user picks | Browse flow; documented limit |
| Very large folders | Streamed progress; preview shows first 1000 files, counts are complete |
| Windows long paths | Move errors are reported per file |

## 12. Roadmap

1. v1.0 (this plan). 2. Watch-folder auto-organize. 3. Sort by date option. 4. Duplicate finder. 5. Multi-language UI. 6. Installer (Inno Setup) and Microsoft Store.
