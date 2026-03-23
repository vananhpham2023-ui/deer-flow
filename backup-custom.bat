@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "EXPECTED_BRANCH=custom"
set "EXPECTED_REMOTE=myorigin"

for /f "delims=" %%i in ('git rev-parse --abbrev-ref HEAD 2^>nul') do set "CURRENT_BRANCH=%%i"
if not defined CURRENT_BRANCH (
  echo [ERR ] git is unavailable or this is not a git repository.
  exit /b 1
)

if /I not "%CURRENT_BRANCH%"=="%EXPECTED_BRANCH%" (
  echo [ERR ] Current branch is "%CURRENT_BRANCH%". Switch to "%EXPECTED_BRANCH%" before backup.
  exit /b 1
)

git remote get-url "%EXPECTED_REMOTE%" >nul 2>nul
if errorlevel 1 (
  echo [ERR ] Remote "%EXPECTED_REMOTE%" is not configured.
  echo [INFO] Expected personal backup remote: https://github.com/vananhpham2023-ui/socialmedia-deer-flow.git
  exit /b 1
)

set "COMMIT_MESSAGE="
:collect_args
if "%~1"=="" goto after_args
if defined COMMIT_MESSAGE (
  set "COMMIT_MESSAGE=!COMMIT_MESSAGE! %~1"
) else (
  set "COMMIT_MESSAGE=%~1"
)
shift
goto collect_args

:after_args
if not defined COMMIT_MESSAGE (
  set /p "COMMIT_MESSAGE=Enter a commit message for this backup (press Enter to use the default commit message): "
)

if not defined COMMIT_MESSAGE (
  for /f "delims=" %%i in ('powershell -NoLogo -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss'"') do set "STAMP=%%i"
  set "COMMIT_MESSAGE=chore(custom): backup !STAMP!"
)

echo [INFO] Staging changes for %EXPECTED_BRANCH%...
echo [INFO] Local-only files are excluded: .env, frontend/.env, config.yaml, extensions_config.json, backend/.langgraph_api/, .opencode_review_diff.txt, nul

git add -A -- . ^
  ":(exclude)backend/.langgraph_api" ^
  ":(exclude).opencode_review_diff.txt" ^
  ":(exclude)nul"
if errorlevel 1 (
  echo [ERR ] git add failed.
  exit /b 1
)

git diff --cached --quiet --exit-code
if not errorlevel 1 (
  echo [INFO] No commit-worthy changes to back up. Pushing current %EXPECTED_BRANCH% anyway...
  git push "%EXPECTED_REMOTE%" "%EXPECTED_BRANCH%"
  exit /b %ERRORLEVEL%
)

git commit -m "!COMMIT_MESSAGE!"
if errorlevel 1 (
  echo [ERR ] git commit failed.
  exit /b 1
)

git push "%EXPECTED_REMOTE%" "%EXPECTED_BRANCH%"
if errorlevel 1 (
  echo [ERR ] git push failed.
  exit /b 1
)

echo [INFO] Backup complete.
exit /b 0
