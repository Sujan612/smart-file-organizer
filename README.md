# Smart File Organizer

![Flutter](https://img.shields.io/badge/UI-Flutter-02569B?logo=flutter&logoColor=white)
![Python](https://img.shields.io/badge/engine-Python%203.9%2B-3776AB?logo=python&logoColor=white)
![License](https://img.shields.io/badge/license-MIT-green)

Sorts the loose files in a folder (Downloads, Desktop, ...) into category folders such as Images, Documents and Archives.

**Preview first. Never overwrite. Always undoable.**

The UI is Flutter. The desktop sorting engine is Python (standard library only), with a Dart port for Android, iOS and the web preview.

**Contents:** [Screenshots](#screenshots) · [Features](#features) · [How it works](#how-it-works) · [Quick start](#quick-start-windows) · [Platforms](#platforms-and-screen-sizes) · [Testing](#testing) · [Releases](#build-a-release)

## Why I built it

I built it because my Downloads folder was a mess and the sorting scripts I had written before would overwrite files, cut `.tar.gz` into `.gz`, and had no way back.

## Screenshots

These are from the browser preview build, which runs the same classification rules and uses the same layout as the desktop app.

| Splash | Preview before moving | 
|---|---|
| ![Splash](docs/screenshots/01-splash.png) | ![Preview](docs/screenshots/02-preview.png) |

| Settings | Dark theme | Phone width |
|---|---|---|
| ![Settings](docs/screenshots/03-settings.png) | ![Dark](docs/screenshots/04-dark.png) | ![Mobile](docs/screenshots/05-mobile.png) |

## Features

- Pick a folder (dialog, typed path, or quick chips) and preview where each file would go
- Organize with progress and a Stop button; what was already moved is kept
- Undo any of the last 25 runs, even after restarting the app
- Handles `.tar.gz`, `.JPG` vs `.jpg`, names with many dots, Unicode names, no extension
- Name clash becomes `name (1).ext` instead of an overwrite
- Custom rules (`.psd` to `Design work`), ignored types, hidden-file and unknown-file options, light and dark theme
- Refuses system folders; skips symlinks, hidden and system files

## How it works

```mermaid
flowchart LR
    UI[Flutter UI] -->|desktop: JSON lines| PY[Python engine]
    UI -->|Android / iOS| DART[Dart engine]
    UI -->|web| PRE[Dart classifier, preview only]
```

The same scenarios are run through the Python and Dart engines and the results must match.

## Project layout

```
backend/    Python engine (stdlib only), JSON-lines server, 66 unit tests
app/        Flutter app (UI), Dart port of the engine for mobile and web
docs/       Planning, architecture, tech stack, testing, screenshots
scripts/    Release build scripts (Windows, macOS/Linux)
```

More detail: [Architecture](docs/ARCHITECTURE.md) | [Tech stack](docs/TECH_STACK.md) | [Testing](docs/TESTING.md) | [Planning](docs/PLANNING.md)

## Quick start (Windows)

Requirements: Flutter 3.24+ with Windows desktop enabled, Python 3.9+ on PATH.

```powershell
git clone https://github.com/Sujan612/smart-file-organizer.git
cd smart-file-organizer/app
flutter pub get   # if you see "Member not found: platform", delete pubspec.lock first
flutter run -d windows
```

The app finds `backend\server.py` by itself and starts it with `python` (or `py -3`). To point at another copy: `$env:SFO_BACKEND="C:\path\to\server.py"`.

The Windows runner (`app/windows`) is already in the repo with the app icon.

## Platforms and screen sizes

| Platform | Engine | What works |
|---|---|---|
| Windows 10/11 | Python | Everything. Run and tested on Windows. |
| macOS, Linux | Python | Everything (Linux engine tested here; macOS untested) |
| Android | Dart port of the engine | Everything, once "All files access" is granted |
| iOS | Dart port of the engine | Everything inside folders you pick in the Files app |
| Web browsers | Dart classifier only | **Preview only**: choose files, see where each would go. Browsers cannot move files on your computer. |

All three engines return identical results (see Testing). The layout adapts from about 320 px wide upward: side rail on wide windows, bottom bar on narrow or short ones, stacked rows on small widths.

### Android

```powershell
cd app
flutter create --platforms=android .
```
Add to `android/app/src/main/AndroidManifest.xml`, inside `<manifest>`:
```xml
<uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE"/>
<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>
<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>
```
and add `android:requestLegacyExternalStorage="true"` to the `<application>` tag. Then `flutter run -d <device>`. On first use the app opens the system screen to grant "All files access". Google Play restricts that permission, so this build is for installing directly (APK), not for the Play Store.

### iOS (needs a Mac with Xcode)

```bash
cd app && flutter create --platforms=ios .
```
In `ios/Runner/Info.plist` add `UISupportsDocumentBrowser` = true and `LSSupportsOpeningDocumentsInPlace` = true. iOS only lets an app touch folders you pick through the Files app, so use Browse to choose a folder (for example one in "On My iPhone" or iCloud Drive).

### Web

`flutter run -d chrome` or `flutter build web`. Preview mode only, in every browser.

### macOS

`flutter create --platforms=macos .`, then set `com.apple.security.app-sandbox` to `false` in `macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`. A sandboxed app cannot start Python or read Downloads. Build with `./scripts/build_unix.sh`.

### Linux

Install `python3`, then `flutter create --platforms=linux .` and `flutter run -d linux`. Build with `./scripts/build_unix.sh`.

## Testing

```powershell
cd backend
python -m unittest discover -s tests -v
cd ..\app
flutter test
flutter analyze
dart run tool/engine_check.dart          # Dart engine: 85 checks
python tool/compare_engines.py           # Python engine vs Dart engine, same scenarios, must be identical
```

## Build a release

```powershell
.\scripts\build_windows.ps1
```
Produces `app\build\windows\x64\runner\Release\` with `backend\sfo_backend.exe` inside it. Zip that folder to share it.

## Manual check (about 5 minutes)

1. Splash animates, then the app opens. Rename `backend` temporarily: the splash must show an error with Try again.
2. Make a scratch folder with `a.JPG`, `b.pdf`, `c.tar.gz`, `d.xyz`, `a.png` and `Images\a.png`.
3. Preview: 5 files, `a.png` shows as renamed. Confirm: `c.tar.gz` is in Archives, `a (1).png` exists.
4. History > Undo: the folder is back to how it started.
5. Settings: add rule `.xyz` -> `Special`, preview again; switch to Dark.
6. Try Downloads with "Include subfolders" on a copy first.

## Data

Settings and history live in `%APPDATA%\SmartFileOrganizer` (`config.json`, `history.json`).

## Known limitations

- macOS and iOS builds have not been run yet.
- The web version can only preview; browsers cannot move files.
- Android needs "All files access", which Google Play restricts, so install the APK directly.

## License

[MIT](LICENSE)
