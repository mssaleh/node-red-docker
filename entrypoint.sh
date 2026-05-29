#!/bin/bash
set -euo pipefail

log_info() {
  echo "[INFO] $1"
}

log_warning() {
  echo "[WARNING] $1" >&2
}

log_error() {
  echo "[ERROR] $1" >&2
}

read_secret_file() {
  local var_name="$1"
  local file_var_name="${var_name}_FILE"
  local file_path="${!file_var_name:-}"

  if [ -z "$file_path" ]; then
    return
  fi

  if [ -n "${!var_name:-}" ]; then
    log_error "Both $var_name and $file_var_name are set. Set only one."
    exit 1
  fi

  if [ ! -r "$file_path" ]; then
    log_error "$file_var_name points to an unreadable file: $file_path"
    exit 1
  fi

  export "$var_name=$(<"$file_path")"
}

load_secret_files() {
  read_secret_file "NODE_RED_CREDENTIAL_SECRET"
  read_secret_file "NODE_RED_ADMIN_PASSWORD"
  read_secret_file "NODE_RED_ADMIN_HASHED_PASSWORD"
  read_secret_file "NODE_RED_HTTP_PASSWORD"
  read_secret_file "NODE_RED_HTTP_HASHED_PASSWORD"
}

is_bcrypt_hash() {
  [[ "$1" =~ ^\$2[abxy]\$[0-9]{2}\$[./A-Za-z0-9]{53}$ ]]
}

is_projects_enabled() {
  case "${NODE_RED_ENABLE_PROJECTS:-true}" in
    0|false|False|FALSE|no|No|NO|off|Off|OFF) return 1 ;;
    *) return 0 ;;
  esac
}

validate_bcrypt_rounds() {
  if [[ ! "$NODE_RED_BCRYPT_ROUNDS" =~ ^[0-9]+$ ]]; then
    log_error "NODE_RED_BCRYPT_ROUNDS must be a number."
    exit 1
  fi

  if [ "$NODE_RED_BCRYPT_ROUNDS" -lt 8 ] || [ "$NODE_RED_BCRYPT_ROUNDS" -gt 14 ]; then
    log_error "NODE_RED_BCRYPT_ROUNDS must be between 8 and 14."
    exit 1
  fi
}

hash_password() {
  node -e 'const bcrypt = require("bcryptjs"); console.log(bcrypt.hashSync(process.argv[1], Number(process.argv[2])));' "$1" "$NODE_RED_BCRYPT_ROUNDS"
}

prepare_password_hash() {
  local label="$1"
  local password_var="$2"
  local hash_var="$3"
  local password="${!password_var:-}"
  local existing_hash="${!hash_var:-}"

  if [ -n "$existing_hash" ]; then
    if ! is_bcrypt_hash "$existing_hash"; then
      log_error "$hash_var must contain a bcrypt hash."
      exit 1
    fi
    export "$hash_var=$existing_hash"
    return
  fi

  if [ -z "$password" ]; then
    return
  fi

  if is_bcrypt_hash "$password"; then
    log_info "$label password was provided as a bcrypt hash."
    export "$hash_var=$password"
    return
  fi

  if [ ${#password} -lt 12 ]; then
    log_warning "$label password is less than 12 characters."
  fi

  log_info "Generating bcrypt hash for $label password..."
  export "$hash_var=$(hash_password "$password" || {
    log_error "Failed to hash $label password. Is bcryptjs installed?";
    exit 1;
  })"
}

validate_config() {
  if [ -z "${NODE_RED_CREDENTIAL_SECRET:-}" ]; then
    log_error "Missing required environment variable: NODE_RED_CREDENTIAL_SECRET"
    exit 1
  elif [ ${#NODE_RED_CREDENTIAL_SECRET} -lt 16 ]; then
    log_warning "NODE_RED_CREDENTIAL_SECRET is less than 16 characters."
  fi

  if [ -z "${NODE_RED_ADMIN_USERNAME:-}" ]; then
    log_info "NODE_RED_ADMIN_USERNAME not set, will use default: 'admin'"
  fi

  if [ -z "${NODE_RED_ADMIN_PASSWORD:-}" ] && [ -z "${NODE_RED_ADMIN_HASHED_PASSWORD:-}" ]; then
    log_error "Set NODE_RED_ADMIN_PASSWORD or NODE_RED_ADMIN_HASHED_PASSWORD."
    exit 1
  fi

  if [ -n "${NODE_RED_HTTP_USERNAME:-}" ] || [ -n "${NODE_RED_HTTP_PASSWORD:-}" ] || [ -n "${NODE_RED_HTTP_HASHED_PASSWORD:-}" ]; then
    export NODE_RED_HTTP_USERNAME="${NODE_RED_HTTP_USERNAME:-http}"
    if [ -z "${NODE_RED_HTTP_PASSWORD:-}" ] && [ -z "${NODE_RED_HTTP_HASHED_PASSWORD:-}" ]; then
      log_error "Set NODE_RED_HTTP_PASSWORD or NODE_RED_HTTP_HASHED_PASSWORD when enabling HTTP node auth."
      exit 1
    fi
  fi

  if is_projects_enabled; then
    for command in git ssh-keygen; do
      if ! command -v "$command" >/dev/null 2>&1; then
        log_error "Node-RED projects require '$command' to be installed in the image."
        exit 1
      fi
    done
  fi

  node -e 'require("bcryptjs")' >/dev/null
}

log_info "Validating environment configuration..."
export NODE_RED_BCRYPT_ROUNDS="${NODE_RED_BCRYPT_ROUNDS:-10}"
load_secret_files
validate_bcrypt_rounds
validate_config

prepare_password_hash "admin" "NODE_RED_ADMIN_PASSWORD" "NODE_RED_ADMIN_HASHED_PASSWORD"
prepare_password_hash "HTTP node" "NODE_RED_HTTP_PASSWORD" "NODE_RED_HTTP_HASHED_PASSWORD"

for dir in "/data" "/data/node_modules"; do
  if [ -d "$dir" ] && [ ! -w "$dir" ]; then
    log_error "Directory $dir exists but is not writable. Please check permissions."
    exit 1
  fi
done

if ! command -v node-red >/dev/null 2>&1; then
  log_error "Node-RED executable not found. Please check the installation."
  exit 1
fi

log_info "All validation checks passed. Starting Node-RED..."
exec "$@"
