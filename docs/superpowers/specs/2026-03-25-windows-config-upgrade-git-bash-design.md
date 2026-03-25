# Windows config-upgrade Git Bash compatibility

Date: 2026-03-25

## Goal

Fix Windows startup so outdated `config.yaml` can still be auto-upgraded via `scripts/config-upgrade.sh` when startup is launched from PowerShell.

## Root Cause

- `scripts/start-windows.ps1` currently calls `bash` with a native Windows path to `scripts/config-upgrade.sh`.
- In environments where `bash` resolves to Git Bash/MSYS on Windows, native `E:\...` paths may not be interpreted correctly when handed across process boundaries.
- In environments where `bash` resolves through WSL integration, a Git-Bash-style `/e/...` path is also not appropriate.
- Therefore the startup wrapper must target Git Bash/MSYS semantics explicitly for auto-upgrade, and otherwise fall back to the existing warn-and-continue behavior.

## Constraints

- Keep `scripts/config-upgrade.sh` as the single source of truth for config upgrade behavior.
- Do not introduce dangerous shell quoting that breaks paths containing spaces or non-ASCII characters.
- Preserve current startup behavior when auto-upgrade fails: warn and continue startup.
- Keep the fix scoped to the Windows startup wrapper rather than reimplementing upgrade logic in PowerShell.

## Proposed Design

### 1. Add a Windows-to-Git-Bash path conversion helper

In `scripts/start-windows.ps1`, add a small helper that converts an absolute Windows path such as:

- `E:\文档们\不学了！\学习\deer-flow\scripts\config-upgrade.sh`

into a Git-Bash-friendly path such as:

- `/e/文档们/不学了！/学习/deer-flow/scripts/config-upgrade.sh`

The helper should:

- Require an absolute path with drive letter
- Normalize backslashes to forward slashes
- Lowercase the drive letter in the Bash path form
- Preserve spaces and non-ASCII characters exactly
- Throw for unsupported input instead of guessing silently

Unsupported inputs include:

- UNC paths such as `\\server\share\...`
- relative paths
- paths without a drive letter

Any such failure should be caught by the caller and treated as a non-fatal auto-upgrade failure with the existing warning/manual guidance.

### 2. Add a Bash-flavor probe for Git Bash/MSYS

Before using `/e/...` path translation, startup should verify that the discovered `bash` is compatible with Git-Bash-style paths.

The wrapper should launch `bash -lc 'uname -s'` and accept shells whose reported platform starts with:

- `MINGW`
- `MSYS`

If the probe fails, returns a non-zero code, or reports a different environment, startup should:

- warn that auto-upgrade only supports Git Bash/MSYS path semantics on Windows
- tell the user they can run `make config-upgrade` manually later
- continue startup with the current `config.yaml`

### 3. Invoke Bash through `-lc` with the converted script path

Instead of passing the raw Windows path as a direct `Start-Process` argument, startup should:

- Convert the script path to Git-Bash form
- Single-quote and escape the converted path for Bash
- Run `bash -lc '<converted-path>'`

This keeps execution semantics under Bash while ensuring the path is parsed as a valid Unix-style path.

Escaping rule:

- wrap the converted path in single quotes for Bash
- escape any literal single quote in the path using the standard Bash-safe pattern: close quote, insert `"'"`, reopen quote
- example: the path fragment `O'Brien` must become `'O'"'"'Brien'` inside the string passed to `bash -lc`
- implementation should first build a shell-escaped script path string, then use that escaped string as the entire `-lc` payload

### 4. Preserve current failure handling

If any of the following happen:

- path conversion fails
- `bash` exits non-zero
- `Start-Process` throws

startup should keep the existing behavior:

- print a warning
- tell the user they can run `make config-upgrade` manually later
- continue startup with the current `config.yaml`

## Testing Strategy

Follow TDD in `scripts/start-windows.Tests.ps1`.

Add or update tests to verify:

1. outdated config triggers a Bash launch using `-lc`
2. the Bash command contains a Git-Bash-style path, not a raw `E:\...` path
3. the helper converts drive-letter paths correctly while preserving spaces and non-ASCII characters
4. the helper correctly escapes a path containing a literal apostrophe
5. unsupported inputs such as UNC paths are rejected by the helper
6. failure from the spawned upgrade process still emits the warning and manual guidance
7. unsupported or non-Git-Bash `bash` environments warn and continue instead of trying to run the script

Manual validation on Windows should also confirm the converted path actually executes `scripts/config-upgrade.sh` under a real Git Bash installation.

No behavior change is planned for port conflict handling in this fix.

## Files to Change

- `scripts/start-windows.ps1`
- `scripts/start-windows.Tests.ps1`

## Success Criteria

- Running Windows startup from a repo path containing spaces or non-ASCII characters no longer passes a raw `E:\...` path to Git Bash for config upgrade
- On systems where `bash` is not Git Bash/MSYS-compatible, startup warns and continues instead of attempting an invalid path translation
- Existing auto-upgrade failure path still warns and continues cleanly when upgrade cannot run
- New regression tests cover the Bash invocation contract
