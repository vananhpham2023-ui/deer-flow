# Windows config-upgrade Git Bash compatibility Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make Windows startup auto-upgrade outdated `config.yaml` reliably by converting the upgrade script path into Git Bash/MSYS form before invoking `bash`, while preserving the existing warn-and-continue fallback behavior.

**Architecture:** Keep `scripts/config-upgrade.sh` as the single source of truth. Update `scripts/start-windows.ps1` to add a small path-conversion helper, a Bash probe that only accepts `MINGW*` or `MSYS*`, and a safer `bash -lc` invocation path. Cover the behavior with Pester tests first, then implement the minimal PowerShell changes to satisfy them.

**Tech Stack:** PowerShell, Pester, Git Bash/MSYS path semantics, existing Windows startup script.

---

## File Map (What Changes Where)

Modify:

- `scripts/start-windows.ps1` — add Git-Bash path conversion, shell escaping, Git Bash/MSYS probe, and updated config-upgrade invocation
- `scripts/start-windows.Tests.ps1` — add failing tests for path conversion, apostrophe escaping, unsupported path rejection, shell probe handling, and upgraded Bash invocation contract

Notes:

- Do not reimplement config upgrade logic in PowerShell.
- Do not change port conflict behavior in this plan.
- Keep `bash -lc` and its command payload as distinct PowerShell arguments.

---

### Task 1: Lock in path conversion behavior with tests

**Files:**
- Modify: `scripts/start-windows.Tests.ps1`
- Modify: `scripts/start-windows.ps1`

- [ ] **Step 1: Write the failing test for drive-letter path conversion**

Add a Pester example that calls a new helper such as `Convert-WindowsPathToGitBashPath` and asserts:

```powershell
$actual = Convert-WindowsPathToGitBashPath -Path 'E:\Work Dir\文档\script.sh'
$actual | Should Be '/e/Work Dir/文档/script.sh'
```

- [ ] **Step 2: Run the targeted test to verify it fails**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: FAIL because the helper does not exist yet.

- [ ] **Step 3: Write the failing test for apostrophe-safe Bash escaping**

Add a Pester example for a new helper such as `Convert-ToBashSingleQuotedString`:

```powershell
$actual = Convert-ToBashSingleQuotedString -Value "/e/O'Brien/script.sh"
$actual | Should Be "'/e/O'\"'\"'Brien/script.sh'"
```

- [ ] **Step 4: Run the targeted test to verify it fails**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: FAIL because the escaping helper does not exist yet.

- [ ] **Step 5: Write the failing test for unsupported path rejection**

Add a Pester example asserting UNC or relative paths are rejected:

```powershell
{ Convert-WindowsPathToGitBashPath -Path '\\server\share\script.sh' } | Should Throw
{ Convert-WindowsPathToGitBashPath -Path '.\scripts\config-upgrade.sh' } | Should Throw
```

- [ ] **Step 6: Run the targeted test to verify it fails**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: FAIL because the helper does not exist yet.

- [ ] **Step 7: Implement the minimal helper functions in `scripts/start-windows.ps1`**

Add focused helpers near the existing config-upgrade helpers:

```powershell
function Convert-WindowsPathToGitBashPath {
  param([Parameter(Mandatory = $true)][string]$Path)

  if ($Path -match '^[A-Za-z]:\\') {
    $drive = $Path.Substring(0, 1).ToLowerInvariant()
    $rest = $Path.Substring(2) -replace '\\', '/'
    return "/$drive$rest"
  }

  throw "Unsupported Windows path for Git Bash conversion: $Path"
}

function Convert-ToBashSingleQuotedString {
  param([Parameter(Mandatory = $true)][string]$Value)

  return "'" + ($Value -replace "'", "'\"'\"'") + "'"
}
```

Keep the implementation minimal and exact to the tests.

- [ ] **Step 8: Run the full script test file to verify the new tests pass**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: PASS for the new helper tests and no regressions in existing tests.

- [ ] **Step 9: Commit**

```bash
git add scripts/start-windows.ps1 scripts/start-windows.Tests.ps1
git commit -m "test: cover Git Bash path conversion helpers"
```

---

### Task 2: Lock in Bash probe and invocation contract with tests

**Files:**
- Modify: `scripts/start-windows.Tests.ps1`
- Modify: `scripts/start-windows.ps1`

- [ ] **Step 1: Write the failing test for Git Bash/MSYS probe success**

Add a Pester example that mocks `Start-Process` for the probe path and asserts the probe uses distinct arguments:

```powershell
$captured.ArgumentList[0] | Should Be '-lc'
$captured.ArgumentList[1] | Should Be 'uname -s'
```

Then assert the helper returns success when the probed output is `MINGW64_NT-10.0-22631` or `MSYS_NT-10.0`.

- [ ] **Step 2: Run the targeted test to verify it fails**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: FAIL because the probe helper does not exist yet.

- [ ] **Step 3: Write the failing test for non-Git-Bash probe fallback**

Add a Pester example where the probe returns `Linux` or exits non-zero, then verify `Invoke-ConfigUpgradeIfNeeded`:

- does not attempt to run the upgrade script
- prints the warning about Git Bash/MSYS compatibility
- prints the existing manual `make config-upgrade` guidance

- [ ] **Step 4: Run the targeted test to verify it fails**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: FAIL because the fallback branch does not exist yet.

- [ ] **Step 5: Write the failing test for the final `bash -lc` upgrade invocation**

Add a Pester example for `Invoke-ConfigUpgradeIfNeeded` that captures the `Start-Process` call and asserts:

```powershell
$call.FilePath | Should Be 'bash'
$call.ArgumentList[0] | Should Be '-lc'
$call.ArgumentList[1] | Should Match "^'/[a-z]/"
$call.ArgumentList[1] | Should Match 'config-upgrade\.sh'
$call.ArgumentList[1] | Should Not Match '^[A-Za-z]:'
```

Also keep the existing warning-and-continue assertion for non-zero exit.

- [ ] **Step 6: Run the targeted test to verify it fails**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: FAIL because `Invoke-ConfigUpgradeIfNeeded` still launches `bash` with the raw Windows path.

- [ ] **Step 7: Write the failing test for path-conversion failure fallback**

Add a caller-level Pester example that forces `Convert-WindowsPathToGitBashPath` to throw, then verifies `Invoke-ConfigUpgradeIfNeeded`:

- does not rethrow the conversion failure
- prints a warning
- prints the existing `make config-upgrade` manual guidance

- [ ] **Step 8: Run the targeted test to verify it fails**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: FAIL because the caller does not yet catch conversion errors.

- [ ] **Step 9: Implement the minimal probe helper and update `Invoke-ConfigUpgradeIfNeeded`**

Add a helper such as `Test-GitBashShell` that:

- launches `bash` with `-lc` and `uname -s` as separate arguments
- captures exit code and output
- returns true only for outputs beginning with `MINGW` or `MSYS`

Then update `Invoke-ConfigUpgradeIfNeeded` to:

- call the probe first
- warn and continue if the probe fails or reports a non-MSYS shell
- convert the upgrade script path with `Convert-WindowsPathToGitBashPath`
- shell-escape it with `Convert-ToBashSingleQuotedString`
- launch `bash` with `-lc` and the escaped path as distinct arguments
- catch path-conversion failures and route them through the same warn-and-continue fallback
- update existing invocation assertions so tests account for both the probe `Start-Process` call and the actual upgrade `Start-Process` call

- [ ] **Step 10: Run the full script test file to verify it passes**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: PASS, including the new invocation and fallback tests.

- [ ] **Step 11: Commit**

```bash
git add scripts/start-windows.ps1 scripts/start-windows.Tests.ps1
git commit -m "fix: make Windows config upgrade Git Bash aware"
```

---

### Task 3: Verify the fix in the real repository

**Files:**
- Modify: none

- [ ] **Step 1: Run the PowerShell test file as the final automated check**

Run: `pwsh -NoProfile -File scripts/start-windows.Tests.ps1`

Expected: PASS

- [ ] **Step 2: Run a focused manual smoke check for config upgrade invocation**

Run the Windows startup entrypoint in an environment where:

- `config.yaml` is behind `config.example.yaml`
- `bash -lc 'uname -s'` resolves to `MINGW*` or `MSYS*`

Expected behavior:

- startup reports the outdated config
- auto-upgrade runs without passing a raw `E:\...` path to Bash
- no `/bin/bash: ... No such file or directory` error appears

- [ ] **Step 3: Run a fallback manual smoke check for unsupported Bash provider**

In an environment where `bash` is not Git Bash/MSYS-compatible, run startup again.

Expected behavior:

- startup warns that auto-upgrade only supports Git Bash/MSYS path semantics on Windows
- startup tells the user to run `make config-upgrade` manually later
- startup continues instead of crashing in the upgrade step

- [ ] **Step 4: Record verification notes in the final handoff message**

Include:

- automated test command run
- whether manual Git Bash validation was executed successfully
- whether fallback validation was executed or remains for the user to verify locally
