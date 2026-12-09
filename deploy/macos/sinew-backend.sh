#!/bin/bash
# Runs the Sinew backend on a Mac as a launchd service (a LaunchAgent for the current user):
# it starts when you log in, restarts if it crashes, and logs to a file.
#
#   deploy/macos/sinew-backend.sh install    first-time setup, from your clone of the repository
#   deploy/macos/sinew-backend.sh update     pull main, rebuild and restart
#   deploy/macos/sinew-backend.sh restart | stop | start | status | logs | uninstall
#
# The server runs from its own clone of main (~/sinew-server by default, set SINEW_SERVER_DIR to
# change it), not from your working copy or the CI runner's, so switching branches or a CI run never
# touches it. Its secrets are in that clone's .env; `install` copies yours if you have one.
#
# Needs Java 25 (for example `brew install --cask corretto@25`). For the server to come back after a
# reboot without anyone logging in, turn on automatic login (System Settings → Users & Groups).
set -euo pipefail

LABEL="com.chelin1974.sinew-backend"
SERVER_DIR="${SINEW_SERVER_DIR:-$HOME/sinew-server}"
SUPPORT_DIR="$HOME/Library/Application Support/Sinew"
JAR="$SUPPORT_DIR/sinew-api.jar"
RUNNER="$SUPPORT_DIR/sinew-backend.sh"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG_DIR="$HOME/Library/Logs/Sinew"
LOG="$LOG_DIR/backend.log"
DOMAIN="gui/$(id -u)"
SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

say() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

java_home() {
    /usr/libexec/java_home -v 25 2>/dev/null \
        || die "Java 25 not found. Install it, for example: brew install --cask corretto@25"
}

loaded() { launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; }

# Value of KEY in a .env file, without quotes.
env_value() {
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$2" | tail -n 1 | tr -d "\"'"
}

port() {
    local p=""
    [ -f "$SERVER_DIR/.env" ] && p="$(env_value PORT "$SERVER_DIR/.env")"
    echo "${p:-8787}"
}

health() { curl -fsS --max-time 2 "http://127.0.0.1:$(port)/actuator/health" 2>/dev/null; }

wait_healthy() {
    say "Waiting for the server to start"
    local i
    for i in $(seq 1 60); do
        if health >/dev/null; then
            say "Up on http://127.0.0.1:$(port) ($(health))"
            return 0
        fi
        sleep 1
    done
    die "the server didn't report healthy within 60 s. Last lines of $LOG:
$(tail -n 30 "$LOG" 2>/dev/null)"
}

# What launchd runs: export .env (so the Claude SDK sees ANTHROPIC_API_KEY too, not only Spring)
# and start the jar from the server's clone, where Spring also finds .env.
cmd_run() {
    cd "$SERVER_DIR"
    if [ -f .env ]; then
        set -a
        # shellcheck disable=SC1091
        . ./.env
        set +a
    fi
    local jh
    jh="$(java_home)"
    exec "$jh/bin/java" -jar "$JAR"
}

ensure_clone() {
    if [ -d "$SERVER_DIR/.git" ]; then
        return
    fi
    local url
    url="$(git -C "$REPO_DIR" remote get-url origin)" || die "run install from your clone of the repository"
    say "Cloning $url (main) into $SERVER_DIR"
    git clone --branch main "$url" "$SERVER_DIR"
}

ensure_env() {
    local env="$SERVER_DIR/.env"
    if [ -f "$env" ]; then
        return
    fi
    if [ -f "$REPO_DIR/.env" ] && [ "$REPO_DIR" != "$SERVER_DIR" ]; then
        say "Copying $REPO_DIR/.env to $env"
        cp "$REPO_DIR/.env" "$env"
    else
        say "Creating $env with a new SINEW_API_TOKEN"
        sed "s/^SINEW_API_TOKEN=.*/SINEW_API_TOKEN=$(openssl rand -hex 32)/" "$SERVER_DIR/.env.example" > "$env"
        say "Put this token in the app (Profile → Coach server): $(env_value SINEW_API_TOKEN "$env")"
    fi
    chmod 600 "$env"
}

build() {
    say "Building the backend"
    local jh built
    jh="$(java_home)"
    (cd "$SERVER_DIR/backend" && JAVA_HOME="$jh" ./mvnw -B -q -DskipTests package)
    built="$(ls "$SERVER_DIR"/backend/target/sinew-api-*.jar 2>/dev/null | head -n 1 || true)"
    [ -f "$built" ] || die "no jar in $SERVER_DIR/backend/target"
    mkdir -p "$SUPPORT_DIR"
    # Copy, then rename, so a running server keeps reading its old jar until it restarts.
    cp "$built" "$JAR.new"
    mv -f "$JAR.new" "$JAR"
}

install_runner() {
    mkdir -p "$SUPPORT_DIR" "$LOG_DIR" "$(dirname "$PLIST")"
    cp "$SCRIPT_PATH" "$RUNNER.new"
    chmod +x "$RUNNER.new"
    mv -f "$RUNNER.new" "$RUNNER"
    cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$RUNNER</string>
        <string>run</string>
    </array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>SINEW_SERVER_DIR</key>
        <string>$SERVER_DIR</string>
    </dict>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>10</integer>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>StandardOutPath</key>
    <string>$LOG</string>
    <key>StandardErrorPath</key>
    <string>$LOG</string>
</dict>
</plist>
EOF
    plutil -lint -s "$PLIST" || die "the generated $PLIST is invalid"
}

cmd_start() {
    if loaded; then
        launchctl kickstart "$DOMAIN/$LABEL"
    else
        launchctl bootstrap "$DOMAIN" "$PLIST"
    fi
    wait_healthy
}

cmd_restart() {
    if loaded; then
        say "Restarting"
        launchctl kickstart -k "$DOMAIN/$LABEL"
        wait_healthy
    else
        cmd_start
    fi
}

cmd_stop() {
    if loaded; then
        say "Stopping (it stays stopped until start, install or your next login)"
        launchctl bootout "$DOMAIN/$LABEL"
    else
        say "Not running"
    fi
}

cmd_install() {
    [ "$(uname)" = Darwin ] || die "this script is for macOS"
    java_home >/dev/null
    ensure_clone
    ensure_env
    build
    install_runner
    if loaded; then
        launchctl bootout "$DOMAIN/$LABEL" || true
        sleep 1
    fi
    say "Starting $LABEL"
    launchctl bootstrap "$DOMAIN" "$PLIST"
    wait_healthy
    say "Logs: $LOG"
    say "After merges to main: $SCRIPT_PATH update"
}

cmd_update() {
    [ -d "$SERVER_DIR/.git" ] || die "not installed yet: run install first"
    say "Pulling main into $SERVER_DIR"
    git -C "$SERVER_DIR" pull --ff-only origin main
    build
    # Use main's copy of this script as the runner too, once main has one.
    if [ -f "$SERVER_DIR/deploy/macos/sinew-backend.sh" ]; then
        SCRIPT_PATH="$SERVER_DIR/deploy/macos/sinew-backend.sh"
    fi
    install_runner
    cmd_restart
}

cmd_status() {
    if loaded; then
        launchctl print "$DOMAIN/$LABEL" | grep -E '^[[:space:]]*(state|pid|last exit code|runs) ' || true
    else
        say "Not loaded"
    fi
    if health >/dev/null; then
        say "Health: $(health)"
    else
        say "Health: not answering on port $(port)"
    fi
}

cmd_uninstall() {
    cmd_stop
    rm -f "$PLIST" "$RUNNER" "$JAR"
    say "Removed the service. Left in place: $SERVER_DIR (with its .env) and $LOG_DIR"
}

case "${1:-}" in
    install) cmd_install ;;
    update) cmd_update ;;
    start) cmd_start ;;
    stop) cmd_stop ;;
    restart) cmd_restart ;;
    status) cmd_status ;;
    logs) tail -n 100 -f "$LOG" ;;
    uninstall) cmd_uninstall ;;
    run) cmd_run ;;
    *)
        sed -n '2,14p' "$SCRIPT_PATH" | sed 's/^# \{0,1\}//'
        exit 2
        ;;
esac
