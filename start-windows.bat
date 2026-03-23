@echo off
setlocal EnableExtensions

rem Ensure we run from repo root (where this bat lives).
set "REPO_ROOT=%~dp0"
set "EXPECTED_BRANCH=custom"

pushd "%REPO_ROOT%"

for /f "delims=" %%i in ('git rev-parse --abbrev-ref HEAD 2^>nul') do set "CURRENT_BRANCH=%%i"
if not defined CURRENT_BRANCH (
  echo [ERR ] git is unavailable or this is not a git repository.
  goto :fail
)

if /I not "%CURRENT_BRANCH%"=="%EXPECTED_BRANCH%" (
  echo [ERR ] Current branch is "%CURRENT_BRANCH%". Switch to "%EXPECTED_BRANCH%" before startup.
  goto :fail
)

echo [INFO] Backing up local custom changes before startup...
powershell -NoLogo -NoProfile -Command "& '.\backup-custom.bat'"
if errorlevel 1 (
  echo [ERR ] backup-custom.bat failed. Startup aborted.
  goto :fail
)

echo [INFO] Syncing official upstream main...
git switch main
if errorlevel 1 (
  echo [ERR ] Failed to switch to main.
  goto :fail
)

git pull --ff-only origin main
if errorlevel 1 (
  echo [ERR ] Failed to fast-forward pull origin/main.
  git switch custom >nul 2>nul
  goto :fail
)

git switch custom
if errorlevel 1 (
  echo [ERR ] Failed to switch back to custom.
  goto :fail
)

git merge main
if errorlevel 1 (
  echo [ERR ] Automatic merge from main into custom hit a conflict. Startup stopped.
  echo [INFO] Resolve the merge conflict manually, then run start-windows.bat again.
  echo [INFO] Suggested next steps:
  echo [INFO]   1) git status
  echo [INFO]   2) fix conflict markers in the listed files
  echo [INFO]   3) git add ...
  echo [INFO]   4) git commit
  goto :fail
)

echo [INFO] Launching local Windows startup flow...
powershell -NoProfile -ExecutionPolicy Bypass -File "%REPO_ROOT%scripts\start-windows.ps1"
if errorlevel 1 (
  goto :fail
)

popd

endlocal
exit /b 0

:fail
echo.
set /p _DEERFLOW_PAUSE=Press Enter to close this window...
popd
endlocal
exit /b 1
