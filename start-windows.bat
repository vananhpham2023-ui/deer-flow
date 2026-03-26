@echo off
setlocal EnableExtensions

set "WSL_LAUNCHER_ROOT=$HOME/deer-flow-launcher"
set "START_SCRIPT=$HOME/deer-flow-launcher/scripts/start-wsl-launcher.sh"
set "APP_URL=http://localhost:2026"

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
  wsl -d "%DEER_FLOW_WSL_DISTRO%" bash -ic "test -f %START_SCRIPT%"
) else (
  wsl bash -ic "test -f %START_SCRIPT%"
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
  wsl -d "%DEER_FLOW_WSL_DISTRO%" bash -ic "cd \"$HOME\" && bash %START_SCRIPT%"
) else (
  wsl bash -ic "cd \"$HOME\" && bash %START_SCRIPT%"
)
set "EXITCODE=%ERRORLEVEL%"

if not "%EXITCODE%"=="0" (
  endlocal
  exit /b %EXITCODE%
)

echo [INFO] Waiting for DeerFlow at %APP_URL% ...
set "READY=0"
for /l %%i in (1,1,60) do (
  curl.exe -fsS -o nul "%APP_URL%" >nul 2>nul
  if not errorlevel 1 (
    set "READY=1"
    goto :open
  )
  powershell -NoProfile -Command "Start-Sleep -Seconds 1" >nul 2>nul
)

echo [ERR ] DeerFlow did not become ready at %APP_URL% within 60 seconds.
endlocal
exit /b 1

:open
echo [INFO] Opening browser: %APP_URL%
start "" "%APP_URL%"

endlocal
exit /b %EXITCODE%

:fail
endlocal
exit /b 1
