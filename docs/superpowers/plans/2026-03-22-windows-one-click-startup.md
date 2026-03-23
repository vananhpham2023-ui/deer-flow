# Windows One-Click Startup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a Windows-friendly one-click startup (`.bat` + `.ps1`) that does conservative auto-update, starts local dev services without nginx, and opens the UI in the default browser, with frontend dev rewrites proxying backend/LangGraph.

**Architecture:** Provide a thin `start-windows.bat` entrypoint that invokes `scripts/start-windows.ps1`. The PS script handles git update (safe, ff-only), config bootstrap, dependency preflight (no auto-install), port availability checks, launching three services in separate PowerShell windows, readiness waits, and opening `http://localhost:3000`. Update `frontend/next.config.js` to add dev-only rewrites (in `fallback`) so `/api/*` and `/api/langgraph/*` proxy to ports 8001/2024 without requiring nginx.

**Tech Stack:** Windows CMD + PowerShell, git CLI (optional), Node.js + pnpm, Python 3.12 + uv, Next.js rewrites.

---

## File Map (What Changes Where)

Create:

- `start-windows.bat` — double-click entrypoint, delegates to PowerShell script.
- `scripts/start-windows.ps1` — main Windows startup orchestrator.

Modify:

- `frontend/next.config.js` — dev-only rewrites proxying `/api/*` and `/api/langgraph/*` (preserve `/api/auth/*`).
- `README.md` — add Windows quick start.
- `README_zh.md` — add Windows quick start.

Create tests (scope: keep minimal and deterministic):

- `frontend/tests/next-rewrites.test.js` (or similar) — unit test for rewrites config to prevent accidental `/api/auth/*` proxying.

Notes:

- Backend unit tests are not necessary for this feature.
- PowerShell scripts are hard to unit test cross-platform; we will test via manual smoke steps and keep logic simple.

---

### Task 1: Add Dev Rewrites in Next.js

**Files:**
- Modify: `frontend/next.config.js`
- Create: `frontend/tests/next-rewrites.test.js`

- [ ] **Step 1: Write failing test for rewrites shape and behavior**

Create `frontend/tests/next-rewrites.test.js`:

```js
import assert from "node:assert/strict";

// next.config.js is ESM and imports env.js, so we must set SKIP_ENV_VALIDATION.
process.env.SKIP_ENV_VALIDATION = "1";
process.env.NODE_ENV = process.env.NODE_ENV ?? "development";

const configModule = await import("../next.config.js");
const config = configModule.default;

assert.equal(typeof config.rewrites, "function", "Expected next config to export rewrites() function");

const rewrites = await config.rewrites();
assert.ok(rewrites && typeof rewrites === "object", "Expected rewrites() to return an object");
assert.ok(Array.isArray(rewrites.fallback), "Expected rewrites().fallback to be an array");

// Ensure we do not proxy frontend auth route.
const hasAuthRewrite = rewrites.fallback.some((r) => typeof r?.source === "string" && r.source.startsWith("/api/auth"));
assert.equal(hasAuthRewrite, false, "Must not rewrite /api/auth/* to backend");

// Ensure our two proxies exist.
const hasLanggraph = rewrites.fallback.some((r) => r.source === "/api/langgraph/:path*" && String(r.destination).includes("http://localhost:2024"));
assert.equal(hasLanggraph, true, "Missing /api/langgraph proxy rewrite");

const hasApi = rewrites.fallback.some((r) => r.source === "/api/:path*" && String(r.destination).includes("http://localhost:8001"));
assert.equal(hasApi, true, "Missing /api proxy rewrite");

console.log("OK");
```

Add a package.json script if needed; otherwise run with `node` directly.

- [ ] **Step 2: Run test to verify it fails (before implementation)**

Run: `cd frontend; node tests/next-rewrites.test.js`

Expected: FAIL because `rewrites` does not exist yet.

- [ ] **Step 3: Implement rewrites in dev-only mode using fallback phase**

Update `frontend/next.config.js`:

```js
import "./src/env.js";

/** @type {import("next").NextConfig} */
const config = {
  devIndicators: false,
  async rewrites() {
    // Only apply in development to avoid changing production behavior.
    const isDev = process.env.NODE_ENV !== "production";
    if (!isDev) {
      return { beforeFiles: [], afterFiles: [], fallback: [] };
    }

    // Use fallback so Next.js route handlers (e.g., /api/auth/*) keep priority.
    return {
      beforeFiles: [],
      afterFiles: [],
      fallback: [
        {
          source: "/api/langgraph/:path*",
          destination: "http://localhost:2024/:path*",
        },
        {
          source: "/api/:path*",
          destination: "http://localhost:8001/api/:path*",
        },
      ],
    };
  },
};

export default config;
```

- [ ] **Step 4: Re-run test to verify it passes**

Run: `cd frontend; node tests/next-rewrites.test.js`

Expected: prints `OK`.

- [ ] **Step 5: Manual quick check (non-blocking but recommended)**

If you already have services running, confirm the frontend can reach:

- `http://localhost:3000/api/models` (should proxy to gateway)
- `http://localhost:3000/api/langgraph/threads` (should proxy to langgraph)

Note: exact endpoints may require auth/config; just validate proxying (no 404 from Next itself).

- [ ] **Step 6: Commit**

Run:

```bash
git add frontend/next.config.js frontend/tests/next-rewrites.test.js
git commit -m "feat: add Next.js dev rewrites for local backend"
```

---

### Task 2: Add Windows Entry Point (`start-windows.bat`)

**Files:**
- Create: `start-windows.bat`

- [ ] **Step 1: Write `start-windows.bat` (thin wrapper)**

Create `start-windows.bat`:

```bat
@echo off
setlocal

rem Ensure we run from repo root (where this bat lives).
set "REPO_ROOT=%~dp0"

rem Use PowerShell to run the main script. Bypass for this process only.
powershell -NoProfile -ExecutionPolicy Bypass -File "%REPO_ROOT%scripts\start-windows.ps1"

endlocal
```

- [ ] **Step 2: Manual check**

Double-click `start-windows.bat` and ensure it opens a PowerShell window and executes (even if it later fails due to missing deps).

- [ ] **Step 3: Commit**

```bash
git add start-windows.bat
git commit -m "feat: add Windows one-click entrypoint"
```

---

### Task 3: Implement `scripts/start-windows.ps1` Orchestrator

**Files:**
- Create: `scripts/start-windows.ps1`

- [ ] **Step 1: Implement helper functions (pure, small, testable by inspection)**

Include:

- Resolve repo root from script location.
- `Write-Info/Write-Warn/Write-Err` wrappers.
- `Test-CommandExists <name>`.
- `Get-RemoteOriginUrl`.
- `Is-OfficialOriginUrl` matching allowed URL forms.
- `Get-CurrentBranch`, `Get-UpstreamRef`.
- `Test-GitAvailable`.
- `Test-PortFree` / `Wait-PortTcp` / `Wait-HttpOk`.
- `Ensure-FileFromExample -Path -ExamplePath -AllowEmptyJson`.
- `Test-BackendDepsPresent` (heuristic: `backend/.venv` exists).
- `Test-FrontendDepsPresent` (heuristic: `frontend/node_modules` exists).

Accepted official origin URL patterns (must match one of these exactly or via normalized equivalent):

- `https://github.com/bytedance/deer-flow.git`
- `https://github.com/bytedance/deer-flow`
- `git@github.com:bytedance/deer-flow.git`
- `ssh://git@github.com/bytedance/deer-flow.git`

- [ ] **Step 2: Implement conservative auto-update flow**

Pseudo-logic:

```powershell
if (Test-GitAvailable) {
  if (-not (Test-Path -LiteralPath (Join-Path $repoRoot ".git"))) {
    Write-Warn "No .git directory found; skipping auto-update."
  } else {
  $origin = Get-RemoteOriginUrl
  $branch = Get-CurrentBranch
  $upstream = Get-UpstreamRef
  if (Is-OfficialOriginUrl $origin -and $branch -eq "main" -and $upstream -eq "origin/main") {
    git fetch origin main
    # Compare ahead/behind
    $counts = git rev-list --left-right --count HEAD...origin/main
    # counts like: "<ahead> <behind>"
    if ($behind -gt 0) {
      $dirty = (git status --porcelain).Length -gt 0
      if ($dirty) {
        git stash push --include-untracked -m "deer-flow auto-update (windows start)"
        $stashed = $true
      }
      git pull --ff-only origin main
      if ($stashed) {
        git stash pop
        if ($LASTEXITCODE -ne 0) { throw "stash pop failed" }
      }
    }
  } else {
    Write-Warn "Skipping auto-update (not on official main tracking origin/main)."
  }
  }
} else {
  Write-Warn "git not found; skipping auto-update."
}
```

Additional guardrails:

- If local is ahead or diverged (ahead > 0): warn and skip auto-update.
- Any failure in update flow stops startup (except missing git, which skips).

- [ ] **Step 3: Implement config bootstrap**

Ensure:

- `config.yaml` from `config.example.yaml`
- `.env` from `.env.example`
- `frontend/.env` from `frontend/.env.example`
- `extensions_config.json` from `extensions_config.example.json` (else create `{}`)

Never overwrite existing files.

- [ ] **Step 4: Implement dependency preflight (no auto-install)**

Check commands:

- `node`, `pnpm`, `uv`

Check dependency dirs:

- Backend: `backend/.venv` exists else print `cd backend; uv sync` and exit.
- Frontend: `frontend/node_modules` exists else print `cd frontend; pnpm install` and exit.

- [ ] **Step 5: Port availability preflight (no killing)**

Before starting anything, ensure ports are free:

- 2024, 8001, 3000

If any are in use: print which port(s) and exit.

- [ ] **Step 6: Start services in separate PowerShell windows**

Start in order (LangGraph, Gateway, Frontend). Use `Start-Process powershell` with:

- `-NoProfile`
- `-ExecutionPolicy Bypass`
- `-WorkingDirectory` to repo subdir
- `-ArgumentList` to run the command and keep window open

Example pattern:

```powershell
Start-Process powershell -WorkingDirectory $backendDir -ArgumentList @(
  "-NoProfile",
  "-ExecutionPolicy", "Bypass",
  "-Command",
  "`$host.UI.RawUI.WindowTitle='DeerFlow Gateway'; uv run uvicorn app.gateway.app:app --host 0.0.0.0 --port 8001 --reload; pause"
)
```

Exact startup commands to use:

```powershell
# LangGraph (port 2024)
Start-Process powershell -WorkingDirectory $backendDir -ArgumentList @(
  "-NoProfile",
  "-ExecutionPolicy", "Bypass",
  "-Command",
  "`$host.UI.RawUI.WindowTitle='DeerFlow LangGraph'; uv run langgraph dev --no-browser --allow-blocking --host 0.0.0.0 --port 2024; pause"
)

# Gateway (port 8001)
Start-Process powershell -WorkingDirectory $backendDir -ArgumentList @(
  "-NoProfile",
  "-ExecutionPolicy", "Bypass",
  "-Command",
  "`$host.UI.RawUI.WindowTitle='DeerFlow Gateway'; uv run uvicorn app.gateway.app:app --host 0.0.0.0 --port 8001 --reload; pause"
)

# Frontend (port 3000)
Start-Process powershell -WorkingDirectory $frontendDir -ArgumentList @(
  "-NoProfile",
  "-ExecutionPolicy", "Bypass",
  "-Command",
  "`$host.UI.RawUI.WindowTitle='DeerFlow Frontend'; pnpm run dev; pause"
)
```

Notes:

- Do not redirect logs to files by default; the window itself is the log.
- Keep the window open on exit (use `pause`) so failures are visible.

- [ ] **Step 7: Wait for readiness and open browser**

Readiness:

- Wait TCP 2024
- Wait HTTP `http://localhost:8001/health` (200)
- Wait TCP 3000

Then open browser:

```powershell
Start-Process "http://localhost:3000"
```

- [ ] **Step 8: Manual smoke test**

From repo root, run:

- `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/start-windows.ps1`

Expected:

- If deps missing, it prints required install commands and exits.
- If deps present, it launches 3 windows and opens the browser.

- [ ] **Step 9: Commit**

```bash
git add scripts/start-windows.ps1
git commit -m "feat: add Windows PowerShell local startup orchestrator"
```

---

### Task 4: Update README Docs

**Files:**
- Modify: `README.md`
- Modify: `README_zh.md`

- [ ] **Step 1: Update `README.md`**

Add a short Windows section under Quick Start:

- Mention `start-windows.bat`.
- Explain that it uses local mode (no Docker) and opens `http://localhost:3000`.
- List prerequisites: Node.js 22+, pnpm, Python 3.12+, uv, (git optional).
- Mention dependency install commands: `make install` or explicit `cd backend; uv sync` and `cd frontend; pnpm install`.

- [ ] **Step 2: Update `README_zh.md`**

Same content in Chinese.

- [ ] **Step 3: Commit**

```bash
git add README.md README_zh.md
git commit -m "docs: add Windows one-click local startup guide"
```

---

## Plan Verification (After Implementation)

- Run frontend rewrite test:
  - `cd frontend; node tests/next-rewrites.test.js`
- Run basic formatting/lint (optional):
  - `cd frontend; pnpm lint` (if installed)
- Manual Windows smoke:
  - Double-click `start-windows.bat`
  - Verify browser opens and UI loads
  - Verify UI can call `/api/models` and `/api/langgraph/*` via same-origin rewrites

---

## Execution Handoff

Plan complete and saved to `docs/superpowers/plans/2026-03-22-windows-one-click-startup.md`.

Two execution options:

1. Subagent-Driven (recommended) — I dispatch a fresh subagent per task, review between tasks, fast iteration
2. Inline Execution — Execute tasks in this session using executing-plans, batch execution with checkpoints

Which approach?
