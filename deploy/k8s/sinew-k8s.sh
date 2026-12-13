#!/bin/bash
# Runs the Sinew backend in a Kubernetes cluster: builds the image on this machine, puts your
# secrets in a Secret, and applies deploy/k8s. Made for a single-machine cluster on a Mac mini
# (OrbStack, Docker Desktop or Rancher Desktop), and also works with kind, k3d and minikube.
#
#   deploy/k8s/sinew-k8s.sh deploy     build the image from this checkout, update the secret, apply, wait
#   deploy/k8s/sinew-k8s.sh secret     only update the secret from .env, then restart
#   deploy/k8s/sinew-k8s.sh status | logs | restart | delete
#
# Uses the current kubectl context (kubectl config use-context orbstack, for example). Secrets come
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

# Clusters that don't share Docker's images need them loaded.
load_image() {
    local image="$1" ctx
    ctx="$(context)"
    case "$ctx" in
        kind-*) say "Loading $image into kind"; kind load docker-image "$image" --name "${ctx#kind-}" ;;
        k3d-*) say "Loading $image into k3d"; k3d image import "$image" --cluster "${ctx#k3d-}" ;;
        minikube) say "Loading $image into minikube"; minikube image load "$image" ;;
        *) ;; # OrbStack, Docker Desktop and Rancher Desktop (dockerd) see local images directly.
    esac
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
    need docker "Install OrbStack, Docker Desktop or Rancher Desktop."
    need kubectl "It comes with OrbStack and Docker Desktop, or: brew install kubectl"
    say "Cluster: $(context)"
    local image
    image="$APP:$(tag)"
    say "Building $image"
    DOCKER_BUILDKIT=1 docker build -f "$REPO_DIR/backend/Dockerfile" -t "$image" -t "$APP:current" "$REPO_DIR"
    load_image "$image"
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
    status) cmd_status ;;
    logs) cmd_logs ;;
    restart) cmd_restart ;;
    delete) cmd_delete ;;
    *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
