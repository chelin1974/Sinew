#!/bin/bash
# Runs the Sinew backend in a Kubernetes cluster: builds the image on this machine, puts your
# secrets in a Secret, and applies deploy/k8s, with Grafana and the OpenTelemetry stack from
# deploy/k8s/observability next to it. Made for a single-machine cluster on a Mac mini
# (OrbStack, Colima with k3s, Docker Desktop or Rancher Desktop), and also works with kind, k3d and
# minikube.
#
#   deploy/k8s/sinew-k8s.sh deploy     build the image from this checkout, update the secret, apply, wait
#   deploy/k8s/sinew-k8s.sh secret     only update the secret from .env, then restart
#   deploy/k8s/sinew-k8s.sh build      only build the image where the cluster can use it
#   deploy/k8s/sinew-k8s.sh check      check that the cluster answers and the image can be built for it
#   deploy/k8s/sinew-k8s.sh update     pull this checkout, look for newer base images, k3s and tools,
#                                      offer to upgrade them, then rebuild and deploy
#   deploy/k8s/sinew-k8s.sh update --check   only report what's out of date; changes nothing
#   deploy/k8s/sinew-k8s.sh update --yes     apply every upgrade without asking
#   deploy/k8s/sinew-k8s.sh observability      deploy Grafana and check that metrics, logs and traces arrive
#   deploy/k8s/sinew-k8s.sh grafana-password   show Grafana's admin password; --reset sets it from .env
#   deploy/k8s/sinew-k8s.sh status | logs | restart | delete
#
# Uses the current kubectl context (kubectl config use-context colima, for example). Secrets come
# from the repository's .env: SINEW_API_TOKEN and ANTHROPIC_API_KEY, both required, and optionally
# GRAFANA_ADMIN_PASSWORD (one is generated otherwise). Set SINEW_ENV_FILE to use another file.
set -euo pipefail

NAMESPACE="sinew"
APP="sinew-api"
OBS_NAMESPACE="observability"
GRAFANA_PORT=3001           # where the cluster publishes Grafana on this machine (3000 is homekit-infra's Grafana)
GRAFANA_TAILNET_PORT=8789   # where `tailscale serve` publishes it with HTTPS
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENV_FILE="${SINEW_ENV_FILE:-$REPO_DIR/.env}"

say() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || die "$1 not found. $2"; }

context() { kubectl config current-context 2>/dev/null || die "kubectl has no current context. Start your cluster, or: kubectl config use-context <name>"; }

# Value of KEY in a .env file, without quotes.
env_value() {
    sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$2" | tail -n 1 | tr -d "\"'"
}

tag() {
    local sha
    sha="$(git -C "$REPO_DIR" rev-parse --short HEAD)"
    if [ -n "$(git -C "$REPO_DIR" status --porcelain -- backend contract)" ]; then
        sha="$sha-dirty-$(date +%s)"
    fi
    echo "$sha"
}

is_colima() { case "$1" in colima|colima-*) return 0 ;; *) return 1 ;; esac; }

# Colima names the kubectl and docker contexts "colima" for the default profile, "colima-<name>" otherwise.
colima_profile() { if [ "$1" = colima ]; then echo default; else echo "${1#colima-}"; fi; }

# Colima's container runtime for a profile: docker (the default) or containerd.
colima_runtime() {
    command -v colima >/dev/null 2>&1 || { echo docker; return; }
    local runtime
    runtime="$(colima status -p "$1" --json 2>/dev/null | tr ',' '\n' | sed -n 's/.*"runtime"[[:space:]]*:[[:space:]]*"\([a-z]*\)".*/\1/p' | head -n 1)"
    echo "${runtime:-docker}"
}

# Colima's k3s with the docker runtime runs on Colima's dockerd, so build there even when another
# docker context (OrbStack, Docker Desktop) is the current one.
use_colima_docker() {
    is_colima "$1" || return 0
    [ "$(colima_runtime "$(colima_profile "$1")")" = docker ] || return 0
    export DOCKER_CONTEXT="$1"
}

# Clusters that don't share Docker's images need them loaded.
load_image() {
    local image="$1" ctx
    ctx="$(context)"
    case "$ctx" in
        kind-*) say "Loading $image into kind"; kind load docker-image "$image" --name "${ctx#kind-}" ;;
        k3d-*) say "Loading $image into k3d"; k3d image import "$image" --cluster "${ctx#k3d-}" ;;
        minikube) say "Loading $image into minikube"; minikube image load "$image" ;;
        *) ;; # OrbStack, Colima, Docker Desktop and Rancher Desktop see local images directly.
    esac
}

# Builds the image where the cluster can use it, tagged with each argument.
build_image() {
    local ctx tags=() t
    ctx="$(context)"
    for t in "$@"; do tags+=(-t "$t"); done
    if is_colima "$ctx" && [ "$(colima_runtime "$(colima_profile "$ctx")")" = containerd ]; then
        # No dockerd: build straight into the containerd namespace k3s reads its images from.
        say "Building $1 in Colima's containerd"
        colima nerdctl -p "$(colima_profile "$ctx")" -- --namespace k8s.io build \
            -f "$REPO_DIR/backend/Dockerfile" "${tags[@]}" "$REPO_DIR"
        return
    fi
    use_colima_docker "$ctx"
    say "Building $1$([ -n "${DOCKER_CONTEXT:-}" ] && echo " with docker context $DOCKER_CONTEXT")"
    DOCKER_BUILDKIT=1 docker build -f "$REPO_DIR/backend/Dockerfile" "${tags[@]}" "$REPO_DIR"
    load_image "$1"
}

# What `deploy` needs: kubectl, a cluster that answers, and a way to build for it.
cmd_check() {
    need kubectl "Colima doesn't include it: brew install kubectl (OrbStack and Docker Desktop do)"
    local ctx
    ctx="$(context)"
    if ! kubectl cluster-info >/dev/null 2>&1; then
        if is_colima "$ctx"; then
            die "the cluster '$ctx' isn't answering. Start it with: colima start --kubernetes$([ "$ctx" = colima ] || echo " -p $(colima_profile "$ctx")")"
        fi
        die "the cluster '$ctx' isn't answering. Is it running (OrbStack → Kubernetes, for example)?"
    fi
    if is_colima "$ctx" && [ "$(colima_runtime "$(colima_profile "$ctx")")" = containerd ]; then
        need colima "brew install colima"
        say "Cluster: $ctx (Colima, containerd: images are built with colima nerdctl)"
        return
    fi
    need docker "Install OrbStack, Colima (brew install colima docker), Docker Desktop or Rancher Desktop."
    use_colima_docker "$ctx"
    docker info >/dev/null 2>&1 || die "Docker isn't answering$([ -n "${DOCKER_CONTEXT:-}" ] && echo " in context $DOCKER_CONTEXT")"
    say "Cluster: $ctx$([ -n "${DOCKER_CONTEXT:-}" ] && echo " (images are built with docker context $DOCKER_CONTEXT)")"
}

cmd_build() {
    cmd_check
    local image
    image="$APP:$(tag)"
    build_image "$image" "$APP:current"
    BUILT_IMAGE="$image"
}

cmd_secret() {
    [ -f "$ENV_FILE" ] || die "no $ENV_FILE. Copy .env.example to .env and fill it in."
    local token key
    token="$(env_value SINEW_API_TOKEN "$ENV_FILE")"
    key="$(env_value ANTHROPIC_API_KEY "$ENV_FILE")"
    [ "${#token}" -ge 32 ] || die "SINEW_API_TOKEN in $ENV_FILE must be at least 32 characters (the API refuses to start otherwise). Try: openssl rand -hex 32"
    [ -n "$key" ] || die "ANTHROPIC_API_KEY is empty in $ENV_FILE. 'ant auth login' can't be used inside the cluster; put an API key in .env."
    kubectl get namespace "$NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$NAMESPACE" >/dev/null
    say "Updating the $APP secret in $(context)"
    # Values go through stdin, never the command line, so they don't show up in `ps`.
    printf 'SINEW_API_TOKEN=%s\nANTHROPIC_API_KEY=%s\n' "$token" "$key" \
        | kubectl create secret generic "$APP" -n "$NAMESPACE" --from-env-file=/dev/stdin --dry-run=client -o yaml \
        | kubectl apply -f - >/dev/null
    grafana_secret
}

# Grafana's admin password: GRAFANA_ADMIN_PASSWORD from .env, or one generated the first time.
grafana_secret() {
    local password=""
    [ -f "$ENV_FILE" ] && password="$(env_value GRAFANA_ADMIN_PASSWORD "$ENV_FILE")"
    kubectl get namespace "$OBS_NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$OBS_NAMESPACE" >/dev/null
    if [ -z "$password" ]; then
        kubectl -n "$OBS_NAMESPACE" get secret grafana-admin >/dev/null 2>&1 && return
        password="$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-24)"
        say "Generated a Grafana admin password. See it with: $0 grafana-password"
    fi
    printf 'password=%s\n' "$password" \
        | kubectl create secret generic grafana-admin -n "$OBS_NAMESPACE" --from-env-file=/dev/stdin --dry-run=client -o yaml \
        | kubectl apply -f - >/dev/null
}

# Grafana with an OpenTelemetry Collector, Prometheus, Tempo and Loki, and the Sinew dashboard.
deploy_observability() {
    say "Applying deploy/k8s/observability"
    kubectl apply -k "$REPO_DIR/deploy/k8s/observability" >/dev/null
    say "Waiting for Grafana and the OpenTelemetry stack"
    if ! kubectl -n "$OBS_NAMESPACE" rollout status deployment/lgtm --timeout=300s; then
        kubectl -n "$OBS_NAMESPACE" get pods
        die "the observability stack isn't ready after 5 minutes. See: kubectl -n $OBS_NAMESPACE logs deployment/lgtm"
    fi
}

cmd_deploy() {
    cmd_build
    local image="$BUILT_IMAGE"
    cmd_secret
    # First, so the server has somewhere to send its telemetry when it starts.
    deploy_observability
    say "Applying deploy/k8s"
    kubectl apply -k "$REPO_DIR/deploy/k8s"
    kubectl -n "$NAMESPACE" set image "deployment/$APP" "api=$image" >/dev/null
    # A changed ConfigMap or Secret needs new pods too.
    kubectl -n "$NAMESPACE" rollout restart "deployment/$APP" >/dev/null
    wait_ready
}

wait_ready() {
    say "Waiting for the new pod to be ready"
    if ! kubectl -n "$NAMESPACE" rollout status "deployment/$APP" --timeout=180s; then
        kubectl -n "$NAMESPACE" get pods -l "app.kubernetes.io/name=$APP"
        die "not ready after 3 minutes. See: $0 logs"
    fi
    cmd_status
}

cmd_status() {
    kubectl -n "$NAMESPACE" get deployment,pods,service -l "app.kubernetes.io/name=$APP"
    local address
    address="$(kubectl -n "$NAMESPACE" get service "$APP" -o jsonpath='{.status.loadBalancer.ingress[0].ip}{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
    if [ -n "$address" ]; then
        say "Service: http://$address:8787 (health: /actuator/health)"
    fi
    if curl -fsS --max-time 2 "http://127.0.0.1:8787/actuator/health" >/dev/null 2>&1; then
        say "Healthy on http://127.0.0.1:8787"
    fi
    if kubectl get namespace "$OBS_NAMESPACE" >/dev/null 2>&1; then
        kubectl -n "$OBS_NAMESPACE" get deployment,pods,service -l app.kubernetes.io/name=lgtm
        say "Grafana: http://127.0.0.1:$GRAFANA_PORT (user admin; password: $0 grafana-password)"
    fi
}

# Runs a command in the observability pod, which has curl and every component on localhost.
in_lgtm() { kubectl -n "$OBS_NAMESPACE" exec deployment/lgtm -c lgtm -- "$@"; }

# How many series a Prometheus query finds, or nothing.
prom_count() {
    in_lgtm curl -fsS -G http://127.0.0.1:9090/api/v1/query --data-urlencode "query=count($1)" 2>/dev/null \
        | sed -n 's/.*"value":\[[^,]*,"\([0-9]*\)".*/\1/p' || true
}

report() { printf '    %-24s %s\n' "$1" "$2"; }

# What the dashboard shows, and the metric that tells whether it has arrived yet.
DASHBOARD_METRICS='API requests|http_server_request_duration_milliseconds_count
coach replies|sinew_coach_respond_milliseconds_count
workout advice|sinew_workouts_advice_milliseconds_count
photo reviews|sinew_photos_review_milliseconds_count
Claude calls and tokens|gen_ai_client_token_usage_count
server memory and CPU|jvm_memory_used_bytes'

# Sends the server a few requests, then waits for its telemetry to show up in Prometheus, Loki and
# Tempo. The server sends metrics every 30 seconds.
verify_telemetry() {
    local found="" name metric
    say "Sending the server a few requests"
    for _ in 1 2 3; do curl -fsS --max-time 5 -o /dev/null "http://127.0.0.1:8787/health" || true; done
    say "Waiting for the server's metrics in Prometheus (up to 2 minutes)"
    for _ in $(seq 1 24); do
        found="$(prom_count 'http_server_request_duration_milliseconds_count{service_name="sinew-api"}')"
        [ -n "$found" ] && [ "$found" -gt 0 ] && break
        sleep 5
    done
    if [ -z "$found" ] || [ "$found" = 0 ]; then
        warn "no metrics from the server yet. Is SPRING_PROFILES_ACTIVE=otel in deploy/k8s/configmap.yaml, and has the server been deployed since? See: $0 logs"
        return 1
    fi
    say "Metrics are arriving. What the dashboard has so far:"
    while IFS='|' read -r name metric; do
        found="$(prom_count "$metric{service_name=\"sinew-api\"}")"
        if [ -n "$found" ] && [ "$found" -gt 0 ]; then report "$name" yes; else report "$name" "not yet (after the first one)"; fi
    done <<< "$DASHBOARD_METRICS"
    if in_lgtm curl -fsS http://127.0.0.1:3100/loki/api/v1/label/service_name/values 2>/dev/null | grep -q sinew-api; then
        report logs yes
    else
        report logs "not yet"
    fi
    if in_lgtm curl -fsS -G http://127.0.0.1:3200/api/search --data-urlencode 'tags=service.name=sinew-api' --data-urlencode limit=1 2>/dev/null | grep -q traceID; then
        report traces yes
    else
        report traces "not yet"
    fi
}

# The Tailscale CLI: on the PATH, or inside the Mac app.
tailscale_cli() {
    if command -v tailscale >/dev/null 2>&1; then echo tailscale
    elif [ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ]; then echo /Applications/Tailscale.app/Contents/MacOS/Tailscale
    fi
}

cmd_observability() {
    cmd_check
    grafana_secret
    deploy_observability
    verify_telemetry || true
    local ts
    ts="$(tailscale_cli)"
    if [ -n "$ts" ]; then
        # Adds this port only; the server's port and any others stay as they are.
        say "Publishing Grafana on the tailnet with HTTPS on port $GRAFANA_TAILNET_PORT"
        "$ts" serve --https="$GRAFANA_TAILNET_PORT" --bg "$GRAFANA_PORT" >/dev/null
        "$ts" serve status | sed 's/^/    /'
    else
        say "To open Grafana from your phone: tailscale serve --https=$GRAFANA_TAILNET_PORT --bg $GRAFANA_PORT"
    fi
    say "Grafana: http://127.0.0.1:$GRAFANA_PORT, user admin, password from: $0 grafana-password"
}

# Shows Grafana's admin password. With --reset, sets it to GRAFANA_ADMIN_PASSWORD from .env:
# Grafana reads the secret only when it first creates its database, so a change needs this.
cmd_grafana_password() {
    if [ "${1:-}" = --reset ]; then
        [ -f "$ENV_FILE" ] && [ -n "$(env_value GRAFANA_ADMIN_PASSWORD "$ENV_FILE")" ] \
            || die "set GRAFANA_ADMIN_PASSWORD in $ENV_FILE first"
        grafana_secret
        # Through stdin, so the password isn't on a command line.
        kubectl -n "$OBS_NAMESPACE" get secret grafana-admin -o jsonpath='{.data.password}' | base64 --decode \
            | in_lgtm_stdin sh -c 'cd /otel-lgtm/grafana && ./bin/grafana cli --homepath /otel-lgtm/grafana admin reset-admin-password --password-from-stdin cfg:default.paths.data=/data/grafana/data' >/dev/null
        say "Grafana's admin password now matches GRAFANA_ADMIN_PASSWORD"
        return
    fi
    kubectl -n "$OBS_NAMESPACE" get secret grafana-admin >/dev/null 2>&1 || die "no Grafana password yet. Run: $0 deploy"
    kubectl -n "$OBS_NAMESPACE" get secret grafana-admin -o jsonpath='{.data.password}' | base64 --decode
    echo
}

in_lgtm_stdin() { kubectl -n "$OBS_NAMESPACE" exec -i deployment/lgtm -c lgtm -- "$@"; }

cmd_logs() { kubectl -n "$NAMESPACE" logs "deployment/$APP" --tail=200 -f; }

cmd_restart() {
    kubectl -n "$NAMESPACE" rollout restart "deployment/$APP" >/dev/null
    wait_ready
}

cmd_delete() {
    say "Deleting namespace $NAMESPACE (the server, its secret and its service)"
    kubectl delete namespace "$NAMESPACE"
    say "Grafana and its data are kept. To remove them too: kubectl delete namespace $OBS_NAMESPACE"
}

# --- update ------------------------------------------------------------------------------------

CHECK_ONLY=0
ASSUME_YES=0
UPDATES=()   # what's out of date, for the summary

confirm() {
    [ "$CHECK_ONLY" = 1 ] && return 1
    [ "$ASSUME_YES" = 1 ] && return 0
    [ -t 0 ] || { warn "not asking without a terminal; run with --yes to apply: $1"; return 1; }
    local answer
    read -r -p "$1 [y/N] " answer
    case "$answer" in [Yy]*) return 0 ;; *) return 1 ;; esac
}

# Fast-forwards this checkout to its upstream. Local changes to tracked files stop the update, so a
# deploy is always built from commits.
sync_repo() {
    local branch upstream behind
    branch="$(git -C "$REPO_DIR" rev-parse --abbrev-ref HEAD)"
    upstream="$(git -C "$REPO_DIR" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)" \
        || die "the branch '$branch' has no upstream to pull from. git branch -u origin/$branch"
    [ "$branch" = main ] || warn "deploying the branch '$branch', not main"
    say "Fetching $upstream"
    git -C "$REPO_DIR" fetch --quiet "${upstream%%/*}"
    behind="$(git -C "$REPO_DIR" rev-list --count "HEAD..$upstream")"
    if [ "$behind" = 0 ]; then
        say "The checkout is up to date ($(git -C "$REPO_DIR" rev-parse --short HEAD))"
        return 1
    fi
    UPDATES+=("repository: $behind new commit(s) on $upstream")
    git -C "$REPO_DIR" log --oneline "HEAD..$upstream" | sed 's/^/    /'
    [ "$CHECK_ONLY" = 1 ] && return 1
    if [ -n "$(git -C "$REPO_DIR" status --porcelain --untracked-files=no)" ]; then
        die "the checkout has local changes. Commit or stash them, then run update again."
    fi
    git -C "$REPO_DIR" merge --ff-only --quiet "$upstream" \
        || die "can't fast-forward '$branch' to $upstream. Has it diverged?"
    say "Now at $(git -C "$REPO_DIR" rev-parse --short HEAD)"
}

# The images the Dockerfile builds FROM, e.g. eclipse-temurin:25-jre.
base_images() { sed -n 's/^FROM[[:space:]]\{1,\}\([^[:space:]]*\).*/\1/p' "$REPO_DIR/backend/Dockerfile" | sort -u; }

# Runs a docker-compatible CLI where the cluster's images live: Colima's nerdctl for containerd,
# docker otherwise (cmd_check has already picked the docker context).
images_cli() {
    local ctx
    ctx="$(context)"
    if is_colima "$ctx" && [ "$(colima_runtime "$(colima_profile "$ctx")")" = containerd ]; then
        colima nerdctl -p "$(colima_profile "$ctx")" -- --namespace k8s.io "$@"
    else
        docker "$@"
    fi
}

# Pulls the base images, so the build uses the newest JDK and JRE patch releases, and says which
# changed. With --check, only compares with the registry.
update_base_images() {
    local image before after
    for image in $(base_images); do
        before="$(images_cli image inspect --format '{{index .RepoDigests 0}}' "$image" 2>/dev/null || true)"
        if [ "$CHECK_ONLY" = 1 ]; then
            after="$(images_cli buildx imagetools inspect --format '{{.Manifest.Digest}}' "$image" 2>/dev/null || true)"
            if [ -z "$after" ]; then
                say "Base image $image: can't compare with the registry without pulling; the next update pulls it"
            elif [ "${before#*@}" != "${after#*@}" ]; then
                UPDATES+=("base image $image: a newer build is published")
            else
                say "Base image $image is current"
            fi
            continue
        fi
        say "Pulling $image"
        images_cli pull --quiet "$image" >/dev/null
        after="$(images_cli image inspect --format '{{index .RepoDigests 0}}' "$image" 2>/dev/null || true)"
        if [ -n "$before" ] && [ "$before" = "$after" ]; then
            say "Base image $image is current"
        else
            UPDATES+=("base image $image: updated to ${after#*@}")
        fi
    done
}

# The newest k3s release in a channel ("stable", or a minor such as "v1.33"), from the k3s
# project's update server; empty if the channel doesn't exist.
k3s_channel() {
    curl -fsSI --max-time 10 "https://update.k3s.io/v1-release/channels/$1" 2>/dev/null \
        | tr -d '\r' | sed -n 's#^[Ll]ocation:.*/tag/##p' | sed 's/%2B/+/g' | tail -n 1 || true
}

newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$2" ]; }

# Looks for a newer k3s and, on Colima, offers to restart the cluster with it: first the newest
# patch of the running minor version, otherwise the next minor (Kubernetes upgrades one minor at a
# time). Restarting the cluster stops the server for a minute or two.
update_k3s() {
    local ctx running minor patch next target profile
    ctx="$(context)"
    running="$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}' 2>/dev/null || true)"
    case "$running" in
        *k3s*) ;;
        "") warn "can't read the cluster's Kubernetes version"; return ;;
        *) say "Kubernetes $running isn't k3s; update it with $ctx's own tools"; return ;;
    esac
    minor="$(printf '%s' "$running" | sed -n 's/^\(v[0-9]*\.[0-9]*\)\..*/\1/p')"
    patch="$(k3s_channel "$minor")"
    next="$(k3s_channel "v1.$(( ${minor#v1.} + 1 ))")"
    if [ -z "$patch" ]; then
        warn "can't reach update.k3s.io to look for k3s updates"
        return
    fi
    if newer "$running" "$patch"; then
        target="$patch"
    elif [ -n "$next" ] && newer "$running" "$next"; then
        target="$next"
    else
        say "k3s $running is the newest release of its line"
        return
    fi
    UPDATES+=("k3s: $running → $target (newest stable: $(k3s_channel stable))")
    if ! is_colima "$ctx"; then
        say "k3s $target is available; this script upgrades k3s only on Colima"
        return
    fi
    profile="$(colima_profile "$ctx")"
    confirm "Restart Colima ($profile) with k3s $target? The server is down while it restarts." || return 0
    say "Restarting Colima ($profile) with k3s $target"
    colima stop -p "$profile"
    colima start -p "$profile" --kubernetes --kubernetes-version "$target"
    say "Waiting for the node to be ready"
    kubectl wait --for=condition=Ready node --all --timeout=300s >/dev/null
    running="$(kubectl get nodes -o jsonpath='{.items[0].status.nodeInfo.kubeletVersion}')"
    [ "$running" = "$target" ] || warn "the cluster runs k3s $running, not $target"
}

# Homebrew upgrades for the tools around the cluster. A newer Colima takes effect at its next restart.
update_tools() {
    command -v brew >/dev/null 2>&1 || return 0
    local outdated=() tool all
    all="$(brew outdated --formula --quiet 2>/dev/null || true)"
    for tool in colima lima docker kubectl; do
        if printf '%s\n' "$all" | grep -qx "$tool"; then outdated+=("$tool"); fi
    done
    if [ "${#outdated[@]}" = 0 ]; then
        say "Homebrew tools are current"
        return
    fi
    UPDATES+=("Homebrew: ${outdated[*]}")
    brew outdated --formula --verbose "${outdated[@]}" 2>/dev/null | sed 's/^/    /' || true
    confirm "Upgrade ${outdated[*]} with Homebrew?" || return 0
    brew upgrade --formula "${outdated[@]}"
}

summary() {
    if [ "${#UPDATES[@]}" = 0 ]; then
        say "Nothing was out of date"
    else
        say "$([ "$CHECK_ONLY" = 1 ] && echo "Out of date" || echo "Found"):"
        printf '    %s\n' "${UPDATES[@]}"
    fi
}

cmd_update() {
    local arg synced=0
    for arg in "$@"; do
        case "$arg" in
            --check) CHECK_ONLY=1 ;;
            --yes|-y) ASSUME_YES=1 ;;
            --synced) synced=1 ;;
            *) die "unknown option $arg (update takes --check and --yes)" ;;
        esac
    done
    if [ "$synced" = 1 ]; then
        [ -n "${SINEW_UPDATE_PULLED:-}" ] && UPDATES+=("$SINEW_UPDATE_PULLED")
    elif sync_repo; then
        # The pull may have changed this script; carry on with the new one.
        export SINEW_UPDATE_PULLED="${UPDATES[0]}"
        exec "$REPO_DIR/deploy/k8s/sinew-k8s.sh" update --synced "$@"
    fi
    cmd_check
    update_tools
    update_k3s
    update_base_images
    if [ "$CHECK_ONLY" = 1 ]; then
        summary
        return
    fi
    cmd_deploy
    summary
}

case "${1:-}" in
    deploy) cmd_deploy ;;
    secret) cmd_secret; cmd_restart ;;
    build) cmd_build ;;
    check) cmd_check ;;
    update) shift; cmd_update "$@" ;;
    observability) cmd_observability ;;
    grafana-password) shift; cmd_grafana_password "$@" ;;
    status) cmd_status ;;
    logs) cmd_logs ;;
    restart) cmd_restart ;;
    delete) cmd_delete ;;
    *) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
