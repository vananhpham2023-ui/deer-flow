#!/usr/bin/env bash
set -euo pipefail

deerflow_launcher_root() {
  printf '%s\n' "${DEER_FLOW_WSL_LAUNCHER_ROOT:-$HOME/deer-flow-launcher}"
}

deerflow_runtime_repo() {
  printf '%s\n' "${DEER_FLOW_WSL_RUNTIME_REPO:-$HOME/deer-flow}"
}

deerflow_data_root() {
  printf '%s\n' "${DEER_FLOW_DATA_ROOT:-$HOME/.config/deer-flow-user/runtime-home}"
}

deerflow_launcher_exec_path() {
  printf '%s\n' "${DEER_FLOW_LAUNCHER_EXEC_PATH:-$(pwd)}"
}

deerflow_launcher_start_artifact() {
  printf '%s\n' "$(deerflow_launcher_root)/scripts/start-wsl-launcher.sh"
}

deerflow_reject_mnt_paths() {
  local launcher_root runtime_repo data_root launcher_exec_path
  launcher_root="$(deerflow_launcher_root)"
  runtime_repo="$(deerflow_runtime_repo)"
  data_root="$(deerflow_data_root)"
  launcher_exec_path="$(deerflow_launcher_exec_path)"

  case "$launcher_root" in
    /mnt/*)
      echo "[ERR ] Launcher path must live in the WSL filesystem, not under /mnt/." >&2
      return 1
      ;;
  esac
  case "$runtime_repo" in
    /mnt/*)
      echo "[ERR ] Runtime path must live in the WSL filesystem, not under /mnt/." >&2
      return 1
      ;;
  esac
  case "$data_root" in
    /mnt/*)
      echo "[ERR ] Data root must live in the WSL filesystem, not under /mnt/." >&2
      return 1
      ;;
  esac
  case "$launcher_exec_path" in
    /mnt/*)
      echo "[ERR ] Launcher execution path must live in the WSL filesystem, not under /mnt/." >&2
      return 1
      ;;
  esac
}

deerflow_launcher_installed() {
  [[ -f "$(deerflow_launcher_start_artifact)" ]]
}

deerflow_ensure_data_root() {
  mkdir -p "$(deerflow_data_root)"
}

deerflow_clone_runtime_if_missing() {
  local runtime_repo
  runtime_repo="$(deerflow_runtime_repo)"
  if [[ -d "$runtime_repo/.git" ]]; then
    return 0
  fi

  mkdir -p "$(dirname "$runtime_repo")"
  git clone "${DEER_FLOW_OFFICIAL_REPO_URL:-https://github.com/bytedance/deer-flow.git}" "$runtime_repo"
}

deerflow_require_official_origin() {
  local runtime_repo origin_url normalized
  runtime_repo="$(deerflow_runtime_repo)"
  pushd "$runtime_repo" >/dev/null
  origin_url="$(git config --get remote.origin.url)"
  popd >/dev/null

  normalized="${origin_url%/}"
  if [[ "$normalized" == *.git ]]; then
    normalized="${normalized%.git}"
  fi

  case "$normalized" in
    https://github.com/bytedance/deer-flow|git@github.com:bytedance/deer-flow|ssh://git@github.com/bytedance/deer-flow)
      return 0
      ;;
    *)
      echo "[ERR ] Runtime repo origin is not the official DeerFlow repository." >&2
      return 1
      ;;
  esac
}

deerflow_require_main_branch() {
  local runtime_repo branch
  runtime_repo="$(deerflow_runtime_repo)"
  pushd "$runtime_repo" >/dev/null
  branch="$(git rev-parse --abbrev-ref HEAD)"
  popd >/dev/null
  if [[ "$branch" != "main" ]]; then
    echo "[ERR ] Runtime repo must be on main before startup." >&2
    return 1
  fi
}

deerflow_require_clean_worktree() {
  local runtime_repo status_output
  runtime_repo="$(deerflow_runtime_repo)"
  pushd "$runtime_repo" >/dev/null
  status_output="$(git status --porcelain)"
  popd >/dev/null
  if [[ -n "$status_output" ]]; then
    echo "[ERR ] Runtime repo must have a clean working tree before startup." >&2
    return 1
  fi
}

deerflow_require_external_data_root() {
  local launcher_root runtime_repo data_root
  launcher_root="$(deerflow_launcher_root)"
  runtime_repo="$(deerflow_runtime_repo)"
  data_root="$(deerflow_data_root)"

  case "$data_root" in
    "$launcher_root"|"$launcher_root"/*|"$runtime_repo"|"$runtime_repo"/*)
      echo "[ERR ] DEER_FLOW_HOME must resolve outside both launcher and runtime repos." >&2
      return 1
      ;;
  esac
}

deerflow_update_runtime_repo() {
  local runtime_repo
  runtime_repo="$(deerflow_runtime_repo)"
  pushd "$runtime_repo" >/dev/null
  git fetch origin
  git pull --ff-only origin main
  popd >/dev/null
}

deerflow_prepare_nginx_wrapper() {
  local runtime_repo data_root wrapper_dir wrapper_path real_nginx_bin error_log_path
  runtime_repo="$(deerflow_runtime_repo)"
  data_root="$(deerflow_data_root)"
  real_nginx_bin="${DEERFLOW_NGINX_BIN:-$(command -v nginx || true)}"

  if [[ -z "$real_nginx_bin" ]]; then
    echo "[ERR ] nginx is not installed in WSL. Install it first (for example: sudo apt install nginx)." >&2
    return 1
  fi

  wrapper_dir="$data_root/launcher-bin"
  wrapper_path="$wrapper_dir/nginx"
  error_log_path="$runtime_repo/logs/nginx-error.log"

  mkdir -p "$wrapper_dir" "$runtime_repo/logs"

  cat > "$wrapper_path" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

real_nginx_bin="${DEERFLOW_NGINX_BIN:?DEERFLOW_NGINX_BIN is required}"
error_log_path="${DEERFLOW_NGINX_ERROR_LOG:?DEERFLOW_NGINX_ERROR_LOG is required}"
combined_g="error_log ${error_log_path} notice;"
args=()

while (($#)); do
  case "$1" in
    -g)
      shift
      if (($# == 0)); then
        echo "nginx wrapper: missing value for -g" >&2
        exit 1
      fi
      combined_g+=" $1"
      ;;
    *)
      args+=("$1")
      ;;
  esac
  shift
done

exec "$real_nginx_bin" -g "$combined_g" "${args[@]}"
EOF
  chmod +x "$wrapper_path"

  export DEERFLOW_NGINX_BIN="$real_nginx_bin"
  export DEERFLOW_NGINX_ERROR_LOG="$error_log_path"
  export PATH="$wrapper_dir:$PATH"
}

deerflow_prepare_pnpm_wrapper() {
  local runtime_repo data_root wrapper_dir wrapper_path real_pnpm_bin
  runtime_repo="$(deerflow_runtime_repo)"
  data_root="$(deerflow_data_root)"
  real_pnpm_bin="${DEERFLOW_REAL_PNPM_BIN:-$(command -v pnpm || true)}"

  if [[ -z "$real_pnpm_bin" ]]; then
    echo "[ERR ] pnpm is not installed in WSL. Install it first." >&2
    return 1
  fi

  wrapper_dir="$data_root/launcher-bin"
  wrapper_path="$wrapper_dir/pnpm"

  mkdir -p "$wrapper_dir"

  cat > "$wrapper_path" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

real_pnpm_bin="${DEERFLOW_REAL_PNPM_BIN:?DEERFLOW_REAL_PNPM_BIN is required}"

if [[ "${1:-}" == "run" && "${2:-}" == "dev" ]]; then
  shift 2
  exec setsid ./node_modules/.bin/next dev --turbo "$@"
fi

exec "$real_pnpm_bin" "$@"
EOF
  chmod +x "$wrapper_path"

  export DEERFLOW_REAL_PNPM_BIN="$real_pnpm_bin"
  export PATH="$wrapper_dir:$PATH"
}

deerflow_prepare_runtime_wrappers() {
  deerflow_prepare_nginx_wrapper
  deerflow_prepare_pnpm_wrapper
}

deerflow_run_make_dev() {
  local runtime_repo data_root
  runtime_repo="$(deerflow_runtime_repo)"
  data_root="$(deerflow_data_root)"
  pushd "$runtime_repo" >/dev/null
  echo "DEER_FLOW_HOME=$data_root"
  deerflow_prepare_runtime_wrappers
  DEER_FLOW_HOME="$data_root" UV_NO_SYNC="${UV_NO_SYNC:-1}" make dev-daemon
  popd >/dev/null
}

deerflow_session_manifest_path() {
  printf '%s\n' "$(deerflow_data_root)/session-manifest.json"
}

deerflow_write_session_manifest() {
  local manifest_path
  manifest_path="$(deerflow_session_manifest_path)"
  mkdir -p "$(dirname "$manifest_path")"
  cat > "$manifest_path" <<EOF
{
  "launcher_path": "$(deerflow_launcher_root)",
  "runtime_path": "$(deerflow_runtime_repo)",
  "data_root": "$(deerflow_data_root)",
  "launcher_pid": $$,
  "started_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF
}

deerflow_require_runtime_config_ready() {
  local runtime_repo config_file example_file user_version example_version
  runtime_repo="$(deerflow_runtime_repo)"
  config_file="$runtime_repo/config.yaml"
  example_file="$runtime_repo/config.example.yaml"

  if [[ ! -f "$config_file" ]]; then
    echo "[ERR ] Runtime config is missing. Run 'make config'." >&2
    return 1
  fi

  if [[ -f "$example_file" ]]; then
    user_version="$(grep -E '^[[:space:]]*config_version:' "$config_file" 2>/dev/null | head -n1 | cut -d: -f2 | tr -d '[:space:]' || true)"
    example_version="$(grep -E '^[[:space:]]*config_version:' "$example_file" 2>/dev/null | head -n1 | cut -d: -f2 | tr -d '[:space:]' || true)"
    user_version="${user_version:-0}"
    example_version="${example_version:-0}"
    if [[ "$user_version" =~ ^[0-9]+$ && "$example_version" =~ ^[0-9]+$ ]] && (( user_version < example_version )); then
      echo "[ERR ] Runtime config is outdated. Run 'make config-upgrade'." >&2
      return 1
    fi
  fi
}

deerflow_require_runtime_dependencies() {
  local runtime_repo
  runtime_repo="$(deerflow_runtime_repo)"
  if [[ ! -d "$runtime_repo/backend/.venv" ]]; then
    echo "[ERR ] Backend dependencies missing. Run 'cd backend && uv sync'." >&2
    return 1
  fi
  if [[ ! -d "$runtime_repo/frontend/node_modules" ]]; then
    echo "[ERR ] Frontend dependencies missing. Run 'cd frontend && pnpm install'." >&2
    return 1
  fi
}

deerflow_require_openai_api_key() {
  if [[ -z "${OPENAI_API_KEY:-}" ]]; then
    echo "[ERR ] OPENAI_API_KEY is required for the configured GPT-5.4 runtime." >&2
    return 1
  fi
}
