$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$startBat = Join-Path $repoRoot 'start-windows.bat'
$stopBat = Join-Path $repoRoot 'stop-windows.bat'

Describe 'Windows WSL launcher shims' {
  It 'start-windows.bat targets a Linux-side launcher path directly' {
    $content = Get-Content -LiteralPath $startBat -Raw

    $content | Should Match 'deer-flow-launcher'
    $content | Should Match 'start-wsl-launcher\.sh'
    $content | Should Match 'bash -ic'
    $content | Should Not Match 'wslpath -a "%REPO_ROOT%'
    $content | Should Not Match 'bootstrap-wsl-runtime\.sh'
  }

  It 'stop-windows.bat targets a Linux-side launcher path directly' {
    $content = Get-Content -LiteralPath $stopBat -Raw

    $content | Should Match 'deer-flow-launcher'
    $content | Should Match 'stop-wsl-launcher\.sh'
    $content | Should Not Match 'wslpath -a "%REPO_ROOT%'
    $content | Should Not Match 'stop-wsl\.sh'
  }

  It 'start-windows.bat uses the WSL default distro unless DEER_FLOW_WSL_DISTRO is set' {
    $content = Get-Content -LiteralPath $startBat -Raw

    $content | Should Match 'if defined DEER_FLOW_WSL_DISTRO'
    $content | Should Match 'wsl -d "%DEER_FLOW_WSL_DISTRO%"'
    $content | Should Match 'wsl bash '
  }

  It 'start-windows.bat fails clearly when the launcher path is missing' {
    $content = Get-Content -LiteralPath $startBat -Raw

    $content | Should Match 'launcher'
    $content | Should Match 'install'
  }

  It 'start-windows.bat waits for localhost:2026 and opens the browser' {
    $content = Get-Content -LiteralPath $startBat -Raw

    $content | Should Match 'localhost:2026'
    $content | Should Match 'start "" "%APP_URL%"'
  }
}
