#!/usr/bin/env bash
# Startet werma-app-server und werma-app-client in diesem Terminal (macOS, Linux).
#
#   ./start.sh          Entwicklungsmodus: Server im Watch-Modus, Client über Vite
#   ./start.sh prod     Server und Client bauen und die Builds starten
#
# Strg+C beendet beide Prozesse. Der Server schaltet die Ampel dabei aus.
# Umgebungsvariablen: API_URL, CLIENT_PORT, CONFIG_FILE, PUBLIC_API_URL, SESSION_SECRET
# (siehe README.md, Abschnitt "Umgebungsvariablen").

set -euo pipefail

MODE="${1:-dev}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
export API_URL="${API_URL:-http://localhost:3000}"
CLIENT_PORT="${CLIENT_PORT:-5173}"
NODE_MAJOR=26
STARTUP_TIMEOUT_S=120

server_pid=""
client_pid=""

log() { printf '\033[1m[start]\033[0m %s\n' "$*"; }

# Eine PID und alle ihre Nachfahren (pnpm -> nest -> node).
process_tree() {
  local child
  [ -n "$1" ] || return 0
  for child in $(pgrep -P "$1" 2>/dev/null); do process_tree "$child"; done
  echo "$1"
}

alive() {
  local pid
  for pid in "$@"; do kill -0 "$pid" 2>/dev/null && return 0; done
  return 1
}

# SIGTERM an alle Prozesse, dann bis zu 10 s warten: Der Server schaltet in der Zeit die Ampel aus.
stop() {
  trap - INT TERM
  local pids _
  pids="$(process_tree "$client_pid") $(process_tree "$server_pid")"
  [ -n "${pids// /}" ] || return 0
  log "Beende Server und Client ..."
  # shellcheck disable=SC2086
  kill -TERM $pids 2>/dev/null || true
  for _ in $(seq 1 20); do
    # shellcheck disable=SC2086
    alive $pids || return 0
    sleep 0.5
  done
  # shellcheck disable=SC2086
  kill -KILL $pids 2>/dev/null || true
}

die() {
  printf '\033[31m[start] %s\033[0m\n' "$*" >&2
  stop
  exit 1
}

case "$MODE" in
  dev | prod) ;;
  *)
    echo "Aufruf: $0 [dev|prod]" >&2
    exit 2
    ;;
esac

# --- Voraussetzungen ---------------------------------------------------------------------------

command -v node >/dev/null 2>&1 || die "Node.js fehlt (benötigt wird Version $NODE_MAJOR: https://nodejs.org)."
command -v pnpm >/dev/null 2>&1 || die "pnpm fehlt (Installation: npm install -g pnpm@12)."
if [ "$(node -p 'process.versions.node.split(".")[0]')" -lt "$NODE_MAJOR" ]; then
  log "Warnung: Node.js $(node -v) gefunden, das Projekt ist für Node.js $NODE_MAJOR gebaut."
fi

if [ ! -f "$ROOT/server/package.json" ] || [ ! -f "$ROOT/client/package.json" ]; then
  command -v git >/dev/null 2>&1 || die "git fehlt, die Ordner client/ und server/ sind leer."
  log "Lade die Submodule client/ und server/ ..."
  git -C "$ROOT" submodule update --init
fi

# Ohne config.yaml würde der Server die Ampel an COM5 suchen. Der Simulator läuft überall.
if [ -z "${CONFIG_FILE:-}" ] && [ ! -f "$ROOT/server/config.yaml" ]; then
  cp "$ROOT/config.simulator.yaml" "$ROOT/server/config.yaml"
  log "server/config.yaml angelegt: Ampel-Simulator, keine echte Ampel nötig."
fi

log "Installiere Abhängigkeiten ..."
(cd "$ROOT/server" && pnpm install --frozen-lockfile)
(cd "$ROOT/client" && pnpm install --frozen-lockfile)

if [ "$MODE" = prod ]; then
  log "Baue Server und Client ..."
  (cd "$ROOT/server" && pnpm build)
  (cd "$ROOT/client" && pnpm build)
fi

# --- Prozesse ----------------------------------------------------------------------------------

server_log="$(mktemp "${TMPDIR:-/tmp}/werma-server.XXXXXX")"
trap 'rm -f "$server_log" "$server_log.pid"' EXIT
trap 'stop; exit 130' INT
trap 'stop; exit 143' TERM

if [ "$MODE" = prod ]; then server_script=start:prod; else server_script=start:dev; fi
log "Starte den Server ($server_script) ..."
# Die Ausgabe geht zusätzlich in eine Datei: Im Watch-Modus läuft nest nach einem Absturz des Servers
# weiter und wartet auf Code-Änderungen. Nur seine Meldung zeigt dann, dass der Server nicht läuft.
# shellcheck disable=SC2016
sh -c 'echo $$ > "$0.pid"; cd "$1" && exec pnpm "$2"' "$server_log" "$ROOT/server" "$server_script" 2>&1 |
  tee "$server_log" &
disown $! # keine "Terminated"-Meldung von bash beim Beenden
until [ -s "$server_log.pid" ]; do sleep 0.1; done
server_pid="$(cat "$server_log.pid")"

# Der Client holt beim Start (pnpm dev) das OpenAPI-Dokument vom Server, also erst auf ihn warten.
log "Warte, bis der Server unter $API_URL antwortet ..."
waited=0
until node -e 'fetch(process.argv[1]).then((r) => process.exit(r.ok ? 0 : 1), () => process.exit(1))' \
  "$API_URL/openapi.json"; do
  if ! alive "$server_pid" || grep -q "application exited with code" "$server_log"; then
    die "Der Server ist beim Start abgestürzt, die Ursache steht in der Ausgabe darüber."
  fi
  [ "$waited" -lt "$STARTUP_TIMEOUT_S" ] || die "Der Server antwortet nach $STARTUP_TIMEOUT_S s nicht unter $API_URL."
  sleep 1
  waited=$((waited + 1))
done

log "Starte den Client ..."
if [ "$MODE" = prod ]; then
  (cd "$ROOT/client" && PORT="$CLIENT_PORT" exec pnpm start) &
else
  (cd "$ROOT/client" && exec pnpm dev --port "$CLIENT_PORT" --strictPort) &
fi
client_pid=$!
disown "$client_pid"

log "Oberfläche: http://localhost:$CLIENT_PORT   API: $API_URL/api   Beenden: Strg+C"

while alive "$server_pid" && alive "$client_pid"; do sleep 1; done
die "Ein Prozess hat sich beendet, die Ursache steht in der Ausgabe darüber."
