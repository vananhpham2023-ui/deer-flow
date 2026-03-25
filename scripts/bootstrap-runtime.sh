#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/wsl-launcher-common.sh"

deerflow_reject_mnt_paths
deerflow_ensure_data_root
deerflow_clone_runtime_if_missing

if ! deerflow_launcher_installed; then
  echo "[ERR ] WSL launcher is not installed." >&2
  echo "[INFO] Run scripts/install-wsl-launcher.sh to install the launcher checkout." >&2
  exit 1
fi

exec bash "$(deerflow_launcher_start_artifact)"
