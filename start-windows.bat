@echo off
setlocal

rem Ensure we run from repo root (where this bat lives).
set "REPO_ROOT=%~dp0"

rem Use PowerShell to run the main script. Bypass for this process only.
pushd "%REPO_ROOT%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%REPO_ROOT%scripts\start-windows.ps1"
popd

endlocal
