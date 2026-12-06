# Tech stack

| Part | What | Why this one |
|---|---|---|
| UI | Flutter 3.24+ / Dart, Material 3 | One codebase for desktop, Android, iOS and web |
| State | `ChangeNotifier` (built in) | One controller is enough; no state library needed |
| Core logic (desktop) | Python 3.9+, standard library only | Kept my original logic; nothing to `pip install` to run it |
| Core logic (mobile, web) | Dart port of the same rules | Python cannot run on phones or in a browser |
| Bridge | Child process, JSON lines over stdin/stdout | No ports or firewall prompts |
| Storage | Two JSON files, atomic writes | Readable, nothing to install |
| Packaging | PyInstaller (engine) + `flutter build` | Ships the engine next to the app |
| Tests | `unittest`, `flutter test`, a Dart check script, a Python-vs-Dart comparison | See [TESTING.md](TESTING.md) |

## Flutter packages

| Package | Used for |
|---|---|
| `file_picker` (>=8.1.0 <9.0.0) | Native folder dialog, which Flutter lacks. Pinned below 9 because 9.x broke the build for me (`Member not found: platform`) |
| `path_provider` | App data folder on mobile |
| `permission_handler` | "All files access" on Android |
| `flutter_lints` (dev) | Lints |

## Things I decided not to use

- FastAPI/uvicorn: a web server, a port and three dependencies for what is a local function call
- SQLite: history and settings are small; JSON is easier to inspect
- Riverpod/Bloc: more structure than one controller needs
- Electron: much heavier than Flutter for the same UI

## Platform notes

- **Windows:** engine is `sfo_backend.exe` in a `backend/` folder beside the app. In development it runs `backend/server.py` with `python` or `py -3`. Set `SFO_BACKEND` to use another copy.
- **Android:** needs `MANAGE_EXTERNAL_STORAGE` ("All files access"). Google Play restricts it, so this is an APK-install build.
- **iOS:** only folders picked through the Files app are reachable.
- **macOS:** App Sandbox must be off, otherwise the app cannot start Python or read Downloads.
- **Web:** preview only. The browser reads file names and sizes; nothing is uploaded.
