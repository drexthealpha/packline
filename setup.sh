#!/usr/bin/env bash
# Packline setup: checks, dataset, SCO Community Edition, Packline, data load, KPIs.
#   ./setup.sh              everything (needs Docker), with the forecast recorded 10 Dec: the
#                           README's reviewer steps' exact figures
#   ./setup.sh --live       the same, starting on the live forecast from api.weather.gov (the
#                           recorded one if the container cannot reach it). Sam switches the
#                           forecast later in Settings; --recorded sets the default choice.
#   ./setup.sh --today      today is the server's date instead of Fri 11 Dec (with --live too)
#   ./setup.sh --ipm        the same as no option, with Packline installed by IPM (module.xml)
#   ./setup.sh --registry   the same, with the published package from the IPM registry (zpm "install packline")
#   ./setup.sh --data-only  fetch the contest dataset only (tests and the offline board)
#   ./setup.sh --stop       stop the containers and keep the data (after: ./setup.sh --start)
#   ./setup.sh --start      start the stopped containers again, with the data as it was
#   ./setup.sh --reset      stop the containers and delete their Docker volumes (the IRIS data and
#                           the copy of Packline's files), to start over
#   ./setup.sh --fresh      --reset, then a plain install: the demo data as the README walk expects
# Packline runs from Docker volumes, not from this folder: setup copies the files in (copy_in),
# so moving or deleting the clone does not stop a running Packline.
set -euo pipefail
cd "$(dirname "$0")"

# The contest dataset, pinned to the commit the task was published at.
DATA_URL=https://raw.githubusercontent.com/isc-chlangle/sc-developer-contest-setup/90f15b90705043aab2cd79092db925acc3604a62/dataset
DATA_DIR=data/dataset
# The image's admin accounts ship with the password SYS. Setup gives them a new random one,
# made on the first run and kept in .admin-password (this folder, readable by you only, not in
# git); it is used for the KPI definitions and SCO's admin pages.
ADMIN_FILE=.admin-password
if [ ! -s "$ADMIN_FILE" ]; then
  (umask 077; LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 20 > "$ADMIN_FILE") || true
fi
ADMIN_PW=$(cat "$ADMIN_FILE" 2>/dev/null || true)
USER_PW=superuser:$ADMIN_PW
# Packline's own sign-in (made inside IRIS by Packline.Setup.Users from the same file).
PACKLINE_USER=sam PACKLINE_PASSWORD=packline-demo
# shellcheck source=packline.env
[ -f packline.env ] && . ./packline.env
# --ipm needs an IPM client in IRIS. The SCO image ships one (its installer, IPM_LOCAL), loaded
# with no download; only if that fails is the registry's tested release fetched from IPM_HOST.
IPM_LOCAL=/usr/irissys/dist/install/misc/zpm.xml
IPM_HOST=pm.community.intersystems.com
IPM_VERSION=0.10.11
# Host ports, overridable: PACKLINE_WEB_PORT=8080 PACKLINE_SUPERSERVER_PORT=1973 ./setup.sh
# (docker-compose.yml reads the same two variables).
WEB_PORT=${PACKLINE_WEB_PORT:-52773}
SS_PORT=${PACKLINE_SUPERSERVER_PORT:-1972}
BASE=http://localhost:$WEB_PORT
# Options combine (./setup.sh --ipm --live). MODE: --reset, --stop, --start, --data-only or
# "" (install).
# WEATHER_MODE: recorded (the default, the forecast recorded 10 Dec, replayed by the
# weather-mock container) or live (api.weather.gov). ASOF: Packline's today (Packline.Today).
MODE= IPM=0 REGISTRY=0 WEATHER_MODE=recorded ASOF=2026-12-11
for arg in "$@"; do
  case "$arg" in
    --ipm) IPM=1 ;;
    --registry) IPM=1 REGISTRY=1 ;;
    --live) WEATHER_MODE=live ;;
    --recorded|--offline) WEATHER_MODE=recorded ;;      # the default (--offline: earlier name)
    --today) ASOF=clock ;;
    --reset|--stop|--start|--data-only) MODE=$arg ;;
    --fresh) MODE=--fresh ;;
    *) printf 'Unknown option %s. Options: --live --recorded --today --ipm --registry --data-only --stop --start --reset --fresh\n' "$arg"; exit 2 ;;
  esac
done
# --fresh: one command for "start over on the demo data": --reset, then setup with no option.
if [ "$MODE" = "--fresh" ]; then
  "$0" --reset
  exec "$0"
fi

say()  { printf '\n== %s\n' "$*"; }
fail() { printf '\nSTOP: %s\nFix:  %s\n' "$1" "$2"; exit 1; }
sha()  { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

command -v curl >/dev/null || fail "curl is missing." "Install curl (apt install curl / brew install curl)."

if [ "$MODE" = "--reset" ]; then
  command -v docker >/dev/null || fail "Docker is not installed." "Install Docker first."
  # The IRIS data and the copy of Packline's files are this project's Docker volumes: removed
  # with the containers, no sudo needed. The dataset in data/ stays.
  say "Stopping Packline's containers and deleting their volumes (IRIS data, copied files)"
  docker compose --profile offline down -v
  echo "Done: run ./setup.sh (or ./setup.sh --ipm) for a fresh install."
  exit 0
fi

# Stop and start again without losing anything: the IRIS data lives in a Docker volume, so
# stopping the containers keeps every issue, logged call and setting. --start restarts the
# containers this folder's install created (the weather mock too).
if [ "$MODE" = "--stop" ]; then
  command -v docker >/dev/null || fail "Docker is not installed." "Install Docker first."
  say "Stopping Packline's containers (the data in their volume stays)"
  docker compose --profile offline stop
  echo "Done: ./setup.sh --start brings Packline back with its data; ./setup.sh --reset deletes it."
  exit 0
fi
if [ "$MODE" = "--start" ]; then
  command -v docker >/dev/null || fail "Docker is not installed." "Install Docker first."
  [ -n "$(docker compose --profile offline ps -a -q sco 2>/dev/null)" ] ||
    fail "there is no stopped Packline here to start." "Run ./setup.sh to install it."
  # After an unclean stop (a crash, a power cut, docker kill) IRIS replays its journal. If it
  # cannot, it stops in single-user mode and the container exits: said here in plain words,
  # with the containers stopped, instead of a bare "dependency failed to start".
  start_failed() {
    local why
    why=$(docker compose --profile offline logs --no-log-prefix --tail 80 sco 2>/dev/null | tr -d '\r')
    docker compose --profile offline stop >/dev/null 2>&1 || true
    if grep -q "single user mode" <<<"$why"; then
      echo; grep -E "Failed to open journal|errors during journal" <<<"$why" | sed 's/^[^]]*] /  IRIS: /' | head -2
      fail "IRIS could not finish its recovery after an unclean stop (a crash, a power cut or docker kill), so it did not open the data. The containers are stopped." \
        "Install again: ./setup.sh --reset, then ./setup.sh (about 2 minutes). This deletes Packline's data: logged calls, closed issues and settings. IRIS's log: docker compose logs sco"
    fi
    fail "SCO did not start." "Look at: docker compose logs sco. To install again: ./setup.sh --reset, then ./setup.sh (this deletes Packline's data)."
  }
  say "Starting Packline's containers with their data"
  docker compose --profile offline start || start_failed
  printf 'waiting for IRIS'
  for i in $(seq 1 60); do
    [ "$(docker inspect -f '{{.State.Status}}' "$(docker compose ps -a -q sco)")" = exited ] && { echo; start_failed; }
    [ "$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q sco)")" = healthy ] &&
      curl -s -m 10 -o /dev/null -w '%{http_code}' -u "$PACKLINE_USER:$PACKLINE_PASSWORD" "$BASE/packline/issues" | grep -q 200 && break
    printf '.'; sleep 5
    # After an unclean stop (docker kill, a power cut) IRIS can come up healthy with its
    # superserver, port 1972, never opened ("Super Server exited due to SIGTERM received"
    # during start-up): the web gateway then has nothing to talk to. A clean restart of IRIS
    # opens it. Checked from a minute on, once.
    if [ "$i" -ge 12 ] && [ -z "${restarted:-}" ] && ! docker compose exec -T webgateway bash -c '</dev/tcp/sco/1972' 2>/dev/null; then
      restarted=1; printf ' (IRIS came up without its port 1972: starting it again)'
      docker compose restart sco >/dev/null 2>&1 || true
    fi
    [ "$i" = 60 ] && fail "Packline did not answer in 5 minutes." "Look at: docker compose logs sco"
  done
  echo
  echo "Packline:        $BASE/packline/        (user $PACKLINE_USER, password $PACKLINE_PASSWORD)"
  exit 0
fi

# Ports first, before anything is downloaded or started: a port in use (often another IRIS on
# 52773/1972) stops here, with the command that picks free ones. Skipped while Packline's own
# containers run (a rerun), since they hold the ports themselves.
in_use() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
next_free() { local p=$1; while in_use "$p" || [ "$p" = "${2:-}" ]; do p=$((p + 1)); done; echo "$p"; }
if [ "$MODE" != "--data-only" ]; then
  say "Ports"
  if command -v docker >/dev/null && docker compose ps --status running 2>/dev/null | grep sco >/dev/null; then
    echo "Packline is running: ports $WEB_PORT and $SS_PORT are its own"
  else
    busy= vars=
    if in_use "$WEB_PORT"; then
      w=$(next_free 8080 "$SS_PORT"); busy="$WEB_PORT (web)"; vars="PACKLINE_WEB_PORT=$w "
    else w=$WEB_PORT; fi
    if in_use "$SS_PORT"; then
      busy="${busy:+$busy and }$SS_PORT (superserver)"; vars="${vars}PACKLINE_SUPERSERVER_PORT=$(next_free 1973 "$w") "
    fi
    [ -z "$busy" ] || fail "port $busy is already in use (another IRIS?). Nothing was downloaded or started." \
      "Stop what uses it, or run on free ports:  ${vars}./setup.sh${*:+ $*}   then open http://localhost:$w/packline/"
    echo "ports $WEB_PORT (web) and $SS_PORT (superserver) are free"
  fi
fi

dc()  { docker compose --profile offline "$@"; }
isc() { dc exec -T sco iris session IRIS -U "$1"; }

if [ "$MODE" != "--data-only" ]; then
say "Checks"
command -v docker >/dev/null || fail "Docker is not installed." "Install Docker Desktop (macOS, Windows) or Docker Engine (Linux)."
docker info >/dev/null 2>&1 || fail "Docker is installed but not running." "Start Docker Desktop, or: sudo systemctl start docker"
docker compose version >/dev/null 2>&1 || fail "Docker Compose v2 is missing." "Update Docker; 'docker compose version' must work."
echo "Docker $(docker version --format '{{.Server.Version}}'), $(docker compose version --short) ok"

# Free disk, before anything is downloaded or started. NEED_MB is setup's peak, measured on a
# fresh clone (README, Install), with a margin: SCO's own first start takes most of it (it
# copies its system databases into the iris-data volume), Packline's data, cubes and issues
# the rest. The three images come on top when they are not pulled yet. A rerun on an existing
# install needs little more. Measured on the disk Docker writes to; with Docker Desktop that
# disk is inside its own virtual machine, so a small container that is already here reads it.
NEED_MB=1000 IMAGES_MB=4400 RERUN_MB=200
disk_free_mb() {
  local root img
  root=$(docker info --format '{{.DockerRootDir}}' 2>/dev/null)
  if [ -n "$root" ] && [ -d "$root" ]; then df -Pk "$root" | awk 'NR==2 {print int($4 / 1024)}'; return; fi
  for img in python:3.12.8-alpine containers.intersystems.com/intersystems/webgateway:2026.1; do
    docker image inspect "$img" >/dev/null 2>&1 || continue
    docker run --rm --entrypoint df "$img" -Pk / 2>/dev/null | awk 'NR==2 {print int($4 / 1024)}'; return
  done
}
gb() { awk -v m="$1" 'BEGIN {printf "%.1f GB", m / 1024}'; }
say "Free disk space"
need=$NEED_MB why="setup needs about $(gb $NEED_MB) free while it runs"
if [ -n "$(dc ps -a -q sco 2>/dev/null)" ]; then
  need=$RERUN_MB why="Packline is installed here already, so a rerun needs about $RERUN_MB MB"
else
  for img in $(sed -n 's/^ *image: *//p' docker-compose.yml); do
    docker image inspect "$img" >/dev/null 2>&1 || { need=$((NEED_MB + IMAGES_MB)) why="setup needs about $(gb $NEED_MB) free while it runs, plus about 4.3 GB for the SCO images it downloads first"; break; }
  done
fi
free=$(disk_free_mb || true)
if [ -z "$free" ]; then
  echo "Could not measure the free space on Docker's disk; $why."
elif [ "$free" -lt "$need" ] && [ "${PACKLINE_SKIP_DISK_CHECK:-0}" != 1 ]; then
  fail "not enough free disk space for Docker: $(gb "$free") free, and $why. Nothing was downloaded or started." \
    "Free up space on the disk Docker uses (Docker Desktop: Settings, Resources, disk size), then run ./setup.sh again. To try anyway: PACKLINE_SKIP_DISK_CHECK=1 ./setup.sh"
else
  echo "$(gb "$free") free on Docker's disk: enough ($why)"
fi
fi

# With --ipm the install downloads and checks the dataset itself, inside IRIS
# (Packline.Setup.Fetch), unless the files are already in data/dataset.
if [ "$IPM" = 1 ]; then
  say "Contest dataset: the IPM install fetches and checks it inside IRIS"
else
say "Contest dataset"
mkdir -p "$DATA_DIR"
while read -r sum file; do
  if [ ! -f "$DATA_DIR/$file" ] || [ "$(sha "$DATA_DIR/$file" | cut -d' ' -f1)" != "$sum" ]; then
    curl -fsSL "$DATA_URL/$file" -o "$DATA_DIR/$file" || fail "could not download $file." "Check the internet connection and run ./setup.sh again."
    [ "$(sha "$DATA_DIR/$file" | cut -d' ' -f1)" = "$sum" ] || fail "checksum mismatch for $file." "Delete $DATA_DIR and run again."
  fi
done < scripts/dataset.sha256
echo "17 files in $DATA_DIR, checksums match"
fi
[ "$MODE" = "--data-only" ] && exit 0

# Packline's files go into the project's Docker volumes (docker-compose.yml), copied from this
# folder by throwaway containers of the two images, as root inside them (no sudo on the host):
# what runs (classes, built pages, KPI files, the weather mock and the forecast it replays from
# tests/fixtures), the Python package on Embedded Python's path, the web gateway's
# configuration. Not the docs, the tests themselves, the page sources or the dataset: the CSV files are read from this folder once, renamed to SC_Data's column names
# straight into the iris-data volume (one copy, deleted as soon as it is loaded). With --ipm
# the ObjectScript tests (and the dataset, when this folder has it; else IRIS fetches it) are copied too, for the IPM install and its test phase. A rerun copies everything again.
# The IRIS data folder is given to IRIS's user, 51773.
copy_in() {
  dc run --rm --no-deps -u root -v "$PWD:/from:ro" --entrypoint sh sco -c '
    set -e
    find /opt/packline /usr/irissys/mgr/python/packline -mindepth 1 -delete
    rm -rf /external/packline-data
    cd /from
    tar -cf - --exclude=./.git --exclude=./external --exclude=./data --exclude=./docs --exclude=./tests/iris --exclude="./tests/*.py" \
      --exclude=./src/ui --exclude=./webgateway/durable --exclude="*/__pycache__" --exclude=./.pytest_cache --exclude=./.venv . | tar -xf - -C /opt/packline
    cp -R /from/src/python/packline/. /usr/irissys/mgr/python/packline/
    if [ "$1" = 1 ]; then mkdir -p /opt/packline/data /opt/packline/tests && { [ ! -d /from/data/dataset ] || cp -R /from/data/dataset /opt/packline/data/; }
         cp -R /from/tests/iris /opt/packline/tests/
    else /usr/irissys/bin/irispython -B /from/src/python/packline/remap.py /from/data/dataset /external/packline-data
         chown -R 51773:51773 /external/packline-data; fi
    chmod -R a+rX /opt/packline /usr/irissys/mgr/python/packline
    chown 51773:51773 /external' sh "$IPM"
  dc run --rm --no-deps -v "$PWD/webgateway:/from:ro" --entrypoint sh webgateway -c '
    cp /from/CSP.conf /from/CSP.ini /webgateway-shared/ && mkdir -p /webgateway-shared/durable' >/dev/null
}
if [ "$IPM" = 1 ]; then
  say "Copying Packline into its Docker volumes (it then runs without this folder; no sudo)"
else
  say "Copying Packline into its Docker volumes (it then runs without this folder; no sudo), the CSV headers renamed to SC_Data column names"
fi
copy_in
echo "copied: once setup is done, Packline keeps running if this folder is moved or deleted"

say "Starting SCO Community Edition (the first pull: images of about 4.3 GB on disk)"
dc up -d
printf 'waiting for IRIS'
for i in $(seq 1 120); do
  [ "$(docker inspect -f '{{.State.Health.Status}}' "$(dc ps -q sco)")" = healthy ] && break
  printf '.'; sleep 5
  [ "$i" = 120 ] && fail "SCO did not become healthy in 10 minutes." "Look at: docker compose logs sco"
done
printf '\nwaiting for namespace SC'
limit=0
for i in $(seq 1 60); do
  out=$(echo 'halt' | isc SC 2>&1) && break
  # SCO Community Edition allows 8 connections; each signed-in browser holds one until its
  # session ends (3 minutes after its last request, Packline.Setup SESSIONTIMEOUT).
  case "$out" in *"LICENSE LIMIT"*) [ "$limit" = 0 ] && printf '\nSCO Community Edition allows 8 connections, and signed-in browsers hold them all. Waiting for their sessions to end (3 minutes after their last use; close Packline tabs to free them)'; limit=1 ;; esac
  printf '.'; sleep 5
  [ "$i" = 60 ] && [ "$limit" = 1 ] && fail "SCO Community Edition's 8 connections are all in use (its license limit), so setup cannot sign in." "Close Packline's browser tabs (or press Sign out), wait 3 minutes, then run ./setup.sh again."
  [ "$i" = 60 ] && fail "namespace SC did not appear." "Look at: docker compose logs sco"
done
echo

# SCO's image keeps IRIS's own databases in the iris-data volume (ISC_DATA_DIRECTORY). To copy
# them there, its first start runs IRIS once from the image's folder, which leaves two files in
# the container's own layer that IRIS no longer uses: a 110 MB write-image journal and a 90 MB
# copy of the system database (IRIS now runs from /external/dur). Each goes only when the
# instance runs from the volume and no process has the file open.
say "Freeing the disk space SCO's first start leaves behind"
dc exec -T -u root sco sh -c '
  grep -q "^IRISSYS=/external/dur/mgr/" /external/dur/iris.cpf 2>/dev/null || { echo "  nothing to free (IRIS does not run from /external/dur)"; exit 0; }
  freed=0
  for f in /usr/irissys/mgr/IRIS.WIJ /usr/irissys/mgr/IRIS.DAT; do
    [ -f "$f" ] || continue
    if ls -l /proc/[0-9]*/fd 2>/dev/null | grep -q " $f\$"; then echo "  kept $f: in use"; continue; fi
    mb=$(( $(stat -c %s "$f") / 1048576 )); rm -f "$f" && freed=$((freed + mb))
  done
  echo "  $freed MB freed"'

say "Weather source"
# Probed from inside the SCO container, because that is where the hourly service runs:
# a proxy or firewall can let the host through and still stop the container.
if [ "$WEATHER_MODE" = live ] && ! dc exec -T sco /usr/irissys/bin/irispython -c "
import urllib.request as u
u.urlopen(u.Request('https://api.weather.gov/',
          headers={'User-Agent': 'packline-weather-client'}), timeout=15)" >/dev/null 2>&1; then
  echo "api.weather.gov cannot be reached from the container: using the recorded forecast instead"
  WEATHER_MODE=recorded
fi
docker compose --profile offline up -d weather-mock
if [ "$WEATHER_MODE" = recorded ]; then
  echo "Weather: recorded forecast (api.weather.gov, recorded 10 Dec), from the weather-mock container. Live: Settings, or ./setup.sh --live"
else
  echo "Weather: live forecast from api.weather.gov, fetched every hour (the recorded one stays ready in Settings)"
fi
if [ "$ASOF" = clock ]; then echo "Today: the server's date (--today)"; else echo "Today: Fri 11 Dec 2026, the contest snapshot (the server's date: ./setup.sh --today)"; fi

[ -n "$ADMIN_PW" ] || fail "could not make a password for SCO's admin accounts in $ADMIN_FILE." "Check that this folder can be written to, then run ./setup.sh again."
say "Replacing the image's default admin passwords (SYS) with the one in $ADMIN_FILE; no journal for the SC database while the data loads"
# superuser, _SYSTEM and Admin get the new password (the web gateway's own CSPSystem account
# keeps its own). The journal state it had is kept (^Packline("JournalWas") in SC) and given
# back at the end.
isc %SYS <<OS
do ##class(Security.Users).UnExpireUserPasswords("*")
for u = "SuperUser", "_SYSTEM", "Admin" { if ##class(Security.Users).Exists(u) { kill p set p("Password") = "$ADMIN_PW", p("ChangePassword") = 0, p("PasswordNeverExpires") = 1 do ##class(Security.Users).Modify(u, .p) } }
halt
OS
isc %SYS <<'OS'

do ##class(Config.Databases).Get("SC", .d) set db = ##class(SYS.Database).%OpenId(d("Directory")) set:db.GlobalJournalState'=2 ^|"SC"|Packline("JournalWas") = db.GlobalJournalState set db.GlobalJournalState = 2 do db.%Save()
halt
OS

say "Installing Packline and loading the data"
# Packline.Setup.Run holds off SCO's own scheduled tasks while it builds the cubes and the
# issues are raised; they run again at the end, or when setup stops early.
HELD=0
release() { [ "$HELD" = 1 ] && { echo 'do ##class(Packline.Setup).ReleaseScoTasks() halt' | isc SC >/dev/null 2>&1 || true; HELD=0; }; return 0; }
LOG=$(mktemp); trap 'release; rm -f "$LOG"' EXIT
if [ "$IPM" = 1 ]; then
  echo "IPM: the client in %SYS if missing (the SCO image's own, else $IPM_VERSION from $IPM_HOST), mapped to every namespace; then zpm load of module.xml"
  # Then a new journal file, and a wait until IRIS has compressed the install's (45 MB to 10),
  # so it is not on disk in full while Packline loads (the peak disk use, see Setup.NewJournal).
  # The image's installer (IPM 0.10.5) logs that it cannot replace the image's own record of IPM
  # 0.10.7, yet leaves a working client: what counts is that %IPM.Main is then compiled. Its
  # long log goes to the log file only; the IPM lines are printed.
  isc %SYS <<OS > "$LOG"
if '##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main") && ##class(%File).Exists("$IPM_LOCAL") { write "IPM: loading the client the SCO image ships ($IPM_LOCAL), no download", ! set sc = \$system.OBJ.Load("$IPM_LOCAL", "ck-d") }
if '##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main") { write "IPM: fetching $IPM_VERSION from https://$IPM_HOST", ! set r = ##class(%Net.HttpRequest).%New(), r.Server = "$IPM_HOST", r.Https = 1, r.SSLConfiguration = "ISC.FeatureTracker.SSL.Config", r.Timeout = 20 if \$system.Status.IsOK(r.Get("/packages/zpm/$IPM_VERSION/installer")) && (r.HttpResponse.StatusCode = 200) { do \$system.OBJ.LoadStream(r.HttpResponse.Data, "ck-d") } }
if '##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main") { write !, "IPM FAILED", ! halt }
write "IPM: client ready in %SYS", !
zpm "enable -map -globally"
set old = ##class(%SYS.Journal.System).GetCurrentFileName() do ##class(%SYS.Journal.System).RollToNextFile()
if ##class(%File).GetFileSize(old) > 5000000 { for i = 1:1:60 { quit:'##class(%File).Exists(old)  hang 0.5 } }
halt
OS
  grep -E "^IPM: " "$LOG" || true
  grep -q "^IPM FAILED" "$LOG" && fail "no IPM client: the SCO image's installer did not load and https://$IPM_HOST could not be reached from the container." "Allow HTTPS to $IPM_HOST from Docker, or run ./setup.sh without --ipm (the same install, without IPM)."
  # --registry: the package published on the IPM registry, the same code at its released version.
  if [ "$REGISTRY" = 1 ]; then IPM_CMD='zpm "repo -reset-defaults"
zpm "install packline -v"'; else IPM_CMD='zpm "load /opt/packline -v"'; fi
  isc SC <<OS | tee "$LOG"
set ^Packline("WeatherAtSetup") = "$WEATHER_MODE", ^Packline("AsOf") = "$ASOF"
if ##class(%Dictionary.CompiledMethod).%ExistsId("Packline.Setup||Settle") { write "Rerun: SCO's tasks held while IPM loads Packline", ! do ##class(Packline.Setup).Settle() }
$IPM_CMD
halt
OS
  grep -Eq 'Activate.{0,12}SUCCESS' "$LOG" || fail "IPM did not install Packline." "Read the lines above; or run ./setup.sh without --ipm."
else
HELD=1
# A rerun (Packline installed already) compiles only the classes that changed ("u"), so a
# plain rerun replaces no class under a running job; Packline.Setup.Settle first holds SCO's
# tasks and lets a running issue analysis finish, for a class that did change.
isc SC <<OS | tee "$LOG"
set ^Packline("WeatherAtSetup") = "$WEATHER_MODE", ^Packline("AsOf") = "$ASOF"
if ##class(%Dictionary.CompiledMethod).%ExistsId("Packline.Setup||Settle") { write "Rerun: SCO's tasks held; only changed classes are compiled", ! set sc = ##class(Packline.Setup).Settle() if \$system.Status.IsError(sc) { do \$system.Status.DisplayError(sc) } }
set sc = \$system.OBJ.LoadDir("/opt/packline/src/cls", "cku", , 1)
if \$system.Status.IsError(sc) { do \$system.Status.DisplayError(sc) set t = \$system.Status.GetErrorText(sc), c = "" if \$locate(t, "class 'Packline[\w.]+", , , c) { set c = \$piece(c, "'", 2) } elseif \$locate(t, "Packline(\.\w+)+", , , c) {} write !, "COMPILE FAILED: ", \$piece(c, ".cls"), ! halt }
set sc = ##class(Packline.Setup).Run("/external/packline-data", "/opt/packline/")
if \$system.Status.IsError(sc) { do \$system.Status.DisplayError(sc) write !, "SETUP FAILED: ", \$system.Status.GetErrorText(sc), ! }
halt
OS
  c=$(sed -n 's/^COMPILE FAILED: *//p' "$LOG" | head -1)
  grep -q "^COMPILE FAILED:" "$LOG" && fail "${c:-a Packline class} did not compile." "Read the ERROR lines above, fix that class and run ./setup.sh again."
  grep -q "^SETUP FAILED:" "$LOG" && fail "Packline's install stopped: $(sed -n 's/^SETUP FAILED: *//p' "$LOG" | head -1)" "Read the lines above; then ./setup.sh --reset and ./setup.sh again."
fi
if grep -q "^WEATHER FAILED:" "$LOG"; then
  say "Weather: the fetch inside IRIS failed"
  grep "^WEATHER FAILED:" "$LOG" | sed 's/^WEATHER FAILED: /  /'
  [ "$WEATHER_MODE" = recorded ] && fail "the recorded weather mock did not answer either." "Look at: docker compose --profile offline logs weather-mock"
  echo "  Switching to the recorded forecast (api.weather.gov, recorded 10 Dec, replayed as the contest's week)."
  WEATHER_MODE=recorded
  docker compose --profile offline up -d weather-mock
  isc SC <<'OS' | tee "$LOG"
set sc = ##class(Packline.WeatherIntegration).UseForecast("recorded")
do ##class(Packline.Humidity).DropForecast()
do ##class(Packline.Setup).Weather()
do ##class(Packline.Actions).Raise()
halt
OS
  grep -q "^WEATHER FAILED:" "$LOG" && fail "no weather data: the recorded mock failed too." "Look at: docker compose --profile offline logs weather-mock"
fi

say "Business KPIs"
[ "$IPM" = 1 ] && echo "  posted by the IPM install (Packline.Setup.Kpis), see above"
for f in $([ "$IPM" = 1 ] || echo kpi/*.json); do
  name=$(basename "$f" .json)
  code=$(curl -s -o /dev/null -w '%{http_code}' -u "$USER_PW" -H 'Content-Type: application/json' \
    -X POST "$BASE/api/SC/scbi/v1/kpi/definitions" --data-binary @"$f")
  if [ "$code" = 400 ]; then      # already there: bring it up to date
    code=$(curl -s -o /dev/null -w '%{http_code}' -u "$USER_PW" -H 'Content-Type: application/json' \
      -X PUT "$BASE/api/SC/scbi/v1/kpi/definitions/$name" --data-binary @"$f")
    echo "  $name: updated (HTTP $code)"
  else
    echo "  $name: created (HTTP $code)"
  fi
  [ "${code:0:1}" = 2 ] || fail "SCO did not accept the KPI $name (HTTP $code)." "Look at: docker compose logs sco"
done
# Earlier releases posted LateSupplierDeliveries (shipments); LatePOLines (PO lines) replaces it.
if [ "$(curl -s -o /dev/null -w '%{http_code}' -u "$USER_PW" "$BASE/api/SC/scbi/v1/kpi/definitions/LateSupplierDeliveries")" = 200 ]; then
  curl -s -o /dev/null -u "$USER_PW" -X DELETE "$BASE/api/SC/scbi/v1/kpi/definitions/LateSupplierDeliveries" && echo "  LateSupplierDeliveries: removed"
fi
echo "  values: curl -u $PACKLINE_USER:$PACKLINE_PASSWORD $BASE/packline/kpis"

# StockExpiringRate and StockPackFirst have issueKpi: SCO's own task (every minute) raises one
# issue per lot in the KPI and closes it when the lot leaves. Run once now so the issues are
# there at once; then each gets its own words (Packline.LotIssues), not just the KPI's.
if [ "$IPM" = 0 ]; then
  say "Issues SCO raises from its KPIs"
  isc SC <<'OS' > "$LOG"
set sc = ##class(Packline.LotIssues).RunKpiTask()
set sc = ##class(Packline.Setup).WordLotIssues()
if $system.Status.IsError(sc) { write "  ", $system.Status.GetErrorText(sc), ! }
halt
OS
  grep -E "^ +[A-Za-z0-9]|^ISSUES WRONG" "$LOG" || true
  grep -q "^ISSUES WRONG" "$LOG" && fail "SCO's issues do not match the data (see ISSUES WRONG above)." "Run ./setup.sh --reset and ./setup.sh again; if it happens again, look at: docker compose logs sco"
fi
release

# A new journal file, and a wait until IRIS has compressed the one the KPIs and issues filled
# (some 16 MB to 1). Then only the journal files IRIS says it no longer needs for crash
# recovery go (Packline.Setup.PurgeJournals: IRIS's own PurgeAll), so a killed container
# starts again with its data (scripts/test-restart.sh).
isc %SYS >/dev/null <<'OS'
set old = ##class(%SYS.Journal.System).GetCurrentFileName() do ##class(%SYS.Journal.System).RollToNextFile()
if ##class(%File).GetFileSize(old) > 5000000 { for i = 1:1:60 { quit:'##class(%File).Exists(old)  hang 0.5 } }
do ##class(%SYS.Journal.File).PurgeAll()
halt
OS

# The data is in: journalling for the SC database back as it was (on, in the image). The walk
# and the IRIS tests write a few MB of journal with it on; IRIS compresses each day's file and
# deletes it after 2 days (its journal settings).
say "Journalling for the SC database: on again"
isc %SYS <<'OS' | grep -E "^ +SC" || true
do ##class(Config.Databases).Get("SC", .d) set db = ##class(SYS.Database).%OpenId(d("Directory")), db.GlobalJournalState = $get(^|"SC"|Packline("JournalWas"), 3) do db.%Save()
write "  SC database journal state: ", ##class(SYS.Database).%OpenId(d("Directory")).GlobalJournalState, " (3: journalled)", !
halt
OS
say "Done"
if [ "$WEATHER_MODE" = recorded ]; then
  echo "Weather:         recorded forecast (10 Dec), the README's reviewer-step figures; live: Settings or ./setup.sh --live"
else
  echo "Weather:         live forecast from api.weather.gov"
fi
# packline.env ships with the repo; a copy made without it gets setup's own defaults (sam).
if [ -f packline.env ]; then FROM="from packline.env"; else FROM="setup.sh's defaults: no packline.env here"; fi
echo "Packline:        $BASE/packline/        (user $PACKLINE_USER, password $PACKLINE_PASSWORD, $FROM)"
echo "Next lot API:    curl -u $PACKLINE_USER:$PACKLINE_PASSWORD '$BASE/packline/lots/next?item=PART004'"
echo "Dashboard:       $BASE/csp/packline-bi/Packline.BI.Viewer.cls?DASHBOARD=Packline/Warehouse.dashboard&EMBED=1&NOMODIFY=1&WORKLISTS=0&SCHEME=packline"
echo "                 (IRIS BI, view only; signed in on Packline's page, no second sign-in)"
echo "SCO portal:      $BASE/csp/sys/%25CSP.Portal.Home.zen?\$NAMESPACE=SC"
echo "                 (SCO's admin pages: user superuser, password in the file $ADMIN_FILE)"
