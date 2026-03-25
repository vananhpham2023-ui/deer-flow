@echo off
setlocal EnableExtensions

set "WSL_LAUNCHER_ROOT=~/deer-flow-launcher"
set "STOP_SCRIPT=%WSL_LAUNCHER_ROOT%/scripts/stop-wsl-launcher.sh"

wsl --status >nul 2>nul
if errorlevel 1 (
  echo [ERR ] wsl is unavailable. Install WSL and try again.
  goto :fail
)

if defined DEER_FLOW_WSL_DISTRO (
  for /f "delims=" %%i in ('wsl -l -q 2^>nul') do (
    if /I "%%i"=="%DEER_FLOW_WSL_DISTRO%" set "WSL_FOUND=1"
  )
  if not defined WSL_FOUND (
    echo [ERR ] WSL distro "%DEER_FLOW_WSL_DISTRO%" is unavailable.
    goto :fail
  )
  wsl -d "%DEER_FLOW_WSL_DISTRO%" bash -lc "test -f '%STOP_SCRIPT%'"
) else (
  wsl bash -lc "test -f '%STOP_SCRIPT%'"
)
if errorlevel 1 (
  echo [ERR ] WSL launcher is not installed at %WSL_LAUNCHER_ROOT%.
  echo [INFO] Install the launcher checkout in WSL first, then run stop-windows.bat again.
  goto :fail
)

if defined DEER_FLOW_WSL_DISTRO (
  wsl -d "%DEER_FLOW_WSL_DISTRO%" bash "%STOP_SCRIPT%"
) else (
  wsl bash "%STOP_SCRIPT%"
)
set "EXITCODE=%ERRORLEVEL%"
endlocal
exit /b %EXITCODE%

:fail
endlocal
exit /b 1
