#!/bin/bash
# Runs the Sinew backend in a Kubernetes cluster: builds the image on this machine, puts your
# secrets in a Secret, and applies deploy/k8s. Made for a single-machine cluster on a Mac mini
# (OrbStack, Colima with k3s, Docker Desktop or Rancher Desktop), and also works with kind, k3d and
# minikube.
#
#   deploy/k8s/sinew-k8s.sh deploy     build the image from this checkout, update the secret, apply, wait
#   deploy/k8s/sinew-k8s.sh secret     only update the secret from .env, then restart
#   deploy/k8s/sinew-k8s.sh build      only build the image where the cluster can use it
#   deploy/k8s/sinew-k8s.sh check      check that the cluster answers and the image can be built for it
#   deploy/k8s/sinew-k8s.sh status | logs | restart | delete
#
# Uses the current kubectl context (kubectl config use-context colima, for example). Secrets come
# from the repository's .env: SINEW_API_TOKEN and ANTHROPIC_API_KEY, both required. Set SINEW_ENV_FILE
# to use another file.
set -euo pipefail

NAMESPACE="sinew"
APP="sinew-api"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENV_FILE="${SINEW_ENV_FILE:-$REPO_DIR/.env}"

say() { printf '==> %s\n' "$*"; }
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
}

cmd_deploy() {
    cmd_build
    local image="$BUILT_IMAGE"
    cmd_secret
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
}

cmd_logs() { kubectl -n "$NAMESPACE" logs "deployment/$APP" --tail=200 -f; }

cmd_restart() {
    kubectl -n "$NAMESPACE" rollout restart "deployment/$APP" >/dev/null
    wait_ready
}

cmd_delete() {
    say "Deleting namespace $NAMESPACE (the server, its secret and its service)"
    kubectl delete namespace "$NAMESPACE"
}

case "${1:-}" in
    deploy) cmd_deploy ;;
    secret) cmd_secret; cmd_restart ;;
    build) cmd_build ;;
    check) cmd_check ;;
    status) cmd_status ;;
    logs) cmd_logs ;;
    restart) cmd_restart ;;
    delete) cmd_delete ;;
    *) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
