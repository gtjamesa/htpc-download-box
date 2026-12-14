#!/bin/bash
# Back up ${ROOT}/config and .env to the NAS, by hand or from systemd/htpc-backup.timer
set -euo pipefail

SCRIPT=$(realpath "$0")
# Some config files are owned by root
[[ $(id -u) -eq 0 ]] || exec sudo -- "$SCRIPT" "$@"
cd "$(dirname "$SCRIPT")"

NAS_MOUNT="${NAS_MOUNT:-/mnt/synology-backups}"
BACKUP_DIR="$NAS_MOUNT/HtpcDownloadBox"
STAGING_PARENT="${STAGING_PARENT:-/var/tmp}"
KEEP_DAILY=7
KEEP_WEEKLY=4
# Contents only: Firefox rebuilds these, and cache2 alone can exceed 1 GB
EXCLUDES=(
  'config/firefox/log/*'
  'config/firefox/profile/cache2/*'
  'config/firefox/profile/startupCache/*'
  'config/firefox/profile/thumbnails/*'
  'config/firefox/xdg/cache/*'
)

# Time in the name so several backups a day don't overwrite each other
NAME="$(date +"%F_%H%M%S").tar.gz"
NAME_PATTERN='^([0-9]{4}-[0-9]{2}-[0-9]{2})_[0-9]{6}\.tar\.gz$'
PARTIAL="$BACKUP_DIR/.$NAME.partial"

services=()
staging=
copying=
restart_needed=
stop_finished=

log() { echo "$*" >&2; }
die() { log "ERROR: $*"; exit 1; }

nas_mounted() {
  # Listing it triggers an automount; a lone autofs entry means the NAS didn't answer
  timeout 60 ls "$NAS_MOUNT" >/dev/null 2>&1 || return 1
  findmnt -rno FSTYPE --mountpoint "$NAS_MOUNT" | grep -qvx autofs
}

stop_services() {
  restart_needed=1
  docker-compose stop -t 60 "${services[@]}"
  stop_finished=1
}

start_services() {
  # Docker completes an interrupted stop in the background, which would undo the start
  [[ $stop_finished ]] || docker-compose stop -t 60 "${services[@]}" || true
  docker-compose start "${services[@]}" || return 1
  restart_needed=
}

cleanup() {
  local status=$?
  set +e
  trap '' HUP INT PIPE TERM
  trap - EXIT
  if [[ $restart_needed ]]; then
    log "Restarting containers: ${services[*]}"
    start_services || { log "ERROR: containers did not restart: ${services[*]}"; status=1; }
  fi
  [[ $staging ]] && rm -rf -- "$staging"
  [[ $copying ]] && rm -f -- "$PARTIAL"
  [[ $status -eq 0 ]] || log "Backup FAILED (exit $status)"
  exit "$status"
}

# Keeps every backup from the newest KEEP_DAILY days, and the newest from each of the
# newest KEEP_WEEKLY weeks. Counts days that have backups, so downtime doesn't expire any.
prune() {
  local file name day week days=0 weeks=0 last_day='' last_week='' keep
  local -a files=("$BACKUP_DIR"/*.tar.gz)
  for ((i = ${#files[@]} - 1; i >= 0; i--)); do
    file=${files[i]} name=${files[i]##*/} keep=
    [[ -f $file && $name =~ $NAME_PATTERN ]] || continue
    day=${BASH_REMATCH[1]}
    week=$(date -d "$day" +%G-%V 2>/dev/null) || continue
    [[ $day == "$last_day" ]] || { last_day=$day; days=$((days + 1)); }
    [[ $days -gt $KEEP_DAILY ]] || keep=1
    if [[ $week != "$last_week" ]]; then
      last_week=$week weeks=$((weeks + 1))
      [[ $weeks -gt $KEEP_WEEKLY ]] || keep=1
    fi
    [[ $keep || $name == "$NAME" ]] && continue
    log "Deleting old backup $name"
    rm -f -- "$file"
  done
}

exec 9<.
flock -n 9 || die "another backup is already running"

trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 141' PIPE
trap 'exit 143' TERM

[[ -f .env ]] || die ".env not found in $PWD"
ROOT=$(sed -nE "s/^ROOT=[\"']?([^\"']*)[\"']?\$/\1/p" .env | tail -n 1)
[[ $ROOT ]] || die "ROOT is not set in .env"
[[ -d $ROOT/config ]] || die "$ROOT/config is not a directory"
ROOT=$(realpath "$ROOT")
nas_mounted || die "$NAS_MOUNT is not mounted"
mkdir -p "$BACKUP_DIR"

staging=$(mktemp -d "$STAGING_PARENT/htpc-backup.XXXXXX")
archive="$staging/$NAME"

running=$(docker-compose ps --services --filter status=running)
restarting=$(docker-compose ps --services --filter status=restarting)
mapfile -t services < <(printf '%s\n' "$running" "$restarting" | sed '/^$/d' | sort -u)

if [[ ${#services[@]} -gt 0 ]]; then
  log "Stopping containers: ${services[*]}"
  stop_services
fi

log "Archiving $ROOT/config and .env"
# The trailing slash follows config if it's a symlink
tar --numeric-owner --anchored "${EXCLUDES[@]/#/--exclude=}" -czf "$archive" -C "$ROOT" config/ -C "$PWD" .env

if [[ $restart_needed ]]; then
  log "Starting containers: ${services[*]}"
  start_services
fi

tar -tzf "$archive" >/dev/null || die "the archive is unreadable"

log "Copying to $BACKUP_DIR"
nas_mounted || die "$NAS_MOUNT was unmounted during the backup"
copying=1
cp -- "$archive" "$PARTIAL"
sync -- "$PARTIAL"
cmp -- "$archive" "$PARTIAL" || die "the NAS copy doesn't match the archive"
mv -- "$PARTIAL" "$BACKUP_DIR/$NAME"
copying=
log "Backup written to $BACKUP_DIR/$NAME ($(du -h "$archive" | cut -f1))"

# Left behind if an earlier run was killed outright
rm -f -- "$BACKUP_DIR"/.????-??-??_??????.tar.gz.partial
prune
