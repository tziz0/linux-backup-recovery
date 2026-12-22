#!/usr/bin/env bash
# Sourced by every script; most of the variables below are used there.
# shellcheck disable=SC2034

# readlink -f: the commands are also reached through /usr/local/bin symlinks.
# CODE_DIR holds the scripts and kit.conf. KIT_DIR holds the repository, the
# password, the lists under config/, logs and state. They are the same directory
# when a command runs from the kit. bin/install-timer also deploys a root-owned
# copy of the code (root's timer must not run files the user account can
# rewrite); that copy names the kit in .kit-location.
CODE_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")/.." && pwd -P)"
KIT_DIR="$CODE_DIR"
if [[ -f "$CODE_DIR/.kit-location" ]]; then
  KIT_DIR="$(<"$CODE_DIR/.kit-location")"
  [[ "$KIT_DIR" == /* ]] || {
    printf 'error: %s contains an invalid kit path: %s\n' "$CODE_DIR/.kit-location" "$KIT_DIR" >&2; exit 1; }
fi
KIT_CONF="$CODE_DIR/config/kit.conf"
# shellcheck source=../config/kit.conf
source "$KIT_CONF"
REPO_DIR="$KIT_DIR/restic-repo"
PASS_FILE="${RESTIC_PASSWORD_FILE:-$KIT_DIR/restic-password.txt}"
LOG_DIR="$KIT_DIR/logs"
MANIFEST_DIR="$KIT_DIR/manifests"
RESTIC_CACHE_DIR="$KIT_DIR/restic-cache"
EXCLUDES="$KIT_DIR/config/excludes.txt"
BACKUP_PATHS="$KIT_DIR/config/backup-paths.txt"
SYSTEM_PATHS="$KIT_DIR/config/system-paths.txt"
HW_RULES="$KIT_DIR/config/hardware-rules.txt"
COVERAGE="$KIT_DIR/config/coverage.txt"
# Per-run generated lists. Excluded from backups.
RUN_DIR="$KIT_DIR/.run"

msg() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
# Config file lines without comments and blank lines.
conf_lines() { sed '/^[[:space:]]*#/d;/^[[:space:]]*$/d' "$1"; }
warn() { printf 'warning: %s\n' "$*" >&2; }

real_user() {
  # systemd oneshot has no SUDO_USER. Prefer an explicit SUDO_USER, then the
  # kit directory owner, then the process user.
  if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]]; then
    printf '%s\n' "$SUDO_USER"
    return 0
  fi
  if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    local owner
    owner="$(stat -c %U "$KIT_DIR" 2>/dev/null || true)"
    if [[ -n "$owner" && "$owner" != root ]]; then
      printf '%s\n' "$owner"
      return 0
    fi
  fi
  printf '%s\n' "${USER:-$(id -un)}"
}
real_group() { id -gn "$(real_user)" 2>/dev/null || id -gn; }

as_root() {
  if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    "$@"
  else
    sudo -E "$@"
  fi
}

rerun_as_root() {
  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    exec sudo -E bash "$0" "$@"
  fi
}

ensure_arch_packages() {
  local missing=() pkg
  for pkg in "$@"; do
    command -v "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
  done
  ((${#missing[@]} == 0)) && return 0

  command -v pacman >/dev/null 2>&1 || die "missing required commands: ${missing[*]} and pacman is unavailable"
  msg "installing missing tools: ${missing[*]}"
  if ! as_root pacman -S --needed --noconfirm "${missing[@]}"; then
    # -Syu, never bare -Sy: a partial database refresh followed by -S is the
    # classic Arch partial-upgrade trap.
    msg "retrying with a full database sync and upgrade"
    as_root pacman -Syu --needed --noconfirm "${missing[@]}"
  fi
}

ensure_restic_stack() {
  ensure_arch_packages restic rsync jq
  command -v restic >/dev/null 2>&1 || die "restic install failed"
  command -v rsync >/dev/null 2>&1 || die "rsync install failed"
  command -v jq >/dev/null 2>&1 || die "jq install failed"
}

ensure_password_file() {
  umask 077
  mkdir -p "$KIT_DIR" "$LOG_DIR" "$MANIFEST_DIR"
  if [[ ! -f "$PASS_FILE" ]]; then
    if command -v openssl >/dev/null 2>&1; then
      openssl rand -base64 48 >"$PASS_FILE"
    else
      LC_ALL=C tr -dc 'A-Za-z0-9_@%+=:,.-' </dev/urandom | head -c 64 >"$PASS_FILE"
      printf '\n' >>"$PASS_FILE"
    fi
    chmod 600 "$PASS_FILE"
    msg "created restic password file: $PASS_FILE"
  fi
}

restic_env() {
  RESTIC_REPOSITORY="$REPO_DIR" RESTIC_PASSWORD_FILE="$PASS_FILE" RESTIC_CACHE_DIR="$RESTIC_CACHE_DIR" restic "$@"
}

ensure_repo() {
  ensure_restic_stack
  [[ -d "$REPO_DIR" ]] || die "missing restic repository: $REPO_DIR"
  [[ -f "$PASS_FILE" ]] || die "missing restic password file: $PASS_FILE"
  restic_env snapshots >/dev/null
}

init_repo_if_needed() {
  ensure_restic_stack
  ensure_password_file
  export RESTIC_REPOSITORY="$REPO_DIR"
  export RESTIC_PASSWORD_FILE="$PASS_FILE"
  export RESTIC_CACHE_DIR="$RESTIC_CACHE_DIR"
  if [[ ! -f "$REPO_DIR/config" ]]; then
    # A kit that has backed up before but lost its repository (copied without
    # restic-repo/, wrong mount) must not silently start a new, empty history.
    if [[ "${ALLOW_INIT:-0}" != 1 ]] && grep -qP '\tbackup\tok\t' "$HISTORY_FILE" 2>/dev/null; then
      die "no repository at $REPO_DIR, but this kit has backed up before; restore restic-repo/ or rerun with --init to start a new repository"
    fi
    msg "initializing restic repository"
    restic init
  elif ! restic snapshots >/dev/null; then
    die "existing restic repository is inaccessible or unhealthy; refusing to initialize over it"
  fi
}

STATE_DIR="$KIT_DIR/state"
# history.tsv lives in state/, not logs/: logs/ is excluded from the backup,
# and the run history is worth carrying to a restored machine.
HISTORY_FILE="$STATE_DIR/history.tsv"

# Timestamp of the last successful run of a named periodic task, or 0.
state_age_days() {
  local key="$1" stamp now
  [[ -f "$STATE_DIR/$key" ]] || { printf '99999\n'; return 0; }
  stamp="$(cat "$STATE_DIR/$key" 2>/dev/null || echo 0)"
  [[ "$stamp" =~ ^[0-9]+$ ]] || { printf '99999\n'; return 0; }
  now="$(date +%s)"
  printf '%s\n' $(( (now - stamp) / 86400 ))
}

state_mark() {
  mkdir -p "$STATE_DIR"
  date +%s >"$STATE_DIR/$1"
}

# Desktop notification delivered to the logged-in user, from a root context.
# gdbus talks to the user's session bus directly, so notify-send is not needed.
# urgency is 0=low, 1=normal, 2=critical.
notify_user() {
  local urgency="$1" title="$2" body="$3" user uid
  user="$(real_user)"
  uid="$(id -u "$user" 2>/dev/null)" || return 0
  [[ -S "/run/user/$uid/bus" ]] || return 0
  command -v gdbus >/dev/null 2>&1 || return 0
  sudo -u "$user" env \
    XDG_RUNTIME_DIR="/run/user/$uid" \
    DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
    gdbus call --session \
      --dest org.freedesktop.Notifications \
      --object-path /org/freedesktop/Notifications \
      --method org.freedesktop.Notifications.Notify \
      "linux-backup" 0 "" "$title" "$body" "[]" \
      "{'urgency': <byte $urgency>}" 8000 >/dev/null 2>&1 || true
}

# One tab-separated result row per run: when, what, status, detail.
append_history() {
  mkdir -p "$STATE_DIR"
  [[ -f "$HISTORY_FILE" ]] || printf 'timestamp\tevent\tstatus\tdetail\n' >"$HISTORY_FILE"
  printf '%s\t%s\t%s\t%s\n' "$(date -Is)" "$1" "$2" "${3:-}" >>"$HISTORY_FILE"
}
