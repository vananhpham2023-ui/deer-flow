# Windows port-conflict self-healing for local startup

Date: 2026-03-25

## Goal

Reduce recurring Windows local-startup failures caused by leftover DeerFlow service processes holding the fixed local development ports `2024`, `8001`, and `2026`.

## Confirmed Current Behavior

Windows local startup currently uses exactly these ports:

- `2024` for LangGraph
- `8001` for Gateway
- `2026` for Frontend

This behavior is defined in `scripts/start-windows.ps1` and covered by `scripts/start-windows.Tests.ps1`.

## Root Cause

- Windows local startup launches services in separate PowerShell windows instead of under a single long-lived supervisor.
- The resulting process trees can outlive the original launcher when users close windows manually, when shells crash, or when parent processes exit unexpectedly.
- On the next startup attempt, `scripts/start-windows.ps1` detects the busy ports and aborts, but it does not distinguish DeerFlow-owned leftovers from unrelated third-party services.
- The repository already has a DeerFlow-specific stop path in `stop-windows.bat` and `scripts/stop-windows.ps1`, but startup does not currently integrate with it for self-healing.

## Constraints

- Only fixed Windows local-startup ports are in scope: `2024`, `8001`, and `2026`.
- Never auto-kill unrelated services just because they occupy one of these ports.
- Auto-cleanup should only target process trees that can be confidently identified as DeerFlow-owned Windows local-startup services.
- Preserve clear error reporting when a conflicting service is not DeerFlow.
- Reuse existing stop logic where practical instead of inventing a second process-kill mechanism.

## Proposed Design

### 1. Track the Windows local-startup session explicitly

Add a small session-state file under a repo-local runtime directory such as `.deer-flow/windows-local-session.json`.

The session file should record:

- startup timestamp
- repo root
- owner process id for the coordinated Windows local-session launcher
- expected service roles
- known fixed ports: `2024`, `8001`, `2026`
- launched service metadata for every role, including role, fixed port, launcher/root PID, and launch command
- session status such as `starting`, `running`, `stopping`

The session file is not the sole source of truth for cleanup, but it provides a stable marker that a previous DeerFlow Windows local-startup session existed.

It must also let startup distinguish these cases:

- a healthy already-running DeerFlow local session
- a stale session whose owner process no longer exists
- no known prior session

### 2. Auto-clean on normal shutdown

Introduce a dedicated coordinated Windows local-session owner process that remains alive after the service windows are launched.

Instead of treating startup as fire-and-forget only, the coordinated launcher should:

- create or refresh the session file before opening service windows
- launch each service in a way that captures and records a repo-specific launcher/root PID for that role
- remain alive until the user explicitly ends the Windows local session through that coordinated entrypoint
- on coordinated shutdown, mark session status as `stopping`, invoke existing DeerFlow-specific stop logic, then remove or invalidate the session file

This is intended to cover the common case where the user exits the coordinated local-startup session normally.

Concrete control path:

- `start-windows.bat` becomes the user-facing entrypoint that starts the coordinated owner flow instead of a pure fire-and-forget script
- `scripts/start-windows.ps1` owns session creation, service launch metadata capture, readiness checks, and coordinated-owner lifecycle
- `stop-windows.bat` remains the user-facing stop entrypoint
- `scripts/stop-windows.ps1` becomes the authoritative repo-aware stop implementation used both by manual stop and by startup self-healing
- the coordinated owner is the only component allowed to mark a session as `running`
- the coordinated owner or the authoritative stop script is responsible for retiring the session file

Concrete ownership rule:

- if the recorded owner process is still alive and the expected ports are held by DeerFlow-identified processes for this repo, that session is considered healthy and must not be auto-killed by a second startup attempt
- in that case startup should abort with a clear message that DeerFlow is already running and instruct the user to use `stop-windows.bat`

### 3. Keep startup-time self-healing as a safety net

Before startup aborts on busy ports, it should inspect the occupants of `2024`, `8001`, and `2026` and determine whether they are DeerFlow-owned leftovers.

Confident DeerFlow matches require multiple pieces of evidence, not command-line shape alone. Required evidence should include:

- matching one of the three fixed Windows local-startup ports
- command-line shape matching the expected role for that port
- repo-root evidence in the command line or launch metadata that points to the current repository
- session evidence showing that the last known owner process is gone or the last known session is stale/incomplete
- role metadata proving the occupied process belongs to a recorded launcher/root PID or a descendant of that recorded PID

Expected role patterns include exact current Windows startup commands or descendants of the recorded role root, such as:

- `langgraph.exe ... --port 2024`
- `uvicorn app.gateway.app:app ... --port 8001`
- `pnpm run dev -- --port 2026` or the corresponding frontend dev server process tree associated with the current repo

If all busy ports are owned by confidently identified stale DeerFlow leftovers, startup should:

- log that DeerFlow leftovers were detected
- invoke the authoritative repo-aware stop helper automatically
- re-check the three fixed ports
- continue startup only if the ports become free

If any busy port is owned by a process that is not confidently identified as stale DeerFlow-owned, startup must not auto-kill it.

If startup detects a healthy already-running DeerFlow local session instead of a stale one, it must not self-heal. It should report that DeerFlow is already running and direct the user to `stop-windows.bat`.

### 4. Strengthen process identification before cleanup

Refactor the existing stop/start diagnostics around a shared “Windows local service identification” helper.

That helper should answer questions like:

- does this process command line match DeerFlow LangGraph on `2024`?
- does this process command line match DeerFlow Gateway on `8001`?
- does this process command line match DeerFlow Frontend dev server on `2026`?
- does the process tree include repo-specific evidence tying it to this repository?
- does session metadata indicate that the recorded owner is stale rather than healthy?
- is this process equal to, or a descendant of, the recorded launcher/root PID for the expected role?

This shared identification layer should be reused by:

- `scripts/stop-windows.ps1`
- `scripts/start-windows.ps1`
- tests for both scripts

Safety rule for auto-clean:

- startup self-healing may only `taskkill /T` process trees rooted in launcher/root PIDs recorded in the current repo's session metadata
- if the metadata is missing, inconsistent, or cannot be linked to the observed occupant, startup must refuse auto-clean and fall back to the safe manual-guidance path

### 5. Preserve safe fallback behavior

If startup finds a port busy but cannot prove the owner is DeerFlow, it should keep the current safe behavior:

- print the busy ports
- print PID and process name when available
- explain that the conflict is not auto-cleared because ownership is uncertain
- tell the user how to run `stop-windows.bat` when the conflict is known to be DeerFlow, or otherwise free the port manually

## Testing Strategy

Follow TDD with PowerShell tests.

Add or update tests to verify:

1. Windows local startup still treats only `2024`, `8001`, and `2026` as the fixed required ports.
2. Session metadata is created before service launch and records owner pid, repo root, and the fixed ports.
3. Session metadata records a per-role launcher/root PID for LangGraph, Gateway, and Frontend.
4. A healthy already-running DeerFlow local session is detected and startup refuses to auto-kill it, directing the user to `stop-windows.bat`.
5. DeerFlow-owned stale LangGraph leftovers on `2024` trigger automatic cleanup before startup continues.
6. DeerFlow-owned stale Gateway leftovers on `8001` trigger automatic cleanup before startup continues.
7. DeerFlow-owned stale Frontend leftovers on `2026` trigger automatic cleanup before startup continues.
8. Mixed ownership across busy ports does not auto-kill the uncertain/non-DeerFlow occupant and startup aborts safely.
9. A second DeerFlow checkout on the same machine is not treated as this repo's stale session unless the recorded repo-specific metadata matches.
10. `scripts/stop-windows.ps1` continues to target only DeerFlow-identified process trees, rooted in recorded launcher/root PIDs when session metadata is available.
11. Coordinated session shutdown invokes the DeerFlow stop path and invalidates the session metadata.
12. Missing or stale session files are treated as advisory evidence only, not sole proof of ownership.
13. Failed auto-cleanup keeps the error visible and does not silently continue.

## Files Likely to Change

- `scripts/start-windows.ps1`
- `scripts/start-windows.Tests.ps1`
- `scripts/stop-windows.ps1`
- `scripts/stop-windows.Tests.ps1`
- `start-windows.bat`
- `stop-windows.bat`
- `README.md`
- `README_zh.md`
- `backend/CLAUDE.md`

## Success Criteria

- A leftover DeerFlow LangGraph/Gateway/Frontend process from the previous Windows local-startup session no longer blocks the next startup indefinitely.
- Normal Windows local-session shutdown best-effort cleans DeerFlow-owned processes.
- A second startup attempt does not auto-kill a healthy already-running DeerFlow local session.
- Startup auto-cleanup never kills unrelated third-party processes solely because they occupy `2024`, `8001`, or `2026`.
- Regression tests cover both successful self-healing and safe refusal-to-kill cases.
