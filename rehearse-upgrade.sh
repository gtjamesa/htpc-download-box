#!/bin/bash
# Rehearse the Sonarr and Radarr upgrade (#18) on copies of their configs; see usage()
set -euo pipefail

usage() {
  cat <<'HELP'
Usage: rehearse-upgrade.sh start <archive>   migrate copies of the configs in a run-backup.sh archive
       rehearse-upgrade.sh report            wait for the migrations again, and repeat the report
       rehearse-upgrade.sh clean             delete the rehearsal, even if a migration is running

The images are the ones pinned in docker-compose.yml. The live containers and configs aren't used.
Download clients, indexers, import lists and Connect are disabled in the copies: don't enable them.
Run it as a user in the docker group, not with sudo.

Environment:
  BIND=127.0.0.1      address the UIs listen on. BIND=0.0.0.0 opens them to the LAN, but neither has a
                      login until you complete its first-run screen, and both show API keys.
  SONARR_PORT=18989
  RADARR_PORT=17878
  TIMEOUT=7200        seconds to wait for the migrations. They carry on after a timeout.
  WORK_PARENT=/var/tmp  where the copies go
HELP
}

SCRIPT=$(realpath "$0")
REPO=$(dirname "$SCRIPT")
BIND="${BIND:-127.0.0.1}"
TIMEOUT="${TIMEOUT:-7200}"
WORK_PARENT="${WORK_PARENT:-/var/tmp}"
NAME=htpc-rehearsal # also the label; its value is the work directory
MARKER=.htpc-rehearsal
APPS=(sonarr radarr)
declare -A HOST_PORT=([sonarr]="${SONARR_PORT:-18989}" [radarr]="${RADARR_PORT:-17878}")
declare -A APP_PORT=([sonarr]=8989 [radarr]=7878)
declare -A MIN_MAJOR=([sonarr]=4 [radarr]=5)
# Columns that must exist; switches() finds the rest
COMMON_SWITCHES='DownloadClients.Enable Indexers.EnableRss Indexers.EnableAutomaticSearch
  Indexers.EnableInteractiveSearch Notifications.OnGrab Notifications.OnDownload
  Notifications.OnUpgrade Notifications.OnHealthIssue Notifications.OnApplicationUpdate'
declare -A SWITCHES=(
  [sonarr]="$COMMON_SWITCHES ImportLists.EnableAutomaticAdd"
  [radarr]="$COMMON_SWITCHES ImportLists.Enabled ImportLists.EnableAuto"
)

dir=
network=
started=
declare -A image version problem

log() { echo "$*" >&2; }
die() { log "ERROR: $*"; exit 1; }

on_exit() {
  local status=$?
  trap - EXIT
  trap '' HUP INT PIPE TERM
  set +e
  if [[ $started ]]; then
    still_running
  elif [[ $dir ]]; then
    [[ $network ]] && docker network rm "$NAME" >/dev/null
    rm -rf -- "$dir"
  fi
  exit "$status"
}

still_running() {
  log "The containers were left alone: a restart during a migration breaks the database."
  log "  Watch:   docker logs -f $NAME-sonarr   (or $NAME-radarr)"
  log "  Report:  $SCRIPT report"
  log "  Delete:  $SCRIPT clean"
}

sql() { sqlite3 -init /dev/null -batch -bail -cmd '.timeout 10000' "$@"; }
xml() { sed -nE "s|.*<$2>([^<]*)</$2>.*|\1|p" "$dir/$1/config.xml" | head -n 1; }
migration() { sql -readonly "$dir/$1/$1.db" 'SELECT max(Version) FROM VersionInfo'; }
integrity() { sql -readonly "$dir/$1/$1.db" 'PRAGMA integrity_check' 2>&1 | head -n 5; }

# Every on/off column of everything that contacts other services, as Table.Column
switches() {
  sql -readonly "$dir/$1/$1.db" "
    SELECT m.name || '.' || c.name FROM sqlite_master m, pragma_table_info(m.name) c
    WHERE m.type = 'table' AND (c.name GLOB 'Enable*' OR (m.name = 'Notifications' AND c.name GLOB 'On[A-Z]*'))
      AND m.name IN ('DownloadClients', 'Indexers', 'ImportLists', 'Notifications')"
}

# Fails if anything is on, or a switch is missing
all_off() {
  local app=$1 found switch on
  found=$(switches "$app") || return 1
  for switch in ${SWITCHES[$app]}; do
    grep -qxF "$switch" <<<"$found" || { log "$app: there is no $switch column"; return 1; }
  done
  for switch in $found; do
    on=$(sql -readonly "$dir/$app/$app.db" \
      "SELECT count(*) FROM \"${switch%.*}\" WHERE ifnull(\"${switch#*.}\", 0) <> 0") || return 1
    [[ $on == 0 ]] || { log "$app: $switch is still on"; return 1; }
  done
}

disable_all() {
  local app=$1 found switch statements='BEGIN;'
  found=$(switches "$app") || return 1
  for switch in $found; do
    statements+="UPDATE \"${switch%.*}\" SET \"${switch#*.}\" = 0;"
  done
  sql "$dir/$app/$app.db" "$statements COMMIT;" && all_off "$app"
}

read_pins() {
  local app tag
  for app in "${APPS[@]}"; do
    image[$app]=$(sed -nE "s|^ +image: *[\"']?([a-z./]*linuxserver/$app:[^\"' ]+).*|\1|p" "$REPO/docker-compose.yml")
    tag=${image[$app]##*:}
    [[ $tag =~ ^([0-9]+)\.[0-9.]+(-ls[0-9]+)?$ ]] ||
      die "docker-compose.yml needs one linuxserver/$app image with a version tag, found: ${image[$app]:-none}"
    [[ ${BASH_REMATCH[1]} -ge ${MIN_MAJOR[$app]} ]] ||
      die "docker-compose.yml still has the old ${image[$app]}: rehearse from a checkout with the new pins"
  done
}

prepare_copies() {
  local archive=$1 app db result parent root=
  parent=$(realpath -- "$WORK_PARENT")
  [[ ! -r $REPO/.env ]] || root=$(sed -nE "s/^ROOT=[\"']?([^\"']*)[\"']?\$/\1/p" "$REPO/.env" | tail -n 1)
  for db in "$REPO" ${root:+"$(realpath -m -- "$root")"}; do
    [[ $parent/ != "$db"/* ]] || die "WORK_PARENT can't be inside $db"
  done
  umask 077
  dir=$(mktemp -d "$parent/$NAME.XXXXXX")
  echo "$dir" >"$dir/$MARKER"

  log "Extracting the Sonarr and Radarr configs to $dir"
  # Old logs would be mistaken for this run's
  tar -xzf "$archive" -C "$dir" --strip-components=1 --no-same-owner --no-same-permissions \
    --anchored --exclude='config/*/logs' --exclude='config/*/Backups' config/sonarr config/radarr ||
    die "could not extract config/sonarr and config/radarr from $archive"
  # A link could lead to the live files
  find "$dir" -type l -printf 'Skipping symlink %P\n' -delete >&2
  chmod -R u+rwX,go-rwx "$dir"

  for app in "${APPS[@]}"; do
    db="$dir/$app/$app.db"
    [[ -f $db && -f $dir/$app/config.xml ]] || die "the archive has no $app.db or config.xml for $app"
    [[ ! $(xml "$app" PostgresHost) ]] || die "$app uses Postgres, so a copy would migrate the live database"
    result=$(integrity "$app") || true
    [[ $result == ok ]] || die "$app.db is corrupt; try sqlite3's .recover (docs/sonarr-radarr-upgrade.md): $result"
    migration "$app" >"$dir/$app.old" || die "can't read the migration number in $app.db"
    disable_all "$app" || die "could not disable everything in $app.db that contacts other services"
    log "$app: integrity ok, migration $(<"$dir/$app.old"); download clients, indexers, import lists and Connect are off"
  done
}

start() {
  local archive=$1 app
  [[ -f $archive && -r $archive ]] || die "$archive is missing, or only root can read it. If so, make a copy:
  sudo install -m 600 -o $(id -un) '$archive' /var/tmp/rehearsal.tar.gz"
  read_pins
  for app in "${APPS[@]}"; do
    ! docker container inspect "$NAME-$app" >/dev/null 2>&1 ||
      die "container $NAME-$app already exists: run '$SCRIPT clean' to delete the last rehearsal"
  done
  ! docker network inspect "$NAME" >/dev/null 2>&1 ||
    die "network $NAME already exists: run '$SCRIPT clean' to delete the last rehearsal"
  for app in "${APPS[@]}"; do
    docker image inspect "${image[$app]}" >/dev/null 2>&1 || docker pull "${image[$app]}" >&2
  done
  prepare_copies "$archive"

  docker network create --label "$NAME=$dir" "$NAME" >/dev/null
  network=1
  started=1
  for app in "${APPS[@]}"; do
    log "Starting ${image[$app]}"
    # PUID is whoever runs this, so that they can read and delete the copies. Z is for SELinux.
    docker run -d --name "$NAME-$app" --label "$NAME=$dir" --network "$NAME" \
      -e PUID="$(id -u)" -e PGID="$(id -g)" -p "$BIND:${HOST_PORT[$app]}:${APP_PORT[$app]}" \
      -v "$dir/$app:/config:Z" "${image[$app]}" >/dev/null ||
      die "$NAME-$app did not start. Is port ${HOST_PORT[$app]} free? Run '$SCRIPT clean' before another try"
  done
}

address() { docker port "$NAME-$1" "${APP_PORT[$1]}/tcp" | head -n 1 | sed 's/^0\.0\.0\.0:/127.0.0.1:/'; }
url() { local base; base=$(xml "$1" UrlBase); base=${base#/}; echo "http://$(address "$1")/${base:+${base%/}/}"; }
log_lines() { docker logs "$NAME-$1" 2>&1 | grep -E "$2" || true; }

# True once the app has finished or failed. It answers its API only after migrating.
settled() {
  local app=$1 want status
  if [[ $(docker inspect -f '{{.State.Running}}' "$NAME-$app") != true ]]; then
    problem[$app]="the container stopped"
  elif status=$(curl -fs --noproxy '*' -m 10 -K - "$(url "$app")api/v3/system/status" <<<"header = \"X-Api-Key: $(xml "$app" ApiKey)\""); then
    [[ $status =~ \"version\":\ *\"([0-9.]+)\" ]] || return 1
    version[$app]=${BASH_REMATCH[1]}
    want=$(docker inspect -f '{{.Config.Image}}' "$NAME-$app")
    want=${want##*:} want=${want%%-*}
    [[ ${version[$app]}. == "$want".* ]] || problem[$app]="running ${version[$app]}, expected $want"
  # Checked second: once the app is up, a rejected API request is also logged as Fatal
  elif [[ $(log_lines "$app" '\[Fatal\]') ]]; then
    problem[$app]="fatal error"
  else
    return 1
  fi
}

# Only for an app that is up: reading the database could lock out a migration
check_migrated() {
  local app=$1 old new result
  old=$(<"$dir/$app.old")
  new=$(migration "$app") || new=unknown
  result=$(integrity "$app") || true
  echo "  version    ${version[$app]}"
  echo "  migration  $old -> $new"
  echo "  integrity  $result"
  [[ $new =~ ^[0-9]+$ && $new -gt $old ]] || problem[$app]="the migration number did not go up"
  [[ $result == ok ]] || problem[$app]="the migrated database is corrupt"
  if ! all_off "$app"; then
    docker stop "$NAME-$app" >/dev/null || true
    problem[$app]="something that contacts other services is on after the migration; container stopped"
  fi
}

report() {
  local app errors deadline=$((SECONDS + TIMEOUT)) next_note=0 failed=
  local -a pending=("${APPS[@]}") waiting
  started=1
  log "Waiting up to ${TIMEOUT}s for the migrations"
  while :; do
    waiting=()
    for app in "${pending[@]}"; do settled "$app" || waiting+=("$app"); done
    pending=("${waiting[@]}")
    [[ ${#pending[@]} -gt 0 && $SECONDS -lt $deadline ]] || break
    if [[ $SECONDS -ge $next_note ]]; then
      for app in "${pending[@]}"; do log "  $app: $(log_lines "$app" 'igrating' | tail -n 1 | cut -c1-120)"; done
      next_note=$((SECONDS + 30))
    fi
    sleep 3
  done
  for app in "${pending[@]}"; do problem[$app]="not finished after ${TIMEOUT}s"; done

  for app in "${APPS[@]}"; do
    echo "$app"
    [[ ${problem[$app]:-} ]] || check_migrated "$app"
    # Long hex strings are API keys
    errors=$(log_lines "$app" '\[(Error|Fatal)\]' | sed -E 's/(api_?key|token|passkey)=[^& ]+/\1=***/Ig; s/\b[0-9a-f]{32}\b/***/Ig')
    echo "  log errors $(grep -c . <<<"$errors" || true)"
    [[ ! $errors ]] || head -n 20 <<<"$errors" | cut -c1-300 | sed 's/^/    | /'
    if [[ ${problem[$app]:-} ]]; then
      echo "  FAILED: ${problem[$app]}"
      failed=1
    else
      echo "  OK: $(url "$app")"
    fi
  done
  if [[ ${#pending[@]} -eq 0 ]]; then
    started=
    dir=
    echo "Full logs: docker logs $NAME-<app>. When you are done: $SCRIPT clean"
  fi
  [[ ! $failed ]]
}

# The work directories of every rehearsal container and network
work_dirs() {
  {
    docker ps -aq --filter "label=$NAME" | xargs -r docker inspect -f "{{index .Config.Labels \"$NAME\"}}"
    docker network ls -q --filter "label=$NAME" | xargs -r docker network inspect -f "{{index .Labels \"$NAME\"}}"
  } | sort -u
}

clean() {
  local found work
  found=$(work_dirs)
  [[ $found ]] || { log "Nothing to clean up"; return; }
  while IFS= read -r work; do
    [[ -e $work || -L $work ]] || continue
    [[ ${work##*/} == "$NAME".?????? && -d $work && ! -L $work && $(cat -- "$work/$MARKER" 2>/dev/null) == "$work" ]] ||
      die "$work doesn't look like this script's work directory, so nothing was deleted"
  done <<<"$found"
  docker ps -aq --filter "label=$NAME" | xargs -r docker rm -fv >/dev/null
  while IFS= read -r work; do rm -rf --one-file-system -- "$work"; done <<<"$found"
  # Last, because its label is how a failed clean finds the directory again
  docker network ls -q --filter "label=$NAME" | xargs -r docker network rm >/dev/null
  log "Removed the rehearsal containers, network and $found"
}

case "${1:-}:$#" in
  start:2 | report:1 | clean:1) ;;
  -h:1 | --help:1) usage; exit ;;
  *) usage >&2; exit 2 ;;
esac
[[ $TIMEOUT =~ ^[0-9]+$ ]] || die "TIMEOUT must be a number of seconds"
for tool in docker curl sqlite3; do
  command -v "$tool" >/dev/null || die "$tool is not installed (on Debian or Ubuntu: sudo apt install $tool)"
done
docker version >/dev/null || die "can't reach Docker: is $(id -un) in the docker group?"

trap on_exit EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 141' PIPE
trap 'exit 143' TERM

case "$1" in
  start)
    start "$2"
    report
    ;;
  report)
    started=1 # before dir is set, or an interrupt would delete it
    dir=$(work_dirs)
    [[ -f $dir/$MARKER ]] || { started='' dir=''; die "there is no rehearsal to report on"; }
    report
    ;;
  clean) clean ;;
esac
