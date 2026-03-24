$ErrorActionPreference = 'Stop'

function Resolve-RepoRoot {
  $scriptDir = $PSScriptRoot
  if (-not $scriptDir) {
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
  }
  $root = Resolve-Path -LiteralPath (Join-Path $scriptDir '..')
  return $root.Path
}

function Write-Info {
  param([Parameter(Mandatory = $true)][string]$Message)
  Write-Host "[INFO] $Message" -ForegroundColor Cyan
}

function Write-Warn {
  param([Parameter(Mandatory = $true)][string]$Message)
  Write-Host "[WARN] $Message" -ForegroundColor Yellow
}

function Write-Err {
  param([Parameter(Mandatory = $true)][string]$Message)
  Write-Host "[ERR ] $Message" -ForegroundColor Red
}

function Test-CommandExists {
  param([Parameter(Mandatory = $true)][string]$Name)
  return $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Test-GitAvailable {
  if (-not (Test-CommandExists 'git')) { return $false }
  try {
    & git --version | Out-Null
    return $true
  } catch {
    return $false
  }
}

function Get-GitProbeValueOrThrow {
  param(
    [Parameter(Mandatory = $true)][string[]]$GitArgs,
    [Parameter(Mandatory = $true)][string]$Label,
    [switch]$AllowEmpty
  )

  $result = & git @GitArgs 2>$null
  if ($LASTEXITCODE -ne 0) {
    Write-Err "Unable to determine git metadata for auto-update: $Label."
    Write-Host ''
    Write-Host 'Next steps:'
    Write-Host '  1) cd to repo root'
    Write-Host '  2) git status'
    Write-Host '  3) Verify your remote and branch setup'
    throw (New-StartupAbortException "Auto-update aborted because git metadata could not be determined: $Label.")
  }

  if (-not $result) {
    if ($AllowEmpty) {
      return $null
    }

    Write-Err "Git metadata for auto-update was empty: $Label."
    Write-Host ''
    Write-Host 'Next steps:'
    Write-Host '  1) cd to repo root'
    Write-Host '  2) git status'
    Write-Host '  3) Verify your remote and branch setup'
    throw (New-StartupAbortException "Auto-update aborted because git metadata was empty: $Label.")
  }

  return ($result | Select-Object -First 1).Trim()
}

function Get-RemoteOriginUrl {
  return Get-GitProbeValueOrThrow -GitArgs @('config', '--get', 'remote.origin.url') -Label 'origin URL'
}

function Is-OfficialOriginUrl {
  param([AllowNull()][string]$Url)
  if ($null -eq $Url) { return $false }
  $u = $Url.Trim()
  if ([string]::IsNullOrWhiteSpace($u)) { return $false }

  $normalized = $u.TrimEnd('/')
  if ($normalized.EndsWith('.git')) {
    $normalized = $normalized.Substring(0, $normalized.Length - 4)
  }

  $official = @(
    'https://github.com/bytedance/deer-flow',
    'git@github.com:bytedance/deer-flow',
    'ssh://git@github.com/bytedance/deer-flow'
  )

  return $official -contains $normalized
}

function Get-CurrentBranch {
  return Get-GitProbeValueOrThrow -GitArgs @('rev-parse', '--abbrev-ref', 'HEAD') -Label 'current branch'
}

function Get-UpstreamRef {
  return Get-GitProbeValueOrThrow -GitArgs @('rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{u}') -Label 'upstream branch'
}

function Test-PortFree {
  param([Parameter(Mandatory = $true)][int]$Port)

  try {
    $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    foreach ($listener in $listeners) {
      if ($listener.Port -eq $Port) {
        return $false
      }
    }
    return $true
  } catch {
    return $false
  }
}

function Get-PortOccupantInfo {
  param([Parameter(Mandatory = $true)][int]$Port)

  try {
    $connection = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction Stop | Select-Object -First 1
    if (-not $connection) {
      return $null
    }

    $process = Get-Process -Id $connection.OwningProcess -ErrorAction SilentlyContinue
    return [pscustomobject]@{
      Port = $Port
      ProcessId = $connection.OwningProcess
      ProcessName = $(if ($process) { $process.ProcessName } else { 'unknown' })
    }
  } catch {
    return $null
  }
}

function Wait-PortTcp {
  param(
    [Parameter(Mandatory = $true)][int]$Port,
    [int]$TimeoutSec = 120,
    [int]$PollMs = 500
  )

  $deadline = (Get-Date).AddSeconds($TimeoutSec)
  while ((Get-Date) -lt $deadline) {
    $client = $null
    $waitHandle = $null
    try {
      $client = New-Object System.Net.Sockets.TcpClient
      $iar = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
      $waitHandle = $iar.AsyncWaitHandle
      if ($waitHandle.WaitOne(500, $false)) {
        $client.EndConnect($iar)
        return $true
      }
    } catch {
    } finally {
      if ($waitHandle) {
        try { $waitHandle.Close() } catch { }
      }
      if ($client) {
        try { $client.Close() } catch { }
      }
    }
    Start-Sleep -Milliseconds $PollMs
  }
  return $false
}

function Wait-HttpOk {
  param(
    [Parameter(Mandatory = $true)][string]$Url,
    [int]$TimeoutSec = 120,
    [int]$PollMs = 500
  )

  $invokeWebRequestParams = @{
    Uri = $Url
    Method = 'GET'
    TimeoutSec = 5
  }
  $invokeWebRequestCommand = Get-Command 'Invoke-WebRequest' -ErrorAction SilentlyContinue
  if ($invokeWebRequestCommand -and $invokeWebRequestCommand.Parameters.ContainsKey('UseBasicParsing')) {
    $invokeWebRequestParams.UseBasicParsing = $true
  }

  $deadline = (Get-Date).AddSeconds($TimeoutSec)
  while ((Get-Date) -lt $deadline) {
    try {
      $resp = Invoke-WebRequest @invokeWebRequestParams
      if ($resp.StatusCode -eq 200) {
        return $true
      }
    } catch {
    }
    Start-Sleep -Milliseconds $PollMs
  }
  return $false
}

function Ensure-FileFromExample {
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][string]$ExamplePath,
    [switch]$AllowEmptyJson
  )

  if (Test-Path -LiteralPath $Path) { return }

  $parent = Split-Path -Parent $Path
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }

  if (Test-Path -LiteralPath $ExamplePath) {
    Copy-Item -LiteralPath $ExamplePath -Destination $Path -Force
    return
  }

  if ($AllowEmptyJson) {
    Set-Content -LiteralPath $Path -Value '{}' -Encoding ASCII
    return
  }

  throw "Missing template file: $ExamplePath"
}

function Get-MissingConfigEnvironmentVariables {
  param([Parameter(Mandatory = $true)][string]$ConfigPath)

  if (-not (Test-Path -LiteralPath $ConfigPath)) {
    return @()
  }

  $yamlContent = Get-Content -LiteralPath $ConfigPath -Raw
  $parsed = $null

  if (Get-Command ConvertFrom-Yaml -ErrorAction SilentlyContinue) {
    try {
      $parsed = ConvertFrom-Yaml -Yaml $yamlContent -ErrorAction Stop
    } catch {
      return @()
    }
  } elseif (Test-CommandExists 'python') {
    $tempPath = [System.IO.Path]::GetTempFileName()
    $tempScriptPath = [System.IO.Path]::ChangeExtension([System.IO.Path]::GetTempFileName(), '.py')
    try {
      Set-Content -LiteralPath $tempPath -Value $yamlContent -Encoding UTF8
      $pythonScript = @'
import json
import pathlib
import sys

import yaml

path = pathlib.Path(sys.argv[1])
with path.open(encoding="utf-8") as fh:
    data = yaml.safe_load(fh) or {}

print(json.dumps(data))
'@
      Set-Content -LiteralPath $tempScriptPath -Value $pythonScript -Encoding UTF8
      $json = & python $tempScriptPath $tempPath 2>$null
      if ($LASTEXITCODE -ne 0 -or -not $json) {
        return @()
      }
      $parsed = $json | ConvertFrom-Json
    } finally {
      Remove-Item -LiteralPath $tempPath -Force -ErrorAction SilentlyContinue
      Remove-Item -LiteralPath $tempScriptPath -Force -ErrorAction SilentlyContinue
    }
  } else {
    return @()
  }

  $names = [System.Collections.Generic.HashSet[string]]::new()

  function Add-EnvReferencesFromValue {
    param([object]$Value)

    if ($null -eq $Value) {
      return
    }

    if ($Value -is [string]) {
      $stringValue = [string]$Value
      if ($stringValue.StartsWith('$')) {
        $envName = $stringValue.Substring(1)
        if ($envName -match '^[A-Z_][A-Z0-9_]*$') {
          [void]$names.Add($envName)
        }
      }
      return
    }

    if ($Value -is [System.Collections.IDictionary]) {
      foreach ($dictionaryValue in $Value.Values) {
        Add-EnvReferencesFromValue -Value $dictionaryValue
      }
      return
    }

    if ($Value -is [psobject] -and $Value.PSObject.Properties.Count -gt 0) {
      foreach ($property in $Value.PSObject.Properties) {
        Add-EnvReferencesFromValue -Value $property.Value
      }
      return
    }

    if ($Value -is [System.Collections.IEnumerable] -and -not ($Value -is [string])) {
      foreach ($item in $Value) {
        Add-EnvReferencesFromValue -Value $item
      }
    }
  }

  Add-EnvReferencesFromValue -Value $parsed

  $missing = @()
  foreach ($name in @($names)) {
    if ([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) {
      $missing += $name
    }
  }

  return ,$missing
}

function Get-ConfigVersionInfo {
  param([Parameter(Mandatory = $true)][string]$RepoRoot)

  $configPath = Join-Path $RepoRoot 'config.yaml'
  $examplePath = Join-Path $RepoRoot 'config.example.yaml'

  if (-not (Test-Path -LiteralPath $configPath) -or -not (Test-Path -LiteralPath $examplePath)) {
    return $null
  }

  if (-not (Test-CommandExists 'python')) {
    return $null
  }

  $tempScriptPath = [System.IO.Path]::ChangeExtension([System.IO.Path]::GetTempFileName(), '.py')
  try {
    $pythonScript = @'
import json
import pathlib
import sys

import yaml

def load_version(path_str):
    path = pathlib.Path(path_str)
    if not path.exists():
        return 0
    with path.open(encoding="utf-8") as fh:
        data = yaml.safe_load(fh) or {}
    raw = data.get("config_version", 0)
    try:
        return int(raw)
    except (TypeError, ValueError):
        return 0

print(json.dumps({
    "user_version": load_version(sys.argv[1]),
    "example_version": load_version(sys.argv[2]),
}))
'@
    Set-Content -LiteralPath $tempScriptPath -Value $pythonScript -Encoding UTF8
    $json = & python $tempScriptPath $configPath $examplePath 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $json) {
      return $null
    }

    $parsed = $json | ConvertFrom-Json
    return [pscustomobject]@{
      UserVersion = [int]$parsed.user_version
      ExampleVersion = [int]$parsed.example_version
    }
  } finally {
    Remove-Item -LiteralPath $tempScriptPath -Force -ErrorAction SilentlyContinue
  }
}

function Invoke-ConfigUpgradeIfNeeded {
  param([Parameter(Mandatory = $true)][string]$RepoRoot)

  $versionInfo = Get-ConfigVersionInfo -RepoRoot $RepoRoot
  if ($null -eq $versionInfo) {
    return
  }

  if ($versionInfo.UserVersion -ge $versionInfo.ExampleVersion) {
    return
  }

  Write-Warn "config.yaml is outdated (version $($versionInfo.UserVersion), latest $($versionInfo.ExampleVersion))."
  Write-Info 'Upgrading config.yaml before startup...'

  $upgradeScript = Join-Path $RepoRoot 'scripts\config-upgrade.sh'
  if (-not (Test-Path -LiteralPath $upgradeScript)) {
    Write-Warn 'scripts/config-upgrade.sh was not found. Continuing startup with the current config.yaml.'
    return
  }

  if (-not (Test-CommandExists 'bash')) {
    Write-Warn 'bash is not available, so config.yaml was not auto-upgraded. Continuing startup.'
    Write-Host 'Later, run `make config-upgrade` manually after installing Git Bash or another Bash-compatible shell.'
    return
  }

  try {
    $upgradeProcess = Start-Process -FilePath 'bash' -ArgumentList @($upgradeScript) -WorkingDirectory $RepoRoot -Wait -NoNewWindow -PassThru
    if ($upgradeProcess.ExitCode -ne 0) {
      Write-Warn 'Failed to auto-upgrade config.yaml. Continuing startup with the current config.yaml.'
      Write-Host 'Later, run `make config-upgrade` manually to merge new config fields.'
    }
  } catch {
    Write-Warn ("Failed to auto-upgrade config.yaml: {0}. Continuing startup with the current config.yaml." -f $_.Exception.Message)
    Write-Host 'Later, run `make config-upgrade` manually to merge new config fields.'
  }
}

function Test-BackendDepsPresent {
  param([Parameter(Mandatory = $true)][string]$RepoRoot)
  return Test-Path -LiteralPath (Join-Path $RepoRoot 'backend\.venv')
}

function Test-FrontendDepsPresent {
  param([Parameter(Mandatory = $true)][string]$RepoRoot)
  return Test-Path -LiteralPath (Join-Path $RepoRoot 'frontend\node_modules')
}

function Write-MissingCommandGuidance {
  param([Parameter(Mandatory = $true)][string[]]$Missing)

  if ($Missing.Count -eq 0) {
    return
  }

  Write-Host 'Install the missing tools, then run this script again.'

  foreach ($cmd in $Missing) {
    switch ($cmd) {
      'node' {
        Write-Host 'Install Node.js 22+ from https://nodejs.org/'
      }
      'pnpm' {
        Write-Host 'npm install -g pnpm'
      }
      'uv' {
        Write-Host 'Install uv from https://docs.astral.sh/uv/getting-started/installation/'
      }
    }
  }
}

function New-StartupAbortException {
  param([Parameter(Mandatory = $true)][string]$Message)

  $exception = New-Object System.Exception($Message)
  $exception.Data['DeerFlowAlreadyReported'] = $true
  return $exception
}

function Restore-AutoUpdateStashOrThrow {
  param(
    [Parameter(Mandatory = $true)][string]$FailureMessage,
    [Parameter(Mandatory = $true)][string[]]$PrimaryGuidance
  )

  Write-Info 'Attempting to restore stashed local changes before aborting...'
  & git stash pop | Out-Null
  if ($LASTEXITCODE -eq 0) {
    Write-Warn 'Local changes were restored from the auto-update stash.'
    Write-Host ''
    Write-Host 'Next steps:'
    foreach ($line in $PrimaryGuidance) {
      Write-Host $line
    }
    throw (New-StartupAbortException $FailureMessage)
  }

  Write-Err 'git stash pop failed while recovering local changes. Stopping startup to avoid data loss.'
  Write-Host ''
  Write-Host 'Recover your changes manually:'
  Write-Host '  1) cd to repo root'
  Write-Host '  2) git status'
  Write-Host '  3) git stash list'
  Write-Host '  4) The stash may already be partially applied'
  Write-Host '  5) Resolve conflicts and inspect the stash carefully before any manual re-apply'
  throw (New-StartupAbortException $FailureMessage)
}

function Invoke-ConservativeAutoUpdate {
  param([Parameter(Mandatory = $true)][string]$RepoRoot)

  $gitDir = Join-Path $RepoRoot '.git'
  if (-not (Test-Path -LiteralPath $gitDir)) {
    Write-Warn "No .git found (file or directory); skipping auto-update."
    return
  }

  if (-not (Test-GitAvailable)) {
    Write-Warn "git is not available; skipping auto-update."
    return
  }

  Push-Location -LiteralPath $RepoRoot
  try {
    $origin = Get-RemoteOriginUrl
    if (-not (Is-OfficialOriginUrl $origin)) {
      Write-Warn "Repo origin is not an official DeerFlow URL; skipping auto-update. (origin: $origin)"
      return
    }

    $branch = Get-CurrentBranch
    $upstream = Get-UpstreamRef
    if ($branch -ne 'main' -or $upstream -ne 'origin/main') {
      Write-Warn "Not on official main tracking origin/main; skipping auto-update. (branch: $branch, upstream: $upstream)"
      return
    }

    Write-Info 'Checking for upstream updates (origin/main)...'
    & git fetch origin main | Out-Null
    if ($LASTEXITCODE -ne 0) {
      Write-Err 'git fetch failed. Stopping startup to avoid running stale code.'
      Write-Host ''
      Write-Host 'Next steps:'
      Write-Host '  1) cd to repo root'
      Write-Host '  2) git fetch origin main'
      Write-Host '  3) If that fails, verify network access and your "origin" remote'
      throw (New-StartupAbortException 'Auto-update aborted due to git fetch failure.')
    }

    $counts = (& git rev-list --left-right --count HEAD...origin/main 2>$null)
    if (-not $counts) {
      Write-Warn 'Unable to determine ahead/behind; skipping auto-update.'
      return
    }

    $parts = ($counts | Select-Object -First 1).Trim().Split(@(' ', "`t"), [System.StringSplitOptions]::RemoveEmptyEntries)
    if ($parts.Count -lt 2) {
      Write-Warn 'Unexpected ahead/behind output; skipping auto-update.'
      return
    }

    $ahead = [int]$parts[0]
    $behind = [int]$parts[1]

    if ($ahead -gt 0) {
      Write-Warn "Local branch is ahead/diverged from origin/main (ahead: $ahead, behind: $behind); skipping auto-update."
      return
    }

    if ($behind -le 0) {
      Write-Info 'Already up to date.'
      return
    }

    $status = (& git status --porcelain 2>$null)
    $hasChanges = $false
    if ($status) {
      $lines = @($status)
      if ($lines.Count -gt 0) { $hasChanges = $true }
    }

    $stashed = $false
    if ($hasChanges) {
      Write-Warn 'Working tree has changes; stashing before auto-update.'
      & git stash push --include-untracked -m 'deer-flow auto-update (windows start)' | Out-Null
      if ($LASTEXITCODE -ne 0) {
        Write-Err 'git stash push failed. Stopping startup to avoid data loss.'
        Write-Host ''
        Write-Host 'Next steps (do NOT discard anything):'
        Write-Host '  1) cd to repo root'
        Write-Host '  2) git status'
        Write-Host '  3) Try stashing manually: git stash push --include-untracked -m "manual stash"'
        throw (New-StartupAbortException 'Auto-update aborted due to git stash push failure.')
      }
      $stashed = $true
    }

    Write-Info "Pulling latest main (fast-forward only). (behind: $behind)"
    & git pull --ff-only origin main | Out-Null
    if ($LASTEXITCODE -ne 0) {
      Write-Err 'git pull --ff-only failed. Stopping startup so you can resolve safely.'
      Write-Host ''
      Write-Host 'Next steps (do NOT discard anything):'
      Write-Host '  1) cd to repo root'
      Write-Host '  2) git status'
      Write-Host '  3) git pull --ff-only origin main'
      Write-Host '  4) If it says fast-forward is not possible, you likely have local commits; auto-update will not proceed'
      if ($stashed) {
        Restore-AutoUpdateStashOrThrow -FailureMessage 'Auto-update aborted due to git pull failure.' -PrimaryGuidance @(
          '  1) cd to repo root',
          '  2) git status',
          '  3) git pull --ff-only origin main',
          '  4) If it says fast-forward is not possible, you likely have local commits; auto-update will not proceed'
        )
      }
      throw (New-StartupAbortException 'Auto-update aborted due to git pull failure.')
    }

    if ($stashed) {
      Write-Info 'Re-applying stashed changes...'
      & git stash pop | Out-Null
      if ($LASTEXITCODE -ne 0) {
        Write-Err 'git stash pop failed (possible conflicts). Stopping startup to avoid data loss.'
        Write-Host ''
        Write-Host 'Next steps (do NOT discard anything):'
        Write-Host '  1) cd to repo root'
        Write-Host '  2) git status'
        Write-Host '  3) git stash list'
        Write-Host '  4) The stash may already be partially applied'
        Write-Host '  5) Resolve conflicts and inspect the stash carefully before any manual re-apply'
        throw (New-StartupAbortException 'Auto-update aborted due to git stash pop failure.')
      }
    }

    Write-Info 'Auto-update completed.'
  } finally {
    Pop-Location
  }
}

function Start-ServiceWindow {
  param(
    [Parameter(Mandatory = $true)][string]$Title,
    [Parameter(Mandatory = $true)][string]$WorkingDir,
    [Parameter(Mandatory = $true)][string]$Command
  )

  $escapedTitle = $Title.Replace("'", "''")
  $escapedDir = $WorkingDir.Replace("'", "''")

  $inner = @(
    "`$ErrorActionPreference = 'Stop'",
    "`$host.UI.RawUI.WindowTitle = '$escapedTitle'",
    "Set-Location -LiteralPath '$escapedDir'",
    'try {',
    $Command,
    "if (`$LASTEXITCODE -ne 0) { Write-Host ''; Write-Host '[ERR ] Process exited with a non-zero code.' -ForegroundColor Red; try { Read-Host 'Press Enter to close this window' | Out-Null } catch { } }",
    '} catch {',
    "Write-Host ''; Write-Host ('[ERR ] ' + `$_.Exception.Message) -ForegroundColor Red; try { Read-Host 'Press Enter to close this window' | Out-Null } catch { }",
    '}'
  ) -join '; '

  $args = @(
    '-NoProfile',
    '-ExecutionPolicy',
    'Bypass',
    '-NoExit',
    '-Command',
    "& { $inner }"
  )
  Start-Process -FilePath 'powershell' -ArgumentList $args | Out-Null
}

function Invoke-DeerFlowWindowsStart {
  $repoRoot = Resolve-RepoRoot
  Push-Location -LiteralPath $repoRoot
  try {
    Write-Info "Repo root: $repoRoot"

    Invoke-ConservativeAutoUpdate -RepoRoot $repoRoot

    Write-Info 'Bootstrapping config files (copy examples if missing)...'
    Ensure-FileFromExample -Path (Join-Path $repoRoot 'config.yaml') -ExamplePath (Join-Path $repoRoot 'config.example.yaml')
    Ensure-FileFromExample -Path (Join-Path $repoRoot '.env') -ExamplePath (Join-Path $repoRoot '.env.example')
    Ensure-FileFromExample -Path (Join-Path $repoRoot 'frontend\.env') -ExamplePath (Join-Path $repoRoot 'frontend\.env.example')
    Ensure-FileFromExample -Path (Join-Path $repoRoot 'extensions_config.json') -ExamplePath (Join-Path $repoRoot 'extensions_config.example.json') -AllowEmptyJson
    Invoke-ConfigUpgradeIfNeeded -RepoRoot $repoRoot

    $missingConfigEnv = Get-MissingConfigEnvironmentVariables -ConfigPath (Join-Path $repoRoot 'config.yaml')
    if ($missingConfigEnv.Count -gt 0) {
      Write-Err "Missing environment variables referenced by config.yaml: $($missingConfigEnv -join ', ')"
      Write-Err 'Set the missing environment variables and run start-windows.bat again.'
      throw (New-StartupAbortException 'Startup aborted because config.yaml references missing environment variables.')
    }

    Write-Info 'Checking required commands...'
    $missing = @()
    foreach ($cmd in @('node', 'pnpm', 'uv')) {
      if (-not (Test-CommandExists $cmd)) {
        $missing += $cmd
      }
    }
    if ($missing.Count -gt 0) {
      Write-Err "Missing required commands: $($missing -join ', ')"
      Write-MissingCommandGuidance -Missing $missing
      throw (New-StartupAbortException 'Startup aborted because required commands are missing.')
    }

    if (-not (Test-BackendDepsPresent -RepoRoot $repoRoot)) {
      Write-Err 'Backend dependencies not found: backend/.venv is missing.'
      Write-Host 'cd backend'
      Write-Host 'uv sync'
      throw (New-StartupAbortException 'Startup aborted because backend dependencies are missing.')
    }

    if (-not (Test-FrontendDepsPresent -RepoRoot $repoRoot)) {
      Write-Err 'Frontend dependencies not found: frontend/node_modules is missing.'
      Write-Host 'cd frontend'
      Write-Host 'pnpm install'
      throw (New-StartupAbortException 'Startup aborted because frontend dependencies are missing.')
    }

    Write-Info 'Checking ports are free (no auto-kill)...'
    $ports = @(2024, 8001, 2026)
    $busy = @()
    foreach ($p in $ports) {
      if (-not (Test-PortFree -Port $p)) {
        $busy += $p
      }
    }
    if ($busy.Count -gt 0) {
      Write-Err "Port(s) already in use: $($busy -join ', ')"
      foreach ($busyPort in $busy) {
        $occupant = Get-PortOccupantInfo -Port $busyPort
        if ($occupant) {
          Write-Err "Port $($occupant.Port) is owned by PID $($occupant.ProcessId) ($($occupant.ProcessName))"
        }
      }
      Write-Err 'Stop the conflicting service(s) and try again.'
      throw (New-StartupAbortException 'Startup aborted because required ports are busy.')
    }

    Write-Info 'Starting services in separate PowerShell windows...'
    $backendDir = Join-Path $repoRoot 'backend'
    $frontendDir = Join-Path $repoRoot 'frontend'

    Start-ServiceWindow -Title 'DeerFlow LangGraph' -WorkingDir $backendDir -Command 'uv run langgraph dev --no-browser --allow-blocking --host 0.0.0.0 --port 2024'
    Start-ServiceWindow -Title 'DeerFlow Gateway' -WorkingDir $backendDir -Command '$env:PYTHONPATH=''.''; uv run uvicorn app.gateway.app:app --host 0.0.0.0 --port 8001 --reload'
    Start-ServiceWindow -Title 'DeerFlow Frontend' -WorkingDir $frontendDir -Command 'pnpm run dev -- --port 2026'

    Write-Info 'Waiting for readiness...'
    if (-not (Wait-PortTcp -Port 2024 -TimeoutSec 180)) {
      Write-Err 'LangGraph port 2024 did not become ready in time.'
      throw (New-StartupAbortException 'Startup aborted because LangGraph did not become ready in time.')
    }
    if (-not (Wait-HttpOk -Url 'http://localhost:8001/health' -TimeoutSec 180)) {
      Write-Err 'Gateway health check did not return 200 in time: http://localhost:8001/health'
      throw (New-StartupAbortException 'Startup aborted because the Gateway health check did not become ready in time.')
    }
    if (-not (Wait-PortTcp -Port 2026 -TimeoutSec 300)) {
      Write-Err 'Frontend port 2026 did not become ready in time.'
      throw (New-StartupAbortException 'Startup aborted because the Frontend did not become ready in time.')
    }

    Write-Info 'Opening browser: http://localhost:2026'
    Start-Process 'http://localhost:2026' | Out-Null
    Write-Info 'Done.'
  } finally {
    Pop-Location
  }
}

function Invoke-StartupScriptEntry {
  try {
    Invoke-DeerFlowWindowsStart
    return 0
  } catch {
    if (-not $_.Exception.Data['DeerFlowAlreadyReported']) {
      Write-Err $_.Exception.Message
    }
    return 1
  }
}

if ($MyInvocation.InvocationName -ne '.') {
  exit (Invoke-StartupScriptEntry)
}
