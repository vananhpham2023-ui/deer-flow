#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/wsl-launcher-common.sh"

deerflow_reject_mnt_paths

if ! deerflow_launcher_installed; then
  echo "[ERR ] WSL launcher is not installed." >&2
  echo "[INFO] Run scripts/install-wsl-launcher.sh to install the launcher checkout." >&2
  exit 1
fi

if [[ ! -d "$(deerflow_runtime_repo)/.git" ]]; then
  echo "[ERR ] Runtime repo is missing. Run launcher bootstrap first." >&2
  exit 1
fi

deerflow_require_official_origin
deerflow_require_main_branch
deerflow_require_clean_worktree

deerflow_update_runtime_repo
deerflow_require_external_data_root
deerflow_require_runtime_config_ready
deerflow_require_runtime_dependencies
deerflow_require_openai_api_key
deerflow_write_session_manifest
deerflow_run_make_dev

echo "launcher start: $(deerflow_launcher_root)"
