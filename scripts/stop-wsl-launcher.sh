#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/wsl-launcher-common.sh"

manifest_path="$(deerflow_session_manifest_path)"
if [[ ! -f "$manifest_path" ]]; then
  echo "[ERR ] No session manifest found for the current launcher session." >&2
  exit 1
fi

manifest_runtime="$(grep -E '"runtime_path"' "$manifest_path" | head -n1 | sed -E 's/.*: *"([^"]+)".*/\1/')"
if [[ "$manifest_runtime" != "$(deerflow_runtime_repo)" ]]; then
  echo "[ERR ] session manifest does not match the current runtime path." >&2
  exit 1
fi

echo "scoped stop ready for $(deerflow_runtime_repo)"
