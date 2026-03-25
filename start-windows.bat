@echo off
setlocal EnableExtensions

set "WSL_LAUNCHER_ROOT=~/deer-flow-launcher"
set "START_SCRIPT=%WSL_LAUNCHER_ROOT%/scripts/start-wsl-launcher.sh"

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
  wsl -d "%DEER_FLOW_WSL_DISTRO%" bash -lc "test -f '%START_SCRIPT%'"
) else (
  wsl bash -lc "test -f '%START_SCRIPT%'"
)
if errorlevel 1 (
  echo [ERR ] WSL launcher is not installed at %WSL_LAUNCHER_ROOT%.
  echo [INFO] Install the launcher checkout in WSL first, then run start-windows.bat again.
  echo [INFO] Suggested setup:
  echo [INFO]   1^) wsl
  echo [INFO]   2^) cd ~
  echo [INFO]   3^) git clone ^<launcher-repo^> deer-flow-launcher
  goto :fail
)

echo [INFO] Launching DeerFlow via WSL...
if defined DEER_FLOW_WSL_DISTRO (
  wsl -d "%DEER_FLOW_WSL_DISTRO%" bash "%START_SCRIPT%"
) else (
  wsl bash "%START_SCRIPT%"
)
set "EXITCODE=%ERRORLEVEL%"

endlocal
exit /b %EXITCODE%

:fail
endlocal
exit /b 1
