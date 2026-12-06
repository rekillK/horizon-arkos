@echo off
setlocal
set "SCRIPT_DIR=%~dp0"
set "RES_DIR=%SCRIPT_DIR%resources"

echo ================================================================================
echo        HORIZON 26.3 - MINECRAFT ASSET INSTALLER FOR R36S (dArkOSRE)
echo ================================================================================
echo.
if not exist "%RES_DIR%" mkdir "%RES_DIR%"

powershell -NoProfile -Command ^
  "$ProgressPreference='SilentlyContinue';" ^
  "Invoke-WebRequest -Uri 'https://piston-data.mojang.com/v1/objects/e877b6a07acd633fb3bb475002175cec036e7b87/client.jar' -OutFile '%SCRIPT_DIR%client_temp.jar';" ^
  "Add-Type -AssemblyName System.IO.Compression.FileSystem;" ^
  "$zip=[System.IO.Compression.ZipFile]::OpenRead('%SCRIPT_DIR%client_temp.jar');" ^
  "foreach($e in $zip.Entries){ if($e.FullName -match '^(assets/|data/|version\.json$|pack\.mcmeta$|pack\.png$)' -and -not $e.FullName.EndsWith('/')){ $dst=Join-Path '%RES_DIR%' $e.FullName; $dir=Split-Path $dst -Parent; if(-not (Test-Path $dir)){New-Item -ItemType Directory -Force -Path $dir|Out-Null}; [System.IO.Compression.ZipFileExtensions]::ExtractToFile($e,$dst,$true) } };" ^
  "$zip.Dispose();" ^
  "Remove-Item '%SCRIPT_DIR%client_temp.jar' -Force;" ^
  "Invoke-WebRequest -Uri 'https://piston-meta.mojang.com/v1/packages/abfaa525f923f807df8b4e4d29c1b5e3a104adbe/34.json' -OutFile '%RES_DIR%\asset-index.json'"

echo Done! Assets installed into %RES_DIR%.
pause
