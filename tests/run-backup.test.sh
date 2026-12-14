#!/bin/bash
# Runs run-backup.sh in scratch directories with Docker, sudo and the NAS mount stubbed.
# Usage: tests/run-backup.test.sh
set -uo pipefail

SCRIPT="$(dirname "$(realpath "$0")")/../run-backup.sh"
failures=0

setup() {
  T=$(mktemp -d)
  mkdir -p "$T/repo" "$T/root/config/sonarr" "$T/nas/HtpcDownloadBox" "$T/staging" "$T/bin" "$T/up"
  cp "$SCRIPT" "$T/repo/"
  echo "ROOT=$T/root" >"$T/repo/.env"
  echo data >"$T/root/config/sonarr/sonarr.db"
  touch "$T/up/vpn" "$T/up/sonarr" # bazarr is defined but already stopped
  # Running services are files in $T/up
  cat >"$T/bin/docker-compose" <<STUB
#!/bin/bash
echo "\$*" >>"$T/calls"
case "\$1" in
  ps) [[ "\$*" == *status=running* ]] && ls "$T/up"; exit 0 ;;
  stop) shift 3; for s; do rm -f "$T/up/\$s"; done; [[ ! -e "$T/fail-stop" ]] ;;
  start) shift; for s; do touch "$T/up/\$s"; done ;;
esac
STUB
  printf '#!/bin/bash\necho 0\n' >"$T/bin/id"
  printf '#!/bin/bash\necho cifs\n' >"$T/bin/findmnt"
  chmod +x "$T/bin/"*
}

# Replaces a command with a stub body; the real one is at $REAL
stub() {
  printf '#!/bin/bash\nREAL=%s\n%s\n' "$(command -v "$1")" "$2" >"$T/bin/$1"
  chmod +x "$T/bin/$1"
}

run() { (cd / && PATH="$T/bin:$PATH" NAS_MOUNT="$T/nas" STAGING_PARENT="$T/staging" "$T/repo/run-backup.sh" >"$T/log" 2>&1); }

old() { for name; do echo old >"$T/nas/HtpcDownloadBox/$name"; done; }
backups() { ls -A "$T/nas/HtpcDownloadBox"; }

check() {
  if eval "$2"; then echo "  ok: $1"; else echo "  FAIL: $1"; sed 's/^/    | /' "$T/log"; failures=$((failures + 1)); fi
}
check_restored() {
  check "running containers are back up" '[[ $(ls "$T/up" | xargs) == "sonarr vpn" ]]'
  check "local temporary files are removed" '[[ -z $(ls -A "$T/staging") ]]'
}
check_failed() {
  check "exits non-zero" '[[ $status -ne 0 ]]'
  check "existing backups are untouched, with no partial file" '[[ $(backups) == "$before" ]]'
  check_restored
}

scenario() { echo "$1"; setup; }
finish() { rm -rf "$T"; }

# Enough old backups that a prune would delete some
many_old() { for i in {1..20}; do old "2020-01-$(printf %02d "$i")_030000.tar.gz"; done; before=$(backups); }

scenario "success, from another directory"
run; status=$?
new=$(backups)
check "exits zero" '[[ $status -eq 0 ]]'
check "one backup, named with date and time" '[[ $new =~ ^[0-9-]{10}_[0-9]{6}\.tar\.gz$ ]]'
check "contains config and .env" '[[ $(tar -tzf "$T/nas/HtpcDownloadBox/$new" | xargs) == "config/ config/sonarr/ config/sonarr/sonarr.db .env" ]]'
check "only running containers are stopped and started" '[[ $(grep -v ^ps "$T/calls") == "stop -t 60 sonarr vpn"$'"'\n'"'"start sonarr vpn" ]]'
check_restored
finish

scenario "Firefox caches"
c="$T/root/config"
mkdir -p "$c/firefox/"{downloads,log/firefox,profile/{cache2/entries,startupCache,thumbnails,storage},xdg/{cache/mozilla,config}} "$c/sonarr/log"
for f in firefox/{log/firefox,profile/{cache2/entries,startupCache,thumbnails},xdg/cache/mozilla}; do echo skip >"$c/$f/skip"; done
for f in firefox/{downloads,profile,profile/storage,xdg/config} sonarr/log; do echo keep >"$c/$f/keep"; done
run; status=$?
files=$(tar -tzf "$T/nas/HtpcDownloadBox/$(backups)")
check "exits zero" '[[ $status -eq 0 ]]'
check "cache and log files are skipped" '! grep -q "/skip$" <<<"$files"'
check "their empty folders are kept" '[[ $(grep -cE "^config/firefox/(log|profile/(cache2|startupCache|thumbnails)|xdg/cache)/$" <<<"$files") -eq 5 ]]'
check "other Firefox files, and other services' logs, are kept" '[[ $(grep -c "/keep$" <<<"$files") -eq 5 ]]'
finish

scenario "nothing running"
rm "$T/up/"*
run; status=$?
check "exits zero" '[[ $status -eq 0 ]]'
check "nothing is stopped or started" '! grep -qv ^ps "$T/calls"'
finish

scenario "NAS not mounted"
many_old
rm "$T/bin/findmnt" # the real findmnt: $T/nas isn't a mount point
run; status=$?
check "nothing is stopped" '[[ ! -e "$T/calls" ]]'
check_failed
finish

scenario "automount present but NAS unreachable"
many_old
stub findmnt 'echo autofs'
run; status=$?
check "nothing is stopped" '[[ ! -e "$T/calls" ]]'
check_failed
finish

scenario "archive fails"
many_old
stub tar 'echo "tar: No space left on device" >&2; exit 2'
run; status=$?
check "the error is in the log" 'grep -q "No space left" "$T/log"'
check_failed
finish

scenario "stopping the containers fails"
many_old
touch "$T/fail-stop"
run; status=$?
check_failed
finish

scenario "interrupted while archiving"
many_old
stub tar 'kill -TERM "$PPID"; exec "$REAL" "$@"'
run; status=$?
check "exits 143" '[[ $status -eq 143 ]]'
check_failed
finish

scenario "NAS copy is corrupt"
many_old
stub cp 'echo truncated >"${@: -1}"'
run; status=$?
check_failed
finish

scenario "NAS copy fails part way"
many_old
stub cp 'echo truncated >"${@: -1}"; exit 1'
run; status=$?
check "containers started before the copy" '[[ $(tail -n 1 "$T/calls") == start* ]]'
check_failed
finish

scenario "another run in progress"
many_old
exec 8<"$T/repo"; flock -n 8
run; status=$?
exec 8<&-
check "nothing is stopped" '[[ ! -e "$T/calls" ]]'
check_failed
finish

scenario "retention"
# 2020-01-20 is a Monday. Newest 7 days: 17th to 22nd, and the new backup's day.
for i in {1..22}; do old "2020-01-$(printf %02d "$i")_030000.tar.gz"; done
old 2020-01-22_120000.tar.gz 2020-01-12_120000.tar.gz
# Not this script's names
old 2024-08-01.tar.gz notes.txt 2020-01-01_030000.tar.gz.bak
old .2020-01-05_030000.tar.gz.partial
run; status=$?
kept=$(backups | grep '^2020.*gz$' | sed 's/^2020-01-//; s/00\.tar\.gz$//' | xargs)
check "exits zero" '[[ $status -eq 0 ]]'
# Newest 4 weeks: the new backup's, 20th to 26th, 13th to 19th, 6th to 12th
check "7 days in full, then the newest of each of 4 weeks" \
  '[[ $kept == "12_1200 17_0300 18_0300 19_0300 20_0300 21_0300 22_0300 22_1200" ]]'
check "other files are kept" '[[ $(backups | grep -cE "^(2024-08-01.tar.gz|notes.txt|.*\.bak)$") -eq 3 ]]'
check "stale partial files are removed" '! backups | grep -q partial'
finish

echo
[[ $failures -eq 0 ]] && echo "All passed" || { echo "$failures failed"; exit 1; }
