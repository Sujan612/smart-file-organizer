# Builds the Python engine, then the Flutter app, and places the engine inside the app folder.
$ErrorActionPreference = "Stop"
Push-Location "$PSScriptRoot\..\backend"
python -m pip install --upgrade pyinstaller
python -m PyInstaller --noconfirm --onefile --name sfo_backend `
  --paths . --add-data "sfo\categories.json;sfo" server.py
Pop-Location

Push-Location "$PSScriptRoot\..\app"
flutter pub get
flutter build windows --release
Pop-Location

$out = "$PSScriptRoot\..\app\build\windows\x64\runner\Release"
New-Item -ItemType Directory -Force "$out\backend" | Out-Null
Copy-Item "$PSScriptRoot\..\backend\dist\sfo_backend.exe" "$out\backend\sfo_backend.exe" -Force
Write-Host "Done: $out"
