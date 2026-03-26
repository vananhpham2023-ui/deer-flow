# Windows One-Click Startup (bat + ps1)

Date: 2026-03-22

## Goal

Provide a Windows-friendly, double-clickable startup entrypoint for DeerFlow that:

- Prefers a local (non-Docker) dev path that reliably works on Windows.
- Automatically opens the UI in the default browser when ready.
- Before starting, detects whether the upstream GitHub repo has updates; if so, stashes local changes (including untracked), fast-forwards to upstream, then restores local changes.
- Avoids any broad "kill all processes by name" behavior to prevent collateral damage.

Non-goals:

- Full service lifecycle management (stop/restart/status) in v1.
- Supporting local nginx on Windows.
- Modifying Docker scripts (Docker is treated as optional; current user cannot install Docker).

## Constraints and Current Repo Behavior

- Existing repo startup scripts are bash-based (e.g., `scripts/serve.sh`, `scripts/start-daemon.sh`) and rely on utilities not always available on Windows.
- Frontend expects `/api/langgraph/*` and `/api/*` to be reachable behind a same-origin proxy (nginx in the default architecture). For Windows local mode, we will implement Next.js development-time rewrites to proxy these paths to local backend ports.
- Gateway code comments indicate CORS is centrally handled by nginx; therefore same-origin proxying is preferred for local mode.

## Deliverables

1. `start-windows.bat`
   - Thin entrypoint for double-click usage.
   - Delegates to `scripts/start-windows.ps1` with execution policy bypass for this process only.

2. `scripts/start-windows.ps1`
   - Main orchestration logic.
   - Performs conservative auto-update workflow.
   - Ensures minimal required config files exist (copies from example templates if missing).
   - Verifies required local tools for local mode.
   - Starts LangGraph, Gateway, and Frontend as separate PowerShell windows.
   - Waits for ports to become available and opens the UI URL.
   - No process-name mass killing.

3. `frontend/next.config.js` (update)
   - Add development-time rewrites for:
     - `/api/langgraph/:path*` => `http://localhost:2024/:path*`
     - `/api/:path*` => `http://localhost:8001/api/:path*`
   - Preserve the frontend's own API routes (currently `/api/auth/:path*`) by defining rewrites in a phase that runs *after* Next.js route handlers.
     - Implementation requirement: use the object form of `rewrites()` and put the proxy rules under `fallback` (NOT `beforeFiles`).
     - Rationale: ensures filesystem routes like `app/api/auth/[...all]/route.ts` keep precedence and are not proxied to the gateway.
   - Rewrites must be active only in dev mode to avoid production behavior changes.

4. Documentation updates
   - `README.md` and `README_zh.md`: add a Windows quick-start section describing `start-windows.bat` local mode and prerequisites.

## User Experience

### Normal flow

1. User double-clicks `start-windows.bat` from repo root.
2. Script performs Git check/update (if eligible).
3. Script ensures config files exist.
4. Script starts services:
   - LangGraph on port 2024
   - Gateway on port 8001
   - Frontend on port 3000
5. Script waits for readiness, then opens `http://localhost:3000`.

### Messages and clarity

- Script prints what it is doing (update, config bootstrap, start services, wait ports).
- On failure, script prints actionable next steps (missing tools, port conflicts, git conflicts).

## Conservative Auto-Update Workflow

Auto-update is only performed when all of these are true:

- Repo is a Git repository.
- `origin` remote URL matches the official DeerFlow repository.
  - Acceptable examples:
    - `https://github.com/bytedance/deer-flow.git`
    - `https://github.com/bytedance/deer-flow`
    - `git@github.com:bytedance/deer-flow.git`
    - `ssh://git@github.com/bytedance/deer-flow.git`
- Current branch is `main`.
- Upstream tracking branch is `origin/main`.

Algorithm:

1. `git fetch origin main`
2. Determine whether local is behind upstream.
3. If behind:
   - If working tree is dirty OR untracked files exist, run `git stash push --include-untracked` with a recognizable message.
   - Run `git pull --ff-only origin main`.
   - Restore changes:
     - Prefer `git stash pop`.
     - If pop fails (conflicts), stop and instruct the user to resolve; do NOT start services.

Notes:

- No forced merges/rebases.
- No reset/hard checkout.

Git availability:

- If `git` is not installed or not runnable, the script prints a warning and skips auto-update, then proceeds to local startup.

## Local Mode Startup Details (No nginx)

### Processes

Services are started as separate PowerShell windows to keep logs visible:

- LangGraph:
  - Workdir: `backend/`
  - Command: `uv run langgraph dev --no-browser --allow-blocking --host 0.0.0.0 --port 2024`

- Gateway:
  - Workdir: `backend/`
  - Command: `uv run uvicorn app.gateway.app:app --host 0.0.0.0 --port 8001 --reload`

- Frontend:
  - Workdir: `frontend/`
  - Command: `pnpm run dev`

### Readiness checks

Preflight:

- Before starting any service, check that all required ports are free (2024/8001/3000).
- If any port is already in use, print a clear error and exit. Do not attempt to terminate or take ownership of the process using that port.

Readiness:

- Use TCP connect checks for LangGraph (2024) and Frontend (3000) with timeouts.
- For Gateway (8001), prefer an HTTP readiness check:
  - `GET http://localhost:8001/health` should return 200.

### Browser opening

After all ports are ready, open the default browser:

- URL: `http://localhost:3000`

## Avoiding Dangerous Process Killing

The script must not:

- Call `taskkill`/`Stop-Process` using broad name patterns (e.g., `node`, `python`, `nginx`, `uvicorn`, `langgraph`).
- Use "kill all processes listening on port" techniques.

Instead:

- If ports are already in use, print a clear error and exit.
- The started processes run in their own consoles; the user can close those windows to stop.

## Config Bootstrap

If missing, create by copying examples:

- `config.yaml` from `config.example.yaml`
- `.env` from `.env.example`
- `frontend/.env` from `frontend/.env.example`
- `extensions_config.json` from `extensions_config.example.json` (or create `{}` if example missing)

If config exists, do not overwrite.

## Dependency Installation Policy

The startup script does not automatically install dependencies.

Detection rules for v1 are intentionally strict and simple:

- Backend dependencies are considered installed only if `backend/.venv` exists.
  - If `backend/.venv` does not exist, the script prints the exact command(s) to run and exits:
    - `cd backend; uv sync`
  - `backend/.venv` is the required backend readiness check for v1, not just an example heuristic.
  - Supporting custom Python virtual environment locations is out of scope for v1.

- Frontend dependencies are considered installed only if `frontend/node_modules` exists.
  - If `frontend/node_modules` does not exist, the script prints the exact command(s) to run and exits:
    - `cd frontend; pnpm install`

Rationale: keeps one-click startup predictable and avoids long-running network installs or partially-installed states.

## Compatibility Notes

- Requires PowerShell 5.1+ (Windows default) or PowerShell 7+.
- Requires local toolchain installed for local mode: Node.js, pnpm, uv.
- Docker is optional and not part of the primary path.

## Verification Plan

Manual verification on Windows:

1. Fresh clone: run `start-windows.bat` and verify it creates missing config files.
2. With upstream behind and dirty working tree: ensure stash/pull/pop happens and leaves working tree as expected.
3. Port conflict: start a dummy service on 3000 and confirm script exits with an error without killing anything.
4. Successful startup: verify browser opens and UI can load models list and start a chat (front-end rewrites functioning).
