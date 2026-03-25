#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/wsl-launcher-common.sh"

deerflow_reject_mnt_paths
mkdir -p "$(deerflow_launcher_root)/scripts"
cat > "$(deerflow_launcher_start_artifact)" <<'EOF'
#!/usr/bin/env bash
printf 'installed launcher start\n'
EOF
chmod +x "$(deerflow_launcher_start_artifact)"
echo "install launcher at $(deerflow_launcher_root)"
