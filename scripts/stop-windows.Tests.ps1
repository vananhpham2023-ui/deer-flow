$ErrorActionPreference = 'Stop'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$scriptPath = Join-Path $here 'stop-windows.ps1'

function Set-HostCapture {
  $script:HostMessages = @()
  function global:Write-Host {
    [CmdletBinding()]
    param(
      [Parameter(Position = 0, ValueFromRemainingArguments = $true)][object[]]$Object,
      [object]$ForegroundColor,
      [object]$BackgroundColor,
      [object]$Separator,
      [switch]$NoNewline
    )

    if ($null -eq $Separator) {
      $Separator = ' '
    }

    $script:HostMessages += (($Object | ForEach-Object { [string]$_ }) -join ([string]$Separator))
  }
}

function Remove-TestOverrides {
  foreach ($name in @(
    'Write-Host',
    'Resolve-RepoRoot',
    'Get-CimInstance',
    'taskkill',
    'Get-NetTCPConnection'
  )) {
    if (Test-Path -LiteralPath ("function:" + $name)) {
      Remove-Item -LiteralPath ("function:" + $name) -Force
    }
  }

  $script:HostMessages = @()
  $script:TaskkillCalls = @()
}

Describe 'scripts/stop-windows.ps1' {
  It 'exists' {
    (Test-Path -LiteralPath $scriptPath) | Should Be $true
  }

  if (Test-Path -LiteralPath $scriptPath) {
    . $scriptPath

    BeforeEach {
      Remove-TestOverrides
      . $scriptPath
    }

    AfterEach {
      Remove-TestOverrides
    }

    It 'Stop-DeerFlowProcessTree kills the matched process tree once' {
      function Get-CimInstance {
        param([string]$ClassName)
        @(
          [pscustomobject]@{
            ProcessId = 24344
            ParentProcessId = 23588
            Name = 'langgraph.exe'
            CommandLine = '"E:\repo\backend\.venv\Scripts\langgraph.exe" dev --port 2024'
          },
          [pscustomobject]@{
            ProcessId = 3696
            ParentProcessId = 24344
            Name = 'python.exe'
            CommandLine = '"E:\repo\backend\.venv\Scripts\python.exe" "E:\repo\backend\.venv\Scripts\langgraph.exe" dev --port 2024'
          },
          [pscustomobject]@{
            ProcessId = 20092
            ParentProcessId = 3696
            Name = 'python.exe'
            CommandLine = '"C:\Users\u\AppData\Roaming\uv\python\cpython-3.12-windows-x86_64-none\python.exe" "E:\repo\backend\.venv\Scripts\langgraph.exe" dev --port 2024'
          }
        )
      }

      function global:taskkill {
        param([Parameter(ValueFromRemainingArguments = $true)][object[]]$Args)
        $script:TaskkillCalls += (($Args | ForEach-Object { [string]$_ }) -join ' ')
        $global:LASTEXITCODE = 0
      }

      $target = [pscustomobject]@{
        Name = 'LangGraph'
        MatchPattern = 'langgraph.exe'
      }

      $result = Stop-DeerFlowProcessTree -Target $target

      $result.Killed | Should Be 1
      $result.Failed | Should Be 0
      $script:TaskkillCalls.Count | Should Be 1
      $script:TaskkillCalls[0] | Should Match '/PID 24344 /T /F'
    }

    It 'Invoke-DeerFlowWindowsStop reports killed targets and freed ports' {
      Set-HostCapture

      function Resolve-RepoRoot { 'E:\repo' }

      function Get-CimInstance {
        param([string]$ClassName)
        @(
          [pscustomobject]@{
            ProcessId = 24344
            ParentProcessId = 23588
            Name = 'langgraph.exe'
            CommandLine = '"E:\repo\backend\.venv\Scripts\langgraph.exe" dev --port 2024'
          },
          [pscustomobject]@{
            ProcessId = 20176
            ParentProcessId = 1000
            Name = 'python.exe'
            CommandLine = '"C:\Users\u\AppData\Roaming\uv\python\cpython-3.12-windows-x86_64-none\python.exe" -m uvicorn app.gateway.app:app --port 8001'
          }
        )
      }

      function global:taskkill {
        param([Parameter(ValueFromRemainingArguments = $true)][object[]]$Args)
        $script:TaskkillCalls += (($Args | ForEach-Object { [string]$_ }) -join ' ')
        $global:LASTEXITCODE = 0
      }

      function Get-NetTCPConnection {
        param([int]$LocalPort, [string]$State, [string]$ErrorAction)
        @()
      }

      { Invoke-DeerFlowWindowsStop } | Should Not Throw

      $script:TaskkillCalls.Count | Should Be 2
      ($script:HostMessages -join "`n") | Should Match 'Repo root: E:\\repo'
      ($script:HostMessages -join "`n") | Should Match 'Stopped 1 LangGraph process tree\(s\)'
      ($script:HostMessages -join "`n") | Should Match 'Stopped 1 Gateway process tree\(s\)'
      ($script:HostMessages -join "`n") | Should Match 'Port 2024 is now free'
      ($script:HostMessages -join "`n") | Should Match 'Port 8001 is now free'
    }
  }
}
