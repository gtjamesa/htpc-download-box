#!/bin/bash
# Runs rehearse-upgrade.sh in scratch directories with Docker and curl stubbed. Needs sqlite3.
# Usage: tests/rehearse-upgrade.test.sh
set -uo pipefail

SCRIPT="$(dirname "$(realpath "$0")")/../rehearse-upgrade.sh"
KEY=0123456789abcdef0123456789abcdef
failures=0

setup() {
  T=$(mktemp -d)
  mkdir -p "$T/repo" "$T/src/config/"{sonarr/logs,radarr,bazarr} "$T/work" "$T/bin" "$T/state"
  cp "$SCRIPT" "$T/repo/"
  pins 4.0.20.3014-ls9 7.0.3.10918-ls331
  echo "ROOT=$T/root" >"$T/src/.env"
  echo old >"$T/src/config/sonarr/logs/old.txt"
  echo other >"$T/src/config/bazarr/secret"
  make_db sonarr 169 'EnableAutomaticAdd INTEGER'
  make_db radarr 221 'Enabled INTEGER NOT NULL DEFAULT 1, EnableAuto INTEGER'
  # Containers and networks are files in $T/state that hold the label
  cat >"$T/bin/docker" <<STUB
#!/bin/bash
echo "\$*" >>"$T/calls"
S="$T/state" last="\${@: -1}"
case "\$1 \$2" in
  "container inspect") [[ -e "\$S/container-\$last" ]] ;;
  "network inspect") cat "\$S/network-\$last" ;;
  "image inspect") ;;
  "network create") echo "\${4#*=}" >"\$S/network-\$last" ;;
  "network ls") cd "\$S" && ls | sed -n 's/^network-//p' ;;
  "network rm") rm "\$S/network-\$last" ;;
  "run -d") echo "\${6#*=}" >"\$S/container-\$4"; [[ ! -e "$T/fail-run" ]] ;;
  "ps -aq") cd "\$S" && ls | sed -n 's/^container-//p' ;;
  "rm -fv") shift 2; for c; do rm "\$S/container-\$c"; done ;;
  "inspect -f")
    app=\${last##*-}
    case "\$3" in
      *Running*) [[ -e "$T/stopped-\$app" ]] && echo false || echo true ;;
      *Image*) sed -n "s/.*image: \(.*\$app:.*\)/\1/p" "$T/repo/docker-compose.yml" ;;
      *) shift 3; for c; do cat "\$S/container-\$c"; done ;;
    esac ;;
  "port "*) echo "0.0.0.0:1\${3%/tcp}" ;;
  "logs "*) cat "$T/logs-\${last##*-}" 2>/dev/null ;;
esac
STUB
  # Answers for an app once, and "migrates" it as it does
  cat >"$T/bin/curl" <<STUB
#!/bin/bash
grep -q $KEY || exit 22
case "\$*" in *18989*) app=sonarr to=217 v=4.0.20.3014 ;; *) app=radarr to=243 v=7.0.3.10918 ;; esac
[[ ! -e "$T/hang-\$app" && ! -e "$T/stopped-\$app" ]] || exit 7
sqlite3 "$T/work/"*/\$app/\$app.db "INSERT INTO VersionInfo VALUES (\$to); \$(cat "$T/migration-\$app" 2>/dev/null)"
echo "{\"appName\": \"x\", \"version\": \"\$v\"}"
STUB
  printf '#!/bin/bash\nexit 0\n' >"$T/bin/sleep"
  chmod +x "$T/bin/"*
}

pins() {
  printf 'services:\n  sonarr:\n    image: linuxserver/sonarr:%s\n  radarr:\n    image: linuxserver/radarr:%s\n' \
    "$1" "$2" >"$T/repo/docker-compose.yml"
}

# Everything that contacts other services is on
make_db() {
  local on='INTEGER NOT NULL DEFAULT 1'
  sqlite3 "$T/src/config/$1/$1.db" "
    CREATE TABLE VersionInfo (Version INTEGER); INSERT INTO VersionInfo VALUES ($2);
    CREATE TABLE DownloadClients (Name TEXT, Enable $on);
    CREATE TABLE Indexers (Name TEXT, EnableRss INTEGER, EnableAutomaticSearch INTEGER, EnableInteractiveSearch $on);
    CREATE TABLE ImportLists (Name TEXT, $3);
    CREATE TABLE Notifications (Name TEXT, OnGrab $on, OnDownload $on, OnUpgrade INTEGER, OnHealthIssue $on,
      OnApplicationUpdate $on, OnSomethingElse $on);
    INSERT INTO DownloadClients (Name) VALUES ('qb'); INSERT INTO Notifications (Name) VALUES ('hook');
    INSERT INTO ImportLists (Name) VALUES ('list'); INSERT INTO Indexers VALUES ('jackett', 1, 1, 1);"
  echo "<Config><ApiKey>$KEY</ApiKey><UrlBase></UrlBase></Config>" >"$T/src/config/$1/config.xml"
}

rehearse() {
  (cd / && PATH="$T/bin:$PATH" WORK_PARENT="${parent:-$T/work}" TIMEOUT="${timeout:-20}" \
    "$T/repo/rehearse-upgrade.sh" "$@" >"$T/log" 2>&1)
}
run() {
  tar -czf "$T/backup.tar.gz" -C "$T/src" config/ .env
  rehearse start "$T/backup.tar.gz"
}

query() { sqlite3 "$T/work/"*"/$1/$1.db" "$2"; }
docker_state() { ls "$T/state"; }

check() {
  if eval "$2"; then echo "  ok: $1"; else echo "  FAIL: $1"; sed 's/^/    | /' "$T/log"; failures=$((failures + 1)); fi
}
check_refused() {
  local why=$1
  check "exits non-zero" '[[ $status -ne 0 ]]'
  check "says why" 'grep -q "$why" "$T/log"'
  check "no container was started" '! grep -q ^run "$T/calls"'
  check "no copies or network are left" '[[ -z $(ls -A "$T/work")$(docker_state) ]]'
}
check_left_alone() {
  check "exits non-zero" '[[ $status -ne 0 ]]'
  check "both containers are left alone" '! grep -qE "^(stop|rm|kill|restart|network rm)" "$T/calls"'
  check "the copies are kept" '[[ -f $(echo "$T/work/"*/sonarr/sonarr.db) ]]'
}

scenario() { echo "$1"; setup; }
finish() { rm -rf "$T"; }

scenario "success, then clean"
echo "[Error] Thing: failed ?apikey=$KEY" >"$T/logs-radarr"
run; status=$?
check "exits zero" '[[ $status -eq 0 ]]'
check "reports versions and migrations" '[[ $(grep -cE "version    (4.0.20.3014|7.0.3.10918)|migration  (169 -> 217|221 -> 243)" "$T/log") -eq 4 ]]'
check "reports log errors without the API key" 'grep -q "Thing: failed" "$T/log" && ! grep -q $KEY "$T/log"'
check "the key isn't in a command line" '! grep -q $KEY "$T/calls"'
check "everything is off" '[[ $(query sonarr "SELECT * FROM DownloadClients, Indexers, ImportLists, Notifications") == "qb|0|jackett|0|0|0|list|0|hook|0|0|0|0|0|0" &&
  $(query radarr "SELECT * FROM ImportLists") == "list|0|0" ]]'
check "only Sonarr and Radarr were extracted, without old logs" '[[ $(cd "$T/work/"* && find . -type f | LC_ALL=C sort | xargs) == \
  "./.htpc-rehearsal ./radarr.old ./radarr/config.xml ./radarr/radarr.db ./sonarr.old ./sonarr/config.xml ./sonarr/sonarr.db" ]]'
check "the copies are private" '[[ $(stat -c %a "$T/work/"* "$T/work/"*/sonarr/config.xml | xargs) == "700 600" ]]'
check "only the copies are mounted" '[[ $(grep ^run "$T/calls" | grep -oE -- "-v [^ ]+" | sed "s|$(echo "$T/work/"*)|W|" | xargs) == "-v W/sonarr:/config:Z -v W/radarr:/config:Z" ]]'
check "spare ports on localhost" '[[ $(grep ^run "$T/calls" | grep -oE -- "-p [^ ]+" | xargs) == "-p 127.0.0.1:18989:8989 -p 127.0.0.1:17878:7878" ]]'
run; status=$?
check "a second start is refused" '[[ $status -ne 0 ]] && grep -q "already exists: run .* clean" "$T/log"'
rehearse clean; status=$?
check "clean removes everything" '[[ $status -eq 0 && -z $(ls -A "$T/work")$(docker_state) ]]'
finish

scenario "old pins"
for old in "3.0.10 7.0.3" "4.0.20 4.5.2" "latest 7.0.3"; do
  # shellcheck disable=SC2086 # two arguments
  pins $old
  touch "$T/calls"
  run; status=$?
  check_refused "docker-compose.yml"
done
finish

scenario "corrupt database"
db="$T/src/config/radarr/radarr.db"
dd if=/dev/urandom of="$db" bs=1k seek=4 count=8 conv=notrunc status=none
run; status=$?
check_refused "radarr.db is corrupt"
finish

scenario "a switch is missing"
sqlite3 "$T/src/config/sonarr/sonarr.db" 'ALTER TABLE Indexers RENAME COLUMN EnableRss TO RssEnabled'
run; status=$?
check_refused "no Indexers.EnableRss column"
finish

scenario "a switch won't turn off"
sqlite3 "$T/src/config/sonarr/sonarr.db" 'CREATE TRIGGER t AFTER UPDATE ON Indexers BEGIN UPDATE Indexers SET EnableRss = 1; END'
run; status=$?
check_refused "EnableRss is still on"
finish

scenario "the config is a link to the live one"
mv "$T/src/config/sonarr" "$T/live"
ln -s "$T/live" "$T/src/config/sonarr"
before=$(md5sum "$T/live/sonarr.db")
run; status=$?
check_refused "no sonarr.db"
check "the live database is untouched" '[[ $(md5sum "$T/live/sonarr.db") == "$before" ]]'
finish

scenario "external Postgres"
echo '<PostgresHost>db</PostgresHost>' >>"$T/src/config/radarr/config.xml"
run; status=$?
check_refused "uses Postgres"
finish

scenario "work directory inside ROOT"
echo "ROOT=$T/root" >"$T/repo/.env"
mkdir "$T/root"
parent="$T/root" run; status=$?
check_refused "can't be inside"
check "nothing was written there" '[[ -z $(ls -A "$T/root") ]]'
finish

scenario "unreadable archive"
rehearse start "$T/none.tar.gz"; status=$?
check_refused "sudo install"
finish

scenario "a container won't start"
touch "$T/fail-run"
run; status=$?
check_left_alone
check "says what to do" 'grep -q "did not start" "$T/log"'
rehearse clean
check "clean removes it" '[[ -z $(ls -A "$T/work")$(docker_state) ]]'
finish

scenario "a container stops"
touch "$T/stopped-radarr"
run; status=$?
check_left_alone
check "Radarr failed and Sonarr passed" '[[ $(grep -oE "FAILED: the container stopped|OK:" "$T/log" | xargs) == "OK: FAILED: the container stopped" ]]'
finish

scenario "fatal error"
touch "$T/hang-sonarr"
echo '[Fatal] ConsoleApp: EPIC FAIL!' >"$T/logs-sonarr"
run; status=$?
check_left_alone
check "shows the error" 'grep -q "EPIC FAIL" "$T/log" && grep -q "FAILED: fatal error" "$T/log"'
finish

scenario "timeout, then report"
touch "$T/hang-radarr"
timeout=1 run; status=$?
check_left_alone
check "says how to watch it" 'grep -q "not finished after 1s" "$T/log" && grep -q "docker logs -f" "$T/log"'
rm "$T/hang-radarr"
rehearse report; status=$?
check "report finds it finished" '[[ $status -eq 0 ]] && grep -q "221 -> 243" "$T/log"'
finish

scenario "interrupted while migrating"
touch "$T/hang-radarr"
# shellcheck disable=SC2016 # for the stub
printf '#!/bin/bash\nkill -INT "$PPID"\n' >"$T/bin/sleep"
run; status=$?
check "exits 130" '[[ $status -eq 130 ]]'
check_left_alone
check "says how to watch it" 'grep -q "docker logs -f" "$T/log"'
finish

scenario "the migration turns something on"
echo 'ALTER TABLE Notifications ADD COLUMN OnNew INTEGER NOT NULL DEFAULT 1' >"$T/migration-sonarr"
run; status=$?
check "exits non-zero" '[[ $status -ne 0 ]]'
check "only that container is stopped" '[[ $(grep ^stop "$T/calls") == "stop htpc-rehearsal-sonarr" ]]'
finish

scenario "clean, with a directory it didn't create"
run
mv "$T/work/"*/.htpc-rehearsal "$T/marker"
before=$(docker_state)
rehearse clean; status=$?
check "refuses without the marker, and deletes nothing" '[[ $status -ne 0 && $(docker_state) == "$before" && -f $(echo "$T/work/"*/sonarr/sonarr.db) ]]'
mkdir "$T/precious"
cp "$T/marker" "$T/precious/.htpc-rehearsal"
for f in "$T/state/"*; do echo "$T/precious" >"$f"; done
rehearse clean; status=$?
check "refuses another path" '[[ $status -ne 0 && $(docker_state) == "$before" && -d "$T/precious" ]]'
finish

scenario "clean, with nothing there"
rehearse clean; status=$?
check "exits zero" '[[ $status -eq 0 ]] && grep -q "Nothing to clean" "$T/log"'
finish

echo
[[ $failures -eq 0 ]] && echo "All passed" || { echo "$failures failed"; exit 1; }
