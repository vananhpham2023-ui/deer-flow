@echo off
setlocal EnableExtensions

set "REPO_ROOT=%~dp0"
pushd "%REPO_ROOT%"

powershell -NoProfile -ExecutionPolicy Bypass -File "%REPO_ROOT%scripts\stop-windows.ps1"
set "EXITCODE=%ERRORLEVEL%"

popd
endlocal
exit /b %EXITCODE%
