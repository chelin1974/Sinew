#!/bin/bash
# Moves the Sinew backend on a Mac from the launchd service (deploy/macos/sinew-backend.sh) into the
# local Kubernetes cluster (deploy/k8s), keeping the same token and port so the apps don't notice.
#
#   deploy/k8s/migrate-from-launchd.sh check      see what would happen; changes nothing
#   deploy/k8s/migrate-from-launchd.sh migrate    move the server into the cluster
#   deploy/k8s/migrate-from-launchd.sh rollback   back to launchd, and remove it from the cluster
#
# migrate builds the image while the launchd server is still answering, then stops it, deploys, and
# waits for the cluster to answer on the same port. If that fails, launchd is started again. The
# launchd plist is kept as <plist>.migrated so rollback can restore it; the server's clone
# (~/sinew-server, or SINEW_SERVER_DIR) and its .env stay where they are and remain the source of the
# secrets. Afterwards, update with: <server clone>/deploy/k8s/sinew-k8s.sh deploy (after a git pull),
# with SINEW_ENV_FILE pointing at that .env, as printed at the end.
set -euo pipefail

LABEL="com.chelin1974.sinew-backend"
SERVER_DIR="${SINEW_SERVER_DIR:-$HOME/sinew-server}"
ENV_FILE="$SERVER_DIR/.env"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
BACKUP="$PLIST.migrated"
DOMAIN="gui/$(id -u)"
NAMESPACE="sinew"
APP="sinew-api"
K8S_PORT=8787
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

say() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 not found. $2"; }

env_value() {
    [ -f "$2" ] || return 0
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$2" | tail -n 1 | tr -d "\"'"
}

loaded() { launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; }
healthy() { curl -fsS --max-time 2 "http://127.0.0.1:$1/actuator/health" >/dev/null 2>&1; }
in_cluster() { kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; }

wait_healthy() {
    local port="$1" seconds="$2" i
    for i in $(seq 1 "$seconds"); do
        healthy "$port" && return 0
        sleep 1
    done
    return 1
}

launchd_port() {
    local p
    p="$(env_value PORT "$ENV_FILE")"
    echo "${p:-8787}"
}

# The checkout to build from: the server's clone of main once main has deploy/k8s, so the cluster
# runs what launchd ran; until then, this checkout.
source_dir() {
    if [ -x "$SERVER_DIR/deploy/k8s/sinew-k8s.sh" ]; then echo "$SERVER_DIR"; else echo "$HERE"; fi
}

# .env keys that the cluster doesn't get: only the two secrets are copied into it.
extra_settings() {
    [ -f "$ENV_FILE" ] || return 0
    sed -n 's/^[[:space:]]*\([A-Za-z_][A-Za-z0-9_]*\)[[:space:]]*=.*/\1/p' "$ENV_FILE" \
        | grep -vxE 'SINEW_API_TOKEN|ANTHROPIC_API_KEY|HOST|PORT' | sort -u || true
}

preflight() {
    [ "$(uname)" = Darwin ] || die "this script is for the Mac that runs the launchd service"
    need launchctl "This script is for macOS."
    # kubectl, a cluster that answers, and a way to build images for it (Docker, or Colima's containerd).
    "$HERE/deploy/k8s/sinew-k8s.sh" check
    [ -f "$ENV_FILE" ] || die "no $ENV_FILE. Is the launchd service installed? Set SINEW_SERVER_DIR if its clone is elsewhere."
}

report() {
    local port token key src
    port="$(launchd_port)"
    token="$(env_value SINEW_API_TOKEN "$ENV_FILE")"
    key="$(env_value ANTHROPIC_API_KEY "$ENV_FILE")"
    src="$(source_dir)"
    if loaded; then say "launchd: $LABEL is loaded"; else say "launchd: $LABEL is not loaded"; fi
    if healthy "$port"; then say "Server answering on port $port"; else say "Nothing answering on port $port"; fi
    say "Secrets from $ENV_FILE: token ${#token} characters, Anthropic key $([ -n "$key" ] && echo set || echo MISSING)"
    say "Image built from $src$([ "$src" = "$HERE" ] && echo " (main in $SERVER_DIR has no deploy/k8s yet)")"
    in_cluster && warn "namespace $NAMESPACE already exists; migrate will update it"
    [ "$port" = "$K8S_PORT" ] || warn "launchd uses port $port but the cluster serves $K8S_PORT. Change the server address in the apps (Profile → Coach server), or set PORT=$K8S_PORT in $ENV_FILE first."
    [ "${#token}" -ge 32 ] || warn "SINEW_API_TOKEN must be at least 32 characters; migrate will stop. Try: openssl rand -hex 32 (and update the apps)"
    [ -n "$key" ] || warn "no ANTHROPIC_API_KEY: launchd may be using 'ant auth login', which can't work in the cluster. migrate will ask for a key."
    local extra
    extra="$(extra_settings)"
    if [ -n "$extra" ]; then
        warn "these .env settings are not copied into the cluster; add the ones you need to deploy/k8s/configmap.yaml:"
        printf '      %s\n' $extra >&2
    fi
}

# Asks for an Anthropic API key if .env has none, and saves it there (the file stays mode 600).
ensure_key() {
    [ -n "$(env_value ANTHROPIC_API_KEY "$ENV_FILE")" ] && return 0
    [ -t 0 ] || die "ANTHROPIC_API_KEY is missing from $ENV_FILE"
    local key
    printf 'Anthropic API key (console.anthropic.com → API keys; input hidden): '
    read -rs key
    echo
    [ -n "$key" ] || die "no key entered"
    if grep -qE '^[[:space:]]*ANTHROPIC_API_KEY[[:space:]]*=' "$ENV_FILE"; then
        local tmp
        tmp="$(mktemp)"
        awk -v k="$key" '/^[[:space:]]*ANTHROPIC_API_KEY[[:space:]]*=/{print "ANTHROPIC_API_KEY=" k; next} {print}' "$ENV_FILE" > "$tmp"
        cat "$tmp" > "$ENV_FILE"
        rm -f "$tmp"
    else
        printf 'ANTHROPIC_API_KEY=%s\n' "$key" >> "$ENV_FILE"
    fi
    chmod 600 "$ENV_FILE"
    say "Saved the key in $ENV_FILE"
}

start_launchd() {
    [ -f "$PLIST" ] || { [ -f "$BACKUP" ] && mv -f "$BACKUP" "$PLIST"; }
    [ -f "$PLIST" ] || die "no $PLIST to start. Reinstall with: deploy/macos/sinew-backend.sh install"
    loaded || launchctl bootstrap "$DOMAIN" "$PLIST"
}

autostart_hint() {
    local ctx
    ctx="$(kubectl config current-context 2>/dev/null || true)"
    case "$ctx" in
        colima) echo "brew services start colima (starts the default profile, with Kubernetes, at login)" ;;
        colima-*) echo "brew services only starts Colima's default profile; start '${ctx#colima-}' at login yourself (colima start -p ${ctx#colima-})" ;;
        orbstack) echo "OrbStack → Settings → Start at login" ;;
        docker-desktop) echo "Docker Desktop → Settings → Start Docker Desktop when you sign in" ;;
        rancher-desktop) echo "Rancher Desktop → Preferences → Automatically start at login" ;;
        *) echo "check that '$ctx' starts at login" ;;
    esac
}

# Undo a failed migrate: take the server out of the cluster and bring launchd back.
recover() {
    warn "the cluster didn't come up healthy; going back to launchd"
    kubectl -n "$NAMESPACE" get pods -l "app.kubernetes.io/name=$APP" >&2 2>/dev/null || true
    kubectl -n "$NAMESPACE" logs "deployment/$APP" --tail=30 >&2 2>/dev/null || true
    kubectl -n "$NAMESPACE" scale "deployment/$APP" --replicas=0 >/dev/null 2>&1 || true
    kubectl -n "$NAMESPACE" delete service "$APP" --wait=true >/dev/null 2>&1 || true
    start_launchd
    if wait_healthy "$(launchd_port)" 60; then
        say "launchd is serving again on port $(launchd_port). Fix the problem above, then run migrate again."
    else
        warn "launchd didn't come back either. See: deploy/macos/sinew-backend.sh status"
    fi
    exit 1
}

cmd_migrate() {
    preflight
    report
    local token src
    token="$(env_value SINEW_API_TOKEN "$ENV_FILE")"
    [ "${#token}" -ge 32 ] || die "SINEW_API_TOKEN in $ENV_FILE is too short (see above)"
    ensure_key
    src="$(source_dir)"
    if [ "$src" = "$SERVER_DIR" ]; then
        say "Pulling main into $SERVER_DIR"
        git -C "$SERVER_DIR" pull --ff-only origin main
    fi

    # Build first, while launchd still serves; the deploy below reuses these layers.
    say "Building the image (launchd keeps serving meanwhile)"
    "$src/deploy/k8s/sinew-k8s.sh" build >/dev/null

    if loaded; then
        say "Stopping the launchd service"
        launchctl bootout "$DOMAIN/$LABEL" || true
    fi
    # The plist would start it again at the next login and fight the cluster for the port.
    [ -f "$PLIST" ] && mv -f "$PLIST" "$BACKUP"
    local i
    for i in $(seq 1 15); do healthy "$(launchd_port)" || break; sleep 1; done
    healthy "$(launchd_port)" && { start_launchd; die "something still answers on port $(launchd_port) after stopping launchd; restored launchd"; }

    trap recover ERR
    SINEW_ENV_FILE="$ENV_FILE" "$src/deploy/k8s/sinew-k8s.sh" deploy
    say "Waiting for the cluster to answer on http://127.0.0.1:$K8S_PORT"
    wait_healthy "$K8S_PORT" 60 || recover
    trap - ERR

    say "Done: the backend runs in the cluster on port $K8S_PORT, with the same token."
    say "launchd is off; its plist is kept at $BACKUP for rollback."
    say "Make sure the cluster starts by itself after a reboot: $(autostart_hint)"
    say "To update after merges to main:"
    printf '      git -C %q pull --ff-only origin main\n' "$SERVER_DIR"
    printf '      SINEW_ENV_FILE=%q %q deploy\n' "$ENV_FILE" "$SERVER_DIR/deploy/k8s/sinew-k8s.sh"
    say "When you're happy with it: deploy/macos/sinew-backend.sh uninstall && rm $BACKUP"
}

cmd_rollback() {
    [ "$(uname)" = Darwin ] || die "this script is for the Mac that runs the launchd service"
    [ -f "$PLIST" ] || [ -f "$BACKUP" ] || die "no launchd service to go back to. Install it with: deploy/macos/sinew-backend.sh install"
    if command -v kubectl >/dev/null 2>&1 && in_cluster; then
        say "Removing the server from the cluster (namespace $NAMESPACE)"
        kubectl delete namespace "$NAMESPACE" --wait=true
    fi
    for _ in $(seq 1 15); do healthy "$(launchd_port)" || break; sleep 1; done
    say "Starting the launchd service"
    start_launchd
    wait_healthy "$(launchd_port)" 60 || die "launchd didn't come up. See: deploy/macos/sinew-backend.sh status"
    say "Back on launchd, port $(launchd_port)"
}

case "${1:-}" in
    check) preflight; report ;;
    migrate) cmd_migrate ;;
    rollback) cmd_rollback ;;
    *) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
