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

function Get-DeerFlowStopTargets {
  return @(
    [pscustomobject]@{
      Name = 'LangGraph'
      MatchPattern = 'langgraph.exe'
      Port = 2024
    },
    [pscustomobject]@{
      Name = 'Gateway'
      MatchPattern = 'uvicorn app.gateway.app:app'
      Port = 8001
    }
  )
}

function Test-PortListening {
  param([Parameter(Mandatory = $true)][int]$Port)

  try {
    $connection = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction Stop | Select-Object -First 1
    return $null -ne $connection
  } catch {
    return $false
  }
}

function Get-MatchingProcesses {
  param([Parameter(Mandatory = $true)][pscustomobject]$Target)

  $all = @(Get-CimInstance Win32_Process)
  return @($all | Where-Object {
    $cmd = [string]($_.CommandLine)
    $cmd -and $cmd.IndexOf($Target.MatchPattern, [System.StringComparison]::OrdinalIgnoreCase) -ge 0
  } | Sort-Object ProcessId -Unique)
}

function Stop-DeerFlowProcessTree {
  param([Parameter(Mandatory = $true)][pscustomobject]$Target)

  $matches = @(Get-MatchingProcesses -Target $Target)
  if ($matches.Count -eq 0) {
    return [pscustomobject]@{
      Name = $Target.Name
      Killed = 0
      Failed = 0
      ProcessIds = @()
    }
  }

  $rootIds = @()
  $matchIds = @($matches | ForEach-Object { [int]$_.ProcessId })
  foreach ($process in $matches) {
    if ($matchIds -notcontains [int]$process.ParentProcessId) {
      $rootIds += [int]$process.ProcessId
    }
  }

  if ($rootIds.Count -eq 0) {
    $rootIds = @([int]$matches[0].ProcessId)
  }

  $killed = 0
  $failed = 0
  foreach ($rootId in ($rootIds | Sort-Object -Unique)) {
    & taskkill /PID $rootId /T /F | Out-Null
    if ($LASTEXITCODE -eq 0) {
      $killed += 1
    } else {
      $failed += 1
    }
  }

  return [pscustomobject]@{
    Name = $Target.Name
    Killed = $killed
    Failed = $failed
    ProcessIds = @($rootIds | Sort-Object -Unique)
  }
}

function Invoke-DeerFlowWindowsStop {
  $repoRoot = Resolve-RepoRoot
  Write-Info "Repo root: $repoRoot"
  Write-Info 'Looking for DeerFlow Windows service processes...'

  foreach ($target in Get-DeerFlowStopTargets) {
    $result = Stop-DeerFlowProcessTree -Target $target

    if ($result.Killed -gt 0) {
      Write-Info "Stopped $($result.Killed) $($target.Name) process tree(s): $($result.ProcessIds -join ', ')"
    } elseif ($result.Failed -gt 0) {
      Write-Err "Failed to stop $($target.Name) process tree(s): $($result.ProcessIds -join ', ')"
    } else {
      Write-Info "No running $($target.Name) processes found."
    }

    if (Test-PortListening -Port $target.Port) {
      Write-Warn "Port $($target.Port) is still in use."
    } else {
      Write-Info "Port $($target.Port) is now free."
    }
  }
}

if ($MyInvocation.InvocationName -ne '.') {
  Invoke-DeerFlowWindowsStop
}
