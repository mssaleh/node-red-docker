#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGE="${IMAGE:-node-red-docker-entrypoint-e2e}"
RUN_ID="nrd-e2e-$(date +%s)-$$"
TMP_ROOT="$(mktemp -d -t node-red-entrypoint-e2e.XXXXXX)"
CONTAINERS=()
STARTED_CONTAINER=""

cleanup() {
  for container in "${CONTAINERS[@]}"; do
    docker stop "$container" >/dev/null 2>&1 || true
  done

  if [[ "$TMP_ROOT" == /tmp/node-red-entrypoint-e2e.* ]]; then
    rm -rf "$TMP_ROOT"
  fi
}

trap cleanup EXIT

log() {
  printf '\n==> %s\n' "$*"
}

pass() {
  printf 'ok - %s\n' "$*"
}

fail() {
  printf 'not ok - %s\n' "$*" >&2
  exit 1
}

assert_contains() {
  local file="$1"
  local expected="$2"

  if ! grep -Fq "$expected" "$file"; then
    printf 'Expected to find %q in %s\n' "$expected" "$file" >&2
    sed -n '1,220p' "$file" >&2
    exit 1
  fi
}

container_logs_file() {
  local container="$1"
  local file="$TMP_ROOT/$container.log"
  docker logs "$container" >"$file" 2>&1 || true
  printf '%s' "$file"
}

wait_for_log() {
  local container="$1"
  local pattern="$2"
  local file

  for _ in $(seq 1 60); do
    file="$(container_logs_file "$container")"
    if grep -Fq "$pattern" "$file"; then
      return 0
    fi

    if [ "$(docker inspect -f '{{.State.Running}}' "$container" 2>/dev/null || true)" != "true" ]; then
      sed -n '1,220p' "$file" >&2
      fail "container $container exited before log pattern appeared: $pattern"
    fi

    sleep 1
  done

  file="$(container_logs_file "$container")"
  sed -n '1,220p' "$file" >&2
  fail "timed out waiting for log pattern in $container: $pattern"
}

run_expect_fail() {
  local name="$1"
  shift
  local output="$TMP_ROOT/$name.log"

  set +e
  docker run --rm "$@" "$IMAGE" >"$output" 2>&1
  local status=$?
  set -e

  if [ "$status" -eq 0 ]; then
    sed -n '1,220p' "$output" >&2
    fail "$name unexpectedly succeeded"
  fi

  printf '%s' "$output"
}

start_node_red() {
  local suffix="$1"
  local data_dir="$2"
  shift 2

  local name="$RUN_ID-$suffix"
  mkdir -p "$data_dir"
  docker run --rm -d --name "$name" -v "$data_dir:/data" "$@" "$IMAGE" >/dev/null
  CONTAINERS+=("$name")
  wait_for_log "$name" "Started flows"
  STARTED_CONTAINER="$name"
}

stop_container() {
  local container="$1"
  docker stop "$container" >/dev/null
}

assert_admin_login() {
  local container="$1"
  local username="$2"
  local password="$3"

  docker exec "$container" node -e '
const [username, password] = process.argv.slice(1);

(async () => {
  const body = new URLSearchParams({
    client_id: "node-red-admin",
    grant_type: "password",
    scope: "*",
    username,
    password,
  });

  const response = await fetch("http://127.0.0.1:1880/auth/token", {
    method: "POST",
    headers: {"content-type": "application/x-www-form-urlencoded"},
    body,
  });

  if (!response.ok) {
    console.error(response.status, await response.text());
    process.exit(1);
  }

  const json = await response.json();
  if (!json.access_token) {
    console.error("missing access_token");
    process.exit(1);
  }
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
' "$username" "$password" >/dev/null
}

hash_password() {
  local password="$1"
  docker run --rm --entrypoint node "$IMAGE" -e \
    'console.log(require("bcryptjs").hashSync(process.argv[1], 10))' \
    "$password"
}

SECRET="0123456789abcdef0123456789abcdef"
ADMIN_PASSWORD="temporary-test-password"
HASHED_ADMIN_PASSWORD="prehashed-test-password"
FILE_ADMIN_PASSWORD="file-secret-test-password"
HTTP_PASSWORD="http-node-test-password"

log "Build image"
docker build -t "$IMAGE" "$ROOT_DIR" >/dev/null
pass "image builds"

log "Check base image tools and absence of bundled palette directory"
docker run --rm --entrypoint sh "$IMAGE" -lc \
  'test ! -d /usr/src/node-red/custom-nodes && command -v git && command -v ssh-keygen && node -e "require(\"bcryptjs\")"' \
  >/dev/null
pass "no custom palette bundle, git/ssh-keygen/bcryptjs available"

log "Validate failure cases"
missing_secret_log="$(run_expect_fail missing-secret)"
assert_contains "$missing_secret_log" "NODE_RED_CREDENTIAL_SECRET"
pass "missing credential secret fails"

missing_admin_log="$(run_expect_fail missing-admin -e NODE_RED_CREDENTIAL_SECRET="$SECRET")"
assert_contains "$missing_admin_log" "Set NODE_RED_ADMIN_PASSWORD or NODE_RED_ADMIN_HASHED_PASSWORD"
pass "missing admin password fails"

invalid_admin_hash_log="$(run_expect_fail invalid-admin-hash \
  -e NODE_RED_CREDENTIAL_SECRET="$SECRET" \
  -e NODE_RED_ADMIN_HASHED_PASSWORD="not-a-bcrypt-hash")"
assert_contains "$invalid_admin_hash_log" "NODE_RED_ADMIN_HASHED_PASSWORD must contain a bcrypt hash"
pass "invalid admin hash fails"

invalid_http_hash_log="$(run_expect_fail invalid-http-hash \
  -e NODE_RED_CREDENTIAL_SECRET="$SECRET" \
  -e NODE_RED_ADMIN_PASSWORD="$ADMIN_PASSWORD" \
  -e NODE_RED_HTTP_HASHED_PASSWORD="not-a-bcrypt-hash")"
assert_contains "$invalid_http_hash_log" "NODE_RED_HTTP_HASHED_PASSWORD must contain a bcrypt hash"
pass "invalid HTTP node hash fails"

log "Start with plaintext admin password and projects default enabled"
plain_data="$TMP_ROOT/plain-data"
start_node_red plain "$plain_data" \
  -e NODE_RED_CREDENTIAL_SECRET="$SECRET" \
  -e NODE_RED_ADMIN_PASSWORD="$ADMIN_PASSWORD"
plain_container="$STARTED_CONTAINER"
plain_log="$(container_logs_file "$plain_container")"
assert_contains "$plain_log" "Projects directory: /data/projects"
assert_admin_login "$plain_container" admin "$ADMIN_PASSWORD"
docker exec "$plain_container" sh -lc 'printf persistent >/data/e2e-persist.txt'
pass "plaintext password hashes, login works, projects are enabled by default"

log "Verify /data persists across container replacement"
stop_container "$plain_container"
start_node_red plain-restart "$plain_data" \
  -e NODE_RED_CREDENTIAL_SECRET="$SECRET" \
  -e NODE_RED_ADMIN_PASSWORD="$ADMIN_PASSWORD"
plain_container_restarted="$STARTED_CONTAINER"
docker exec "$plain_container_restarted" sh -lc 'test "$(cat /data/e2e-persist.txt)" = persistent'
pass "persistent /data survives restart/replacement"

log "Start with pre-hashed admin password"
admin_hash="$(hash_password "$HASHED_ADMIN_PASSWORD")"
start_node_red hashed "$TMP_ROOT/hashed-data" \
  -e NODE_RED_CREDENTIAL_SECRET="$SECRET" \
  -e NODE_RED_ADMIN_HASHED_PASSWORD="$admin_hash"
hashed_container="$STARTED_CONTAINER"
assert_admin_login "$hashed_container" admin "$HASHED_ADMIN_PASSWORD"
pass "pre-hashed admin password works"

log "Start with _FILE secrets"
printf '%s' "$SECRET" >"$TMP_ROOT/credential-secret"
printf '%s' "$FILE_ADMIN_PASSWORD" >"$TMP_ROOT/admin-password"
start_node_red file "$TMP_ROOT/file-data" \
  -e NODE_RED_CREDENTIAL_SECRET_FILE=/run/secrets/credential-secret \
  -e NODE_RED_ADMIN_PASSWORD_FILE=/run/secrets/admin-password \
  -v "$TMP_ROOT/credential-secret:/run/secrets/credential-secret:ro" \
  -v "$TMP_ROOT/admin-password:/run/secrets/admin-password:ro"
file_container="$STARTED_CONTAINER"
assert_admin_login "$file_container" admin "$FILE_ADMIN_PASSWORD"
pass "_FILE secrets work"

log "Start with projects explicitly disabled"
start_node_red projects-off "$TMP_ROOT/projects-off-data" \
  -e NODE_RED_CREDENTIAL_SECRET="$SECRET" \
  -e NODE_RED_ADMIN_PASSWORD="$ADMIN_PASSWORD" \
  -e NODE_RED_ENABLE_PROJECTS=false
disabled_container="$STARTED_CONTAINER"
disabled_log="$(container_logs_file "$disabled_container")"
assert_contains "$disabled_log" "Projects disabled : editorTheme.projects.enabled=false"
pass "projects can be disabled by environment"

log "Start with HTTP node auth plaintext password"
start_node_red http-auth "$TMP_ROOT/http-auth-data" \
  -e NODE_RED_CREDENTIAL_SECRET="$SECRET" \
  -e NODE_RED_ADMIN_PASSWORD="$ADMIN_PASSWORD" \
  -e NODE_RED_HTTP_USERNAME=http \
  -e NODE_RED_HTTP_PASSWORD="$HTTP_PASSWORD"
http_container="$STARTED_CONTAINER"
assert_admin_login "$http_container" admin "$ADMIN_PASSWORD"
pass "HTTP node auth password path starts cleanly"

log "Direct settings checks"
docker run --rm --entrypoint node "$IMAGE" -e \
  'const settings = require("/usr/src/node-red/config/settings"); if (!settings.editorTheme.projects.enabled) process.exit(1); if (settings.httpNodeAuth) process.exit(1);'
docker run --rm -e NODE_RED_ENABLE_PROJECTS=false --entrypoint node "$IMAGE" -e \
  'const settings = require("/usr/src/node-red/config/settings"); if (settings.editorTheme.projects.enabled) process.exit(1);'
pass "settings default projects on, opt-out off, HTTP node auth absent unless configured"

log "All entrypoint E2E checks passed"
