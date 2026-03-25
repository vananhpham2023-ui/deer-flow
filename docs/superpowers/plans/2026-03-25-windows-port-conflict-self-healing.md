# Windows port-conflict self-healing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make Windows local startup self-heal stale DeerFlow-owned port conflicts on `2024`, `8001`, and `2026` while refusing to kill unrelated services or healthy active DeerFlow sessions.

**Architecture:** Keep the existing Windows start/stop entrypoints, but add explicit session metadata and repo-aware process identification so the scripts can distinguish healthy sessions from stale leftovers. Reuse one authoritative stop path, extend it to cover the frontend on `2026`, and only auto-clean process trees rooted in recorded session metadata after staleness is proven.

**Tech Stack:** PowerShell, batch entrypoints, Pester, Windows process inspection (`Win32_Process`, `Get-NetTCPConnection`), `taskkill`.

---

## File Map (What Changes Where)

Modify:

- `scripts/start-windows.ps1` — add fixed-port constants, session metadata helpers, healthy-vs-stale session checks, startup-time self-healing, and coordinated session ownership behavior
- `scripts/start-windows.Tests.ps1` — add failing tests for session metadata, healthy-session refusal, stale-session cleanup, frontend `2026` handling, mixed-ownership safety, and cleanup failure behavior
- `scripts/stop-windows.ps1` — add shared repo-aware identification, extend authoritative stop logic to the frontend on `2026`, and integrate optional session metadata rooted-PID targeting
- `scripts/stop-windows.Tests.ps1` — add tests for frontend detection, rooted-PID targeting, and refusal to kill unmatched processes
- `start-windows.bat` — adjust control flow to launch the coordinated owner path rather than pure fire-and-forget startup
- `stop-windows.bat` — keep entrypoint stable while ensuring it routes through the authoritative stop path used by self-healing
- `README.md` — document Windows self-healing and healthy-session refusal behavior
- `README_zh.md` — document Windows self-healing and healthy-session refusal behavior in Chinese
- `backend/CLAUDE.md` — record the Windows local-session ownership and fixed-port self-healing rules for future contributors

Notes:

- Do not broaden port scope beyond `2024`, `8001`, and `2026`.
- Do not auto-kill processes without repo-specific session evidence.
- Do not create a separate generalized kill implementation outside the authoritative stop path.

---

### Task 1: Lock in session metadata behavior with tests

**Files:**
- Modify: `scripts/start-windows.Tests.ps1`
- Modify: `scripts/start-windows.ps1`

- [ ] **Step 1: Write the failing test for fixed-port session metadata creation**

Add a Pester example that calls a new helper such as `Save-WindowsLocalSessionState` and asserts the written session data contains:

```powershell
$state.FixedPorts | Should Be @(2024, 8001, 2026)
$state.RepoRoot | Should Be 'E:\repo'
$state.Status | Should Be 'starting'
```

- [ ] **Step 2: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: FAIL because the session-state helper does not exist yet.

- [ ] **Step 3: Write the failing test for per-role launcher/root PID recording**

Add a Pester example asserting session metadata stores role entries for LangGraph, Gateway, and Frontend with role name, fixed port, root PID, and launch command.

- [ ] **Step 4: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: FAIL because per-role metadata storage does not exist yet.

- [ ] **Step 5: Implement the minimal session metadata helpers in `scripts/start-windows.ps1`**

Add focused helpers such as:

```powershell
function Get-WindowsLocalFixedPorts { return @(2024, 8001, 2026) }
function Get-WindowsLocalSessionPath { ... }
function Save-WindowsLocalSessionState { ... }
function Get-WindowsLocalSessionState { ... }
function Remove-WindowsLocalSessionState { ... }
```

Keep the implementation minimal and sufficient for the tests.

- [ ] **Step 6: Run the full startup test file to verify the new tests pass**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: PASS for the new metadata tests and no regressions in existing startup tests.

- [ ] **Step 7: Commit**

```bash
git add scripts/start-windows.ps1 scripts/start-windows.Tests.ps1
git commit -m "test: cover Windows local session metadata"
```

---

### Task 2: Make stop logic repo-aware and extend it to frontend `2026`

**Files:**
- Modify: `scripts/stop-windows.Tests.ps1`
- Modify: `scripts/stop-windows.ps1`

- [ ] **Step 1: Write the failing test for frontend target coverage**

Add a Pester example asserting the authoritative stop target list now includes a Frontend role on port `2026` with a repo-aware match pattern.

- [ ] **Step 2: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/stop-windows.Tests.ps1"`

Expected: FAIL because the stop script only knows LangGraph and Gateway today.

- [ ] **Step 3: Write the failing test for rooted-PID targeting from session metadata**

Add a Pester example asserting that when session metadata provides a role root PID, the stop path kills exactly that root process tree via `taskkill /PID <root> /T /F` instead of relying only on broad command-line matching.

- [ ] **Step 4: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/stop-windows.Tests.ps1"`

Expected: FAIL because rooted-PID targeting does not exist yet.

- [ ] **Step 5: Write the failing test for refusal to kill unmatched/non-repo processes**

Add a Pester example where a process occupies `2026` but its command line or metadata does not match the current repo. Assert the stop logic refuses to treat it as DeerFlow-owned.

- [ ] **Step 6: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/stop-windows.Tests.ps1"`

Expected: FAIL because repo-aware safety checks do not exist yet.

- [ ] **Step 7: Implement the minimal repo-aware identification helpers in `scripts/stop-windows.ps1`**

Add shared helpers for:

- fixed-port target definitions for LangGraph, Gateway, Frontend
- repo-root-aware command matching
- optional session-metadata rooted-PID targeting
- authoritative stop execution for those rooted trees

Keep the implementation limited to the spec’s three ports and current Windows-local commands.

- [ ] **Step 8: Run the stop-script test file to verify it passes**

Run: `powershell -NoProfile -File "scripts/stop-windows.Tests.ps1"`

Expected: PASS, including the new frontend and rooted-PID tests.

- [ ] **Step 9: Commit**

```bash
git add scripts/stop-windows.ps1 scripts/stop-windows.Tests.ps1
git commit -m "fix: make Windows stop flow repo aware"
```

---

### Task 3: Add startup-time healthy-session refusal and stale-session self-healing

**Files:**
- Modify: `scripts/start-windows.Tests.ps1`
- Modify: `scripts/start-windows.ps1`

- [ ] **Step 1: Write the failing test for healthy active-session refusal**

Add a Pester example where session metadata exists, the owner PID is alive, and the recorded role roots still own `2024`, `8001`, and `2026`. Assert startup:

- does not auto-clean
- reports that DeerFlow is already running
- directs the user to `stop-windows.bat`

This task is also responsible for implementing the session-health classification helper needed to distinguish `healthy`, `stale`, and unusable metadata.

- [ ] **Step 2: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: FAIL because startup currently treats all busy ports as fatal conflicts.

- [ ] **Step 3: Write the failing test for stale-session self-heal on DeerFlow-owned ports**

Add a Pester example where:

- session metadata exists
- owner PID is gone
- busy ports map to descendants of recorded role roots

Assert startup invokes the authoritative stop path, re-checks ports, and continues when the ports become free.

- [ ] **Step 4: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: FAIL because stale-session self-healing does not exist yet.

- [ ] **Step 5: Write the failing test for mixed-ownership refusal**

Add a Pester example where one fixed port belongs to recorded DeerFlow metadata and another belongs to an unrelated process. Assert startup refuses auto-clean and aborts safely.

- [ ] **Step 6: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: FAIL because startup cannot distinguish mixed ownership yet.

- [ ] **Step 7: Write the failing test for cleanup failure visibility**

Add a Pester example where self-healing is attempted but the authoritative stop path fails to free one of the fixed ports. Assert startup still aborts and keeps the cleanup failure visible.

- [ ] **Step 8: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: FAIL because startup does not yet perform this branch.

- [ ] **Step 9: Write the failing test for missing or inconsistent session metadata refusal**

Add a Pester example where the session file exists but lacks required role-root linkage or repo-specific evidence. Assert startup refuses auto-clean and falls back to the safe manual-guidance path.

- [ ] **Step 10: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: FAIL because startup does not yet treat incomplete metadata as advisory-only evidence.

- [ ] **Step 11: Implement the minimal startup self-healing flow**

Update `Invoke-DeerFlowWindowsStart` and supporting helpers to:

- load session metadata before the fixed-port check
- classify session state as none, healthy, stale, or unusable
- refuse to auto-clean healthy sessions and point to `stop-windows.bat`
- auto-clean only stale, repo-linked recorded role roots through the authoritative stop path
- re-check only `2024`, `8001`, and `2026` before continuing

- [ ] **Step 12: Run the full startup test file to verify it passes**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: PASS, including the new healthy-vs-stale session cases.

- [ ] **Step 13: Commit**

```bash
git add scripts/start-windows.ps1 scripts/start-windows.Tests.ps1 scripts/stop-windows.ps1 scripts/stop-windows.Tests.ps1
git commit -m "fix: self-heal stale Windows local sessions"
```

---

### Task 4: Add coordinated owner lifecycle and document the new flow

**Files:**
- Modify: `start-windows.bat`
- Modify: `stop-windows.bat`
- Modify: `scripts/start-windows.ps1`
- Modify: `scripts/stop-windows.ps1`
- Modify: `README.md`
- Modify: `README_zh.md`
- Modify: `backend/CLAUDE.md`

- [ ] **Step 1: Write the failing test for coordinated-session shutdown metadata retirement**

Add a Pester example asserting the coordinated owner path marks the session as `running` after readiness and retires or invalidates the session metadata on coordinated stop.

- [ ] **Step 2: Run the targeted test to verify it fails**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: FAIL because the startup flow still exits immediately without coordinated ownership behavior.

- [ ] **Step 3: Implement the entrypoint handoff to a coordinated owner**

Adjust `start-windows.bat` and `scripts/start-windows.ps1` so the user-facing startup path launches an explicit coordinated owner flow rather than a pure fire-and-forget script.

- [ ] **Step 4: Implement owner liveness and `running` session-state transitions**

Update `scripts/start-windows.ps1` so the coordinated owner remains alive after service launch, marks the session as `running` only after readiness succeeds, and stays authoritative for the active session.

- [ ] **Step 5: Implement coordinated stop-driven session retirement**

Update `stop-windows.bat` and `scripts/stop-windows.ps1` so coordinated stop invalidates or removes the current repo's session metadata after the authoritative stop path completes.

- [ ] **Step 6: Update user and developer documentation**

Document:

- fixed Windows local ports (`2024`, `8001`, `2026`)
- healthy-session refusal behavior
- stale-session self-healing behavior
- `stop-windows.bat` as the normal coordinated stop path

- [ ] **Step 7: Run the startup and stop test files to verify everything still passes**

Run:

```bash
powershell -NoProfile -File "scripts/start-windows.Tests.ps1"
powershell -NoProfile -File "scripts/stop-windows.Tests.ps1"
```

Expected: PASS for both files.

- [ ] **Step 8: Commit**

```bash
git add start-windows.bat stop-windows.bat scripts/start-windows.ps1 scripts/start-windows.Tests.ps1 scripts/stop-windows.ps1 scripts/stop-windows.Tests.ps1 README.md README_zh.md backend/CLAUDE.md
git commit -m "docs: describe Windows local-session self-healing"
```

---

### Task 5: Final verification

**Files:**
- Modify: none

- [ ] **Step 1: Run the PowerShell startup regression suite**

Run: `powershell -NoProfile -File "scripts/start-windows.Tests.ps1"`

Expected: PASS

- [ ] **Step 2: Run the PowerShell stop regression suite**

Run: `powershell -NoProfile -File "scripts/stop-windows.Tests.ps1"`

Expected: PASS

- [ ] **Step 3: Perform a manual smoke check if the environment allows it**

Validate at least these paths:

- healthy already-running DeerFlow session → second startup refuses and points to `stop-windows.bat`
- stale recorded DeerFlow session on `2024/8001/2026` → startup self-heals and continues
- unrelated process on one of the fixed ports → startup refuses to auto-kill and aborts safely

- [ ] **Step 4: Record verification evidence in the final handoff**

Include:

- exact automated commands run
- whether manual Windows smoke checks were executed or still need local verification
- any remaining limitation around the coordinated owner UX
