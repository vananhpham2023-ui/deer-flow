#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INSTALL_SCRIPT="$ROOT_DIR/scripts/install-wsl-launcher.sh"
BOOTSTRAP_SCRIPT="$ROOT_DIR/scripts/bootstrap-runtime.sh"
START_SCRIPT="$ROOT_DIR/scripts/start-wsl-launcher.sh"
STOP_SCRIPT="$ROOT_DIR/scripts/stop-wsl-launcher.sh"

TEST_TMPDIR=""
TEST_BIN_DIR=""
TEST_LOG=""
ORIGINAL_PATH="$PATH"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_status() {
  local expected="$1"
  local actual="$2"
  if [[ "$expected" != "$actual" ]]; then
    fail "expected status $expected, got $actual"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  if [[ "$haystack" != *"$needle"* ]]; then
    fail "expected output to contain: $needle"
  fi
}

assert_order() {
  local haystack="$1"
  local first="$2"
  local second="$3"
  local first_line second_line
  first_line="$(printf '%s\n' "$haystack" | nl -ba | grep -F "$first" | head -n1 | awk '{print $1}')"
  second_line="$(printf '%s\n' "$haystack" | nl -ba | grep -F "$second" | head -n1 | awk '{print $1}')"
  if [[ -z "$first_line" || -z "$second_line" ]]; then
    fail "order assertion missing entries: $first / $second"
  fi
  if (( first_line >= second_line )); then
    fail "expected '$first' before '$second'"
  fi
}

cleanup() {
  PATH="$ORIGINAL_PATH"
  if [[ -n "$TEST_TMPDIR" && -d "$TEST_TMPDIR" ]]; then
    rm -rf "$TEST_TMPDIR"
  fi
}
trap cleanup EXIT

setup_testbin() {
  cleanup || true
  TEST_TMPDIR="$(mktemp -d)"
  TEST_BIN_DIR="$TEST_TMPDIR/bin"
  TEST_LOG="$TEST_TMPDIR/log.txt"
  mkdir -p "$TEST_BIN_DIR"
  : > "$TEST_LOG"
  export PATH="$TEST_BIN_DIR:$ORIGINAL_PATH"
  export TEST_LOG
  export DEER_FLOW_WSL_LAUNCHER_ROOT="$TEST_TMPDIR/launcher"
  export DEER_FLOW_WSL_RUNTIME_REPO="$TEST_TMPDIR/runtime/deer-flow"
  export DEER_FLOW_DATA_ROOT="$TEST_TMPDIR/data-root"
  export DEER_FLOW_OFFICIAL_REPO_URL="https://github.com/bytedance/deer-flow.git"
  export DEER_FLOW_LAUNCHER_EXEC_PATH="$TEST_TMPDIR/launcher-exec"
  export TEST_GIT_ORIGIN_URL="https://github.com/bytedance/deer-flow"
  export TEST_GIT_BRANCH="main"
  export TEST_GIT_STATUS=""
  unset OPENAI_API_KEY
}

write_mock_git() {
  cat > "$TEST_BIN_DIR/git" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'git %s\n' "$*" >> "$TEST_LOG"
case "$1" in
  clone)
    mkdir -p "$3/.git" "$3/scripts"
    cat > "$3/scripts/start-wsl-launcher.sh" <<'EOS'
#!/usr/bin/env bash
printf 'installed launcher start\n'
EOS
    chmod +x "$3/scripts/start-wsl-launcher.sh"
    exit 0
    ;;
  config)
    if [[ "$*" == 'config --get remote.origin.url' ]]; then
      printf '%s\n' "$TEST_GIT_ORIGIN_URL"
      exit 0
    fi
    ;;
  rev-parse)
    if [[ "$*" == 'rev-parse --abbrev-ref HEAD' ]]; then
      printf '%s\n' "$TEST_GIT_BRANCH"
      exit 0
    fi
    ;;
  status)
    if [[ "$*" == 'status --porcelain' ]]; then
      if [[ -n "$TEST_GIT_STATUS" ]]; then
        printf '%s\n' "$TEST_GIT_STATUS"
      fi
      exit 0
    fi
    ;;
  fetch)
    if [[ "$*" == 'fetch origin' ]]; then
      exit 0
    fi
    ;;
  pull)
    if [[ "$*" == 'pull --ff-only origin main' ]]; then
      exit 0
    fi
    ;;
esac
exit 0
EOF
  chmod +x "$TEST_BIN_DIR/git"
}

write_mock_make() {
  cat > "$TEST_BIN_DIR/make" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'UV_NO_SYNC=%s\n' "${UV_NO_SYNC:-}" >> "$TEST_LOG"
printf 'DEERFLOW_NGINX_BIN=%s\n' "${DEERFLOW_NGINX_BIN:-}" >> "$TEST_LOG"
printf 'DEERFLOW_REAL_PNPM_BIN=%s\n' "${DEERFLOW_REAL_PNPM_BIN:-}" >> "$TEST_LOG"
printf 'PATH=%s\n' "$PATH" >> "$TEST_LOG"
printf 'make %s\n' "$*" >> "$TEST_LOG"
exit 0
EOF
  chmod +x "$TEST_BIN_DIR/make"
}

write_mock_pnpm() {
  cat > "$TEST_BIN_DIR/pnpm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'real-pnpm %s\n' "$*" >> "$TEST_LOG"
exit 0
EOF
  chmod +x "$TEST_BIN_DIR/pnpm"
}

run_install() {
  bash "$INSTALL_SCRIPT" 2>&1
}

run_bootstrap() {
  bash "$BOOTSTRAP_SCRIPT" 2>&1
}

run_start() {
  bash "$START_SCRIPT" 2>&1
}

run_stop() {
  bash "$STOP_SCRIPT" 2>&1
}

test_launcher_install_guidance_when_launcher_missing() {
  setup_testbin
  local output status
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'launcher'
  assert_contains "$output" 'install'
}

test_runtime_bootstrap_clones_missing_repo() {
  setup_testbin
  write_mock_git
  run_install >/dev/null
  local output status
  set +e
  output="$(run_bootstrap)"
  status=$?
  set -e
  assert_status 0 "$status"
  assert_contains "$(cat "$TEST_LOG")" 'git clone'
}

test_bootstrap_hands_off_to_launcher_start_flow() {
  setup_testbin
  write_mock_git
  run_install >/dev/null
  local output status
  set +e
  output="$(run_bootstrap)"
  status=$?
  set -e
  assert_status 0 "$status"
  assert_contains "$output" 'installed launcher start'
}

test_launcher_rejects_mnt_paths() {
  setup_testbin
  write_mock_git
  export DEER_FLOW_WSL_LAUNCHER_ROOT='/mnt/e/deer-flow-launcher'
  local output status
  set +e
  output="$(run_bootstrap)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" '/mnt/'

  setup_testbin
  write_mock_git
  export DEER_FLOW_WSL_RUNTIME_REPO='/mnt/e/deer-flow'
  set +e
  output="$(run_bootstrap)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" '/mnt/'

  setup_testbin
  write_mock_git
  export DEER_FLOW_DATA_ROOT='/mnt/e/deer-flow-data'
  set +e
  output="$(run_bootstrap)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" '/mnt/'
}

test_launcher_checkout_execution_rejects_mnt_path() {
  setup_testbin
  write_mock_git
  run_install >/dev/null
  export DEER_FLOW_LAUNCHER_EXEC_PATH='/mnt/e/deer-flow-launcher'
  local output status
  set +e
  output="$(run_bootstrap)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" '/mnt/'
}

make_runtime_ready() {
  mkdir -p "$DEER_FLOW_WSL_RUNTIME_REPO/.git"
  mkdir -p "$DEER_FLOW_WSL_RUNTIME_REPO/backend/.venv"
  mkdir -p "$DEER_FLOW_WSL_RUNTIME_REPO/frontend/node_modules"
  export OPENAI_API_KEY="test-openai-key"
  cat > "$DEER_FLOW_WSL_RUNTIME_REPO/config.yaml" <<'EOF'
config_version: 3
models:
  - name: test-model
    display_name: Test Model
    use: langchain_openai:ChatOpenAI
    model: gpt-5.4
    api_key: $OPENAI_API_KEY
EOF
  cat > "$DEER_FLOW_WSL_RUNTIME_REPO/config.example.yaml" <<'EOF'
config_version: 3
models:
  - name: test-model
    display_name: Test Model
    use: langchain_openai:ChatOpenAI
    model: gpt-5.4
    api_key: $OPENAI_API_KEY
EOF
}

test_external_data_root_must_live_outside_launcher_and_runtime() {
  setup_testbin
  write_mock_git
  write_mock_make
  run_install >/dev/null
  make_runtime_ready
  local output status

  export DEER_FLOW_DATA_ROOT="$DEER_FLOW_WSL_RUNTIME_REPO/.deer-flow"
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'DEER_FLOW_HOME'

  export DEER_FLOW_DATA_ROOT="$DEER_FLOW_WSL_LAUNCHER_ROOT/.deer-flow"
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'DEER_FLOW_HOME'
}

test_relative_memory_path_resolves_via_deer_flow_home() {
  setup_testbin
  write_mock_git
  write_mock_make
  run_install >/dev/null
  make_runtime_ready
  local output status

  export DEER_FLOW_DATA_ROOT="$TEST_TMPDIR/data-home"
  cat > "$DEER_FLOW_WSL_RUNTIME_REPO/config.yaml" <<'EOF'
config_version: 3
models:
  default: test-model
memory:
  storage_path: memory.json
EOF

  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 0 "$status"
  assert_contains "$output" 'DEER_FLOW_HOME='
}

test_soul_and_agent_data_follow_deer_flow_home_contract() {
  setup_testbin
  write_mock_git
  write_mock_make
  run_install >/dev/null
  make_runtime_ready
  export DEER_FLOW_DATA_ROOT="$TEST_TMPDIR/data-home"
  mkdir -p "$DEER_FLOW_DATA_ROOT/agents/test-agent"
  printf 'You are test-agent\n' > "$DEER_FLOW_DATA_ROOT/agents/test-agent/SOUL.md"
  local output status

  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 0 "$status"
  assert_contains "$output" 'DEER_FLOW_HOME='
}

test_start_writes_session_manifest_to_external_data_root() {
  setup_testbin
  write_mock_git
  write_mock_make
  run_install >/dev/null
  make_runtime_ready
  export DEER_FLOW_DATA_ROOT="$TEST_TMPDIR/data-home"
  local output status manifest_path

  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 0 "$status"

  manifest_path="$DEER_FLOW_DATA_ROOT/session-manifest.json"
  [[ -f "$manifest_path" ]] || fail "expected session manifest at $manifest_path"
  assert_contains "$(cat "$manifest_path")" 'launcher_path'
  assert_contains "$(cat "$manifest_path")" 'runtime_path'
  assert_contains "$(cat "$manifest_path")" 'data_root'
  assert_contains "$(cat "$manifest_path")" 'launcher_pid'
  assert_contains "$(cat "$manifest_path")" 'started_at'
}

test_stop_requires_matching_session_manifest() {
  setup_testbin
  write_mock_git
  write_mock_make
  run_install >/dev/null
  make_runtime_ready
  export DEER_FLOW_DATA_ROOT="$TEST_TMPDIR/data-home"
  mkdir -p "$DEER_FLOW_DATA_ROOT"
  cat > "$DEER_FLOW_DATA_ROOT/session-manifest.json" <<EOF
{
  "launcher_path": "$DEER_FLOW_WSL_LAUNCHER_ROOT",
  "runtime_path": "/tmp/some-other-runtime",
  "data_root": "$DEER_FLOW_DATA_ROOT",
  "launcher_pid": 12345,
  "started_at": "2026-03-25T00:00:00Z"
}
EOF
  local output status
  set +e
  output="$(run_stop)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'session manifest'
  assert_contains "$output" 'runtime'
}

test_start_requires_official_origin_main_and_clean_tree() {
  setup_testbin
  write_mock_git
  write_mock_make
  run_install >/dev/null
  make_runtime_ready
  local output status

  export TEST_GIT_ORIGIN_URL='https://github.com/someone/deer-flow'
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'official'

  export TEST_GIT_ORIGIN_URL='git@github.com:bytedance/deer-flow'
  export TEST_GIT_BRANCH='feature/foo'
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'main'

  export TEST_GIT_BRANCH='main'
  export TEST_GIT_STATUS=' M README.md'
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'clean'
}

test_start_fetches_before_pull_and_runs_make_dev_daemon() {
  setup_testbin
  write_mock_git
  write_mock_make
  write_mock_pnpm
  run_install >/dev/null
  make_runtime_ready
  local output status log
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 0 "$status"
  log="$(cat "$TEST_LOG")"
  assert_contains "$log" 'git fetch origin'
  assert_contains "$log" 'git pull --ff-only origin main'
  assert_order "$log" 'git fetch origin' 'git pull --ff-only origin main'
  assert_contains "$log" 'make dev-daemon'
}

test_start_runs_make_dev_daemon_with_uv_no_sync() {
  setup_testbin
  write_mock_git
  write_mock_make
  write_mock_pnpm
  run_install >/dev/null
  make_runtime_ready
  local output status log
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 0 "$status"
  log="$(cat "$TEST_LOG")"
  assert_contains "$log" 'UV_NO_SYNC=1'
  assert_contains "$log" 'make dev-daemon'
}

test_start_prepares_runtime_wrappers_for_daemon_start() {
  setup_testbin
  write_mock_git
  write_mock_make
  write_mock_pnpm
  run_install >/dev/null
  make_runtime_ready
  local output status log wrapper_path wrapper_dir pnpm_wrapper_path
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 0 "$status"
  wrapper_dir="$DEER_FLOW_DATA_ROOT/launcher-bin"
  wrapper_path="$wrapper_dir/nginx"
  pnpm_wrapper_path="$wrapper_dir/pnpm"
  [[ -x "$wrapper_path" ]] || fail "expected nginx wrapper at $wrapper_path"
  [[ -x "$pnpm_wrapper_path" ]] || fail "expected pnpm wrapper at $pnpm_wrapper_path"
  log="$(cat "$TEST_LOG")"
  assert_contains "$log" "PATH=$wrapper_dir:"
  assert_contains "$log" 'DEERFLOW_NGINX_BIN='
  assert_contains "$log" 'DEERFLOW_REAL_PNPM_BIN='
  assert_contains "$(cat "$wrapper_path")" 'DEERFLOW_NGINX_ERROR_LOG'
  assert_contains "$(cat "$pnpm_wrapper_path")" 'next dev --turbo'
}

test_start_requires_openai_api_key_env() {
  setup_testbin
  write_mock_git
  write_mock_make
  write_mock_pnpm
  run_install >/dev/null
  make_runtime_ready
  unset OPENAI_API_KEY
  local output status

  set +e
  output="$(run_start)"
  status=$?
  set -e

  assert_status 1 "$status"
  assert_contains "$output" 'OPENAI_API_KEY'
}

test_start_checks_config_and_dependencies_after_pull() {
  setup_testbin
  write_mock_git
  write_mock_make
  run_install >/dev/null
  mkdir -p "$DEER_FLOW_WSL_RUNTIME_REPO/.git"
  local output status

  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'make config'

  cat > "$DEER_FLOW_WSL_RUNTIME_REPO/config.yaml" <<'EOF'
config_version: 0
models:
  default: test-model
EOF
  cat > "$DEER_FLOW_WSL_RUNTIME_REPO/config.example.yaml" <<'EOF'
config_version: 3
models:
  default: test-model
EOF
  mkdir -p "$DEER_FLOW_WSL_RUNTIME_REPO/backend/.venv" "$DEER_FLOW_WSL_RUNTIME_REPO/frontend/node_modules"
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'make config-upgrade'

  cat > "$DEER_FLOW_WSL_RUNTIME_REPO/config.yaml" <<'EOF'
config_version: 3
models:
  default: test-model
EOF
  cat > "$DEER_FLOW_WSL_RUNTIME_REPO/config.example.yaml" <<'EOF'
config_version: 3
models:
  default: test-model
EOF
  rm -rf "$DEER_FLOW_WSL_RUNTIME_REPO/backend/.venv" "$DEER_FLOW_WSL_RUNTIME_REPO/frontend/node_modules"
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'cd backend && uv sync'

  mkdir -p "$DEER_FLOW_WSL_RUNTIME_REPO/backend/.venv"
  set +e
  output="$(run_start)"
  status=$?
  set -e
  assert_status 1 "$status"
  assert_contains "$output" 'cd frontend && pnpm install'
}

if [[ "${DEER_FLOW_TEST_CASE:-}" == "origin-main-clean" ]]; then
  test_start_requires_official_origin_main_and_clean_tree
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "fetch-pull-dev" ]]; then
  test_start_fetches_before_pull_and_runs_make_dev_daemon
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "uv-no-sync" ]]; then
  test_start_runs_make_dev_daemon_with_uv_no_sync
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "nginx-wrapper" ]]; then
  test_start_prepares_runtime_wrappers_for_daemon_start
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "openai-key" ]]; then
  test_start_requires_openai_api_key_env
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "post-pull-readiness" ]]; then
  test_start_checks_config_and_dependencies_after_pull
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "external-data-root" ]]; then
  test_external_data_root_must_live_outside_launcher_and_runtime
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "memory-via-home" ]]; then
  test_relative_memory_path_resolves_via_deer_flow_home
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "soul-via-home" ]]; then
  test_soul_and_agent_data_follow_deer_flow_home_contract
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "session-manifest" ]]; then
  test_start_writes_session_manifest_to_external_data_root
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

if [[ "${DEER_FLOW_TEST_CASE:-}" == "scoped-stop" ]]; then
  test_stop_requires_matching_session_manifest
  printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh [%s]\n' "$DEER_FLOW_TEST_CASE"
  exit 0
fi

test_launcher_install_guidance_when_launcher_missing
test_runtime_bootstrap_clones_missing_repo
test_bootstrap_hands_off_to_launcher_start_flow
test_launcher_rejects_mnt_paths
test_launcher_checkout_execution_rejects_mnt_path
test_start_requires_official_origin_main_and_clean_tree
test_start_fetches_before_pull_and_runs_make_dev_daemon
test_start_runs_make_dev_daemon_with_uv_no_sync
test_start_prepares_runtime_wrappers_for_daemon_start
test_start_requires_openai_api_key_env
test_start_checks_config_and_dependencies_after_pull
test_external_data_root_must_live_outside_launcher_and_runtime
test_relative_memory_path_resolves_via_deer_flow_home
test_soul_and_agent_data_follow_deer_flow_home_contract
test_start_writes_session_manifest_to_external_data_root
test_stop_requires_matching_session_manifest

printf 'PASS: scripts/tests/test-wsl-launcher-runtime.sh\n'
