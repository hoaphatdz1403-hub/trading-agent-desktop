@echo off
setlocal EnableExtensions DisableDelayedExpansion
pushd "%~dp0.." || exit /b 1
set "identity=publisher.store-identity.json"
if not "%~1"=="" set "identity=%~f1"
where.exe node.exe >nul 2>nul
if errorlevel 1 (
  echo Install Node.js 24 LTS for Windows x64 from https://nodejs.org/ and try again.
  goto failed
)
if exist "%identity%" goto ready
if not "%~1"=="" (
  echo Identity file not found.
  goto failed
)
copy /-Y "Packaging\Windows\Store\identity.example.json" "%identity%" >nul
if errorlevel 1 goto failed
echo Enter the four exact values from Partner Center. Never enter passwords or API keys.
echo Save and close Notepad to continue.
start "" /wait "%SystemRoot%\System32\notepad.exe" "%identity%"
:ready
node.exe scripts\windows-build.mjs --store "%identity%"
if errorlevel 1 goto failed
echo The package is ready for manual review in dist\windows\store.
echo Compare AppxManifest.xml with Partner Center before submitting.
if "%~1"=="" start "" "%SystemRoot%\explorer.exe" "%CD%\dist\windows\store"
popd
if "%~1"=="" pause
exit /b 0
:failed
echo No new package has been verified. Check publisher.store-identity.json and try again.
popd
if "%~1"=="" pause
exit /b 1
