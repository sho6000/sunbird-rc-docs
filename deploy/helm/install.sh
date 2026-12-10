#!/usr/bin/env bash
# =============================================================================
# Sunbird RC - Helm installer
#
# Usage:
#   ./install.sh <dev|prod> <registry|credentials|registry_credentials>    # install, or upgrade: run the same command again
#                                                                          # (dev: then runs the tests below by itself)
#   ./install.sh template <dev|prod> <registry|credentials|registry_credentials>   # lint and render the manifests only (dry run)
#   ./install.sh test <dev|prod> <registry|credentials|registry_credentials>       # run the example scripts against it
#   ./install.sh status                                                    # pods, Keycloak setup Job, how to reach it
#   ./install.sh uninstall dev                                             # remove the release and its namespace (test data): a clean slate
#   ./install.sh uninstall prod                                            # remove the release only (your Secret and data are kept)
#
# Environments:
#   dev   everything inside the cluster, test passwords (environments/dev/values-trial.yaml). Nothing to prepare.
#   prod  your Postgres, Vault and domain (environments/prod/global-values.yaml): replace its <REQUIRED ...>
#         values first, and give the passwords as environment variables (below)
#
# What to install:
#   registry               the Registry, Keycloak and the Claims service
#   credentials            Identity, Credential Schema, Credential Issuance and the OID4VC service
#   registry_credentials   all of them; the Registry signs a credential for each record
#
# Examples:
#   ./install.sh dev registry_credentials
#   ./install.sh dev registry
#   ./install.sh prod credentials
#   ./install.sh test dev registry_credentials
#
# Tests (needs python3 3.9+; port-forwards to local ports 8080, 3332, 3333, 3000, 3400, or free ones when those are
# in use). A dev install runs
# them once every pod is ready; run them again any time with ./install.sh test. On prod they create sample records,
# so they run only when you ask (./install.sh test prod ..., which asks first):
#   registry               ../compose/registry/try.py
#   credentials            ../compose/credentials/try.py and try-oid4vc.py
#   registry_credentials   all three
#
# prod passwords: set as environment variables, never written to git. The script stores them in the Secret named
# in secrets.existingSecret (or uses that Secret if it already exists):
#   POSTGRES_PASSWORD                                                        registry, credentials, registry_credentials
#   KEYCLOAK_ADMIN_PASSWORD, KEYCLOAK_CLIENT_SECRET, KEYCLOAK_USER_PASSWORD  registry, registry_credentials
#   VAULT_TOKEN                                                              credentials, registry_credentials
#
# Optional env vars:
#   RELEASE (default rc)   NAMESPACE (default sunbird-rc)   TIMEOUT (default 15m, dev 30m)
#   SKIP_TEST=yes          install dev without running the tests
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHART="$SCRIPT_DIR/sunbird-rc"
RELEASE="${RELEASE:-rc}"
NAMESPACE="${NAMESPACE:-sunbird-rc}"
ENVIRONMENT=""
MODE=""
VALUES_FILE=""

log()  { echo -e "\033[1;34m==>\033[0m $*"; }
ok()   { echo -e "\033[1;32m  ✓\033[0m $*"; }
warn() { echo -e "\033[1;33m  !\033[0m $*"; }
die()  { echo -e "\033[1;31mERROR:\033[0m $*" >&2; exit 1; }

[[ -f "$CHART/Chart.yaml" ]] || die "chart not found: $CHART/Chart.yaml"

# The value of "key:" in a values file (first match), without quotes or comments
value_of() {
  sed -n "s/^[[:space:]]*$1:[[:space:]]*\"\{0,1\}\([^\"#[:space:]]*\)\"\{0,1\}.*/\1/p" "$2" | head -1
}

# -----------------------------------------------------------------------------
# Arguments: environment and mode
# -----------------------------------------------------------------------------
parse_target() {
  ENVIRONMENT="${1:-}"
  case "$ENVIRONMENT" in
    dev)  VALUES_FILE="$SCRIPT_DIR/environments/dev/values-trial.yaml";  TIMEOUT="${TIMEOUT:-30m}" ;;
    prod) VALUES_FILE="$SCRIPT_DIR/environments/prod/global-values.yaml"; TIMEOUT="${TIMEOUT:-15m}" ;;
    "")   die "say which environment and what to install, e.g. ./install.sh dev registry_credentials" ;;
    *)    die "unknown environment '$ENVIRONMENT' (dev | prod)" ;;
  esac
  # MODE is the chart's values file: values-registry, values-credentials or values-registry-credentials
  case "${2:-}" in
    registry)    MODE=registry ;;
    credentials) MODE=credentials ;;
    registry_credentials) MODE=registry-credentials ;;
    "") die "say what to install: ./install.sh $ENVIRONMENT <registry|credentials|registry_credentials>" ;;
    *)  die "unknown choice '$2' (registry | credentials | registry_credentials)" ;;
  esac
}

# -----------------------------------------------------------------------------
# Checks
# -----------------------------------------------------------------------------
check_tools() {
  log "Checking tools"
  for t in helm kubectl; do
    command -v "$t" >/dev/null 2>&1 || die "$t is not installed (see the Kubernetes page of the docs, Before you start)"
  done
  ok "helm $(helm version --short 2>/dev/null), kubectl present"
}

check_files() {
  log "Checking values files"
  for f in "$CHART/values-$MODE.yaml" "$SCRIPT_DIR/images.yaml" "$VALUES_FILE"; do
    [[ -f "$f" ]] || die "missing $f"
  done
  ok "values-$MODE.yaml, images.yaml, ${VALUES_FILE#"$SCRIPT_DIR"/}"
}

# any <REQUIRED ...> placeholder still present (comments are ignored)
check_required() {
  log "Checking required values"
  local left
  left="$(grep -n '<REQUIRED' "$VALUES_FILE" | grep -vE '^[0-9]+:[[:space:]]*#' || true)"
  if [[ -n "$left" ]]; then
    echo "$left" | sed 's/^/    /'
    die "replace the <REQUIRED ...> values above in ${VALUES_FILE#"$SCRIPT_DIR"/}"
  fi
  ok "all required values set"
}

check_cluster() {
  log "Checking cluster access (context: $(kubectl config current-context 2>/dev/null || echo none))"
  kubectl version --request-timeout=15s >/dev/null 2>&1 \
    || die "cannot reach the cluster. Check: kubectl config current-context"
  ok "cluster reachable"

  # the Sunbird RC images are built for amd64 only, and the chart places its pods on amd64 nodes
  local amd64
  amd64="$(kubectl get nodes -l kubernetes.io/arch=amd64 -o name 2>/dev/null | wc -l | tr -d ' ')"
  [[ "$amd64" -gt 0 ]] || die "no amd64 (x86_64) nodes in the cluster: the Sunbird RC images run on amd64 only"
  ok "$amd64 amd64 node(s)"

  local missing=0 check checks="create deployments|create services|create secrets|create configmaps|create jobs"
  [[ "$ENVIRONMENT" == dev ]] && checks="$checks|create statefulsets|create persistentvolumeclaims"
  [[ "$ENVIRONMENT" == prod ]] && checks="$checks|create ingresses|create poddisruptionbudgets"
  local IFS='|'
  for check in $checks; do
    # shellcheck disable=SC2086
    if (IFS=' '; kubectl auth can-i $check -n "$NAMESPACE" >/dev/null 2>&1); then
      ok "can $check in $NAMESPACE"
    else
      warn "NOT allowed: $check in $NAMESPACE"; missing=1
    fi
  done
  [[ $missing -eq 0 ]] || die "missing permissions in namespace $NAMESPACE (ask your cluster admin)"

  if [[ "$ENVIRONMENT" == dev ]]; then
    # capture first: "grep -q" + pipefail would report a false failure
    local sc_list
    sc_list="$(kubectl get storageclass 2>/dev/null || true)"
    if echo "$sc_list" | grep -q '(default)'; then
      ok "default StorageClass: $(echo "$sc_list" | awk '/\(default\)/{print $1}')"
    else
      warn "no default StorageClass found - the database volume may stay Pending"
    fi
  fi
}

# prod: the Secret with the passwords, from environment variables (or one that already exists)
prepare_secret() {
  [[ "$ENVIRONMENT" == prod ]] || return 0
  local secret
  secret="$(value_of existingSecret "$VALUES_FILE")"
  [[ -n "$secret" ]] || die "secrets.existingSecret is empty in ${VALUES_FILE#"$SCRIPT_DIR"/}: name the Secret for the passwords"
  log "Checking passwords (Secret '$secret' in namespace '$NAMESPACE')"

  local keys=("postgres-password:POSTGRES_PASSWORD")
  if [[ "$MODE" != credentials ]]; then
    keys+=("keycloak-admin-password:KEYCLOAK_ADMIN_PASSWORD" "keycloak-client-secret:KEYCLOAK_CLIENT_SECRET"
           "keycloak-user-password:KEYCLOAK_USER_PASSWORD")
  fi
  [[ "$MODE" != registry ]] && keys+=("vault-token:VAULT_TOKEN")

  local args=() missing=() pair key var
  for pair in "${keys[@]}"; do
    key="${pair%%:*}"; var="${pair#*:}"
    if [[ -n "${!var:-}" ]]; then args+=(--from-literal="$key=${!var}"); else missing+=("$var"); fi
  done

  if [[ ${#missing[@]} -eq 0 ]]; then
    kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
    kubectl -n "$NAMESPACE" create secret generic "$secret" "${args[@]}" --dry-run=client -o yaml \
      | kubectl apply -f - >/dev/null
    ok "Secret '$secret' created or updated from the environment variables"
  elif kubectl -n "$NAMESPACE" get secret "$secret" >/dev/null 2>&1; then
    ok "Secret '$secret' already exists - using it"
  else
    for var in "${missing[@]}"; do echo "    export $var='...'"; done
    die "Secret '$secret' does not exist: set the passwords above as environment variables and run this again"
  fi
}

# A first install that failed cannot be upgraded cleanly. Remove the failed
# release first. Data is safe: the database volume (PVC) and your Secret are kept.
handle_failed_release() {
  local st rev
  # "|| true": no release yet -> helm status fails; must not stop the script (set -e + pipefail)
  st="$(helm status "$RELEASE" -n "$NAMESPACE" 2>/dev/null | awk '/^STATUS:/{print $2}' || true)"
  rev="$(helm status "$RELEASE" -n "$NAMESPACE" 2>/dev/null | awk '/^REVISION:/{print $2}' || true)"
  [[ -z "$st" ]] && return 0
  case "$st" in
    failed)
      if [[ "$rev" == "1" ]]; then
        warn "previous first install of '$RELEASE' failed - removing it before reinstalling"
        warn "kept: the database volume (PVC) and your Secret"
        helm uninstall "$RELEASE" -n "$NAMESPACE" --wait >/dev/null
        ok "failed release removed"
      fi
      ;;
    pending-install|pending-upgrade|pending-rollback)
      die "release '$RELEASE' is stuck in '$st'. If no install is running, run: helm uninstall $RELEASE -n $NAMESPACE   (data is kept)"
      ;;
  esac
}

values_args() {
  echo -f "$CHART/values-$MODE.yaml" -f "$SCRIPT_DIR/images.yaml" -f "$VALUES_FILE"
}

# -----------------------------------------------------------------------------
# Commands
# -----------------------------------------------------------------------------
cmd_template() {
  parse_target "$@"
  check_tools; check_files; check_required
  log "Linting chart"
  # shellcheck disable=SC2046
  helm lint "$CHART" $(values_args)
  local out="$SCRIPT_DIR/rendered.yaml"
  log "Rendering manifests -> $out"
  # shellcheck disable=SC2046
  helm template "$RELEASE" "$CHART" -n "$NAMESPACE" $(values_args) > "$out"
  ok "rendered $(grep -c '^kind:' "$out") resources (dev's contain its test passwords - do not commit rendered.yaml)"
}

cmd_install() {
  parse_target "$@"
  check_tools; check_files; check_required; check_cluster; prepare_secret

  handle_failed_release

  log "Installing release '$RELEASE' ($2, $ENVIRONMENT) in namespace '$NAMESPACE'"
  log "The first install takes a few minutes: pulling the images, Keycloak creating its tables"
  # shellcheck disable=SC2046
  helm upgrade --install "$RELEASE" "$CHART" \
    --namespace "$NAMESPACE" --create-namespace \
    $(values_args) \
    --timeout "$TIMEOUT"

  ok "helm release applied"
  wait_for_rollout
  cmd_status

  # dev: test the install once every pod is ready (prod: only when asked, the tests create sample records)
  local tests_failed=false
  if [[ "$ENVIRONMENT" == dev && "${SKIP_TEST:-}" != yes ]]; then
    if [[ "$ROLLOUT_OK" == true ]]; then
      log "Every pod is ready: testing the install"
      cmd_test "$@" || tests_failed=true
    else
      warn "not every pod is ready, so the tests were skipped. Once they are: ./install.sh test dev $2"
    fi
  fi
  next_steps "$@"
  if [[ "$tests_failed" == true ]]; then
    die "installed, but some tests failed (see above). Run them again with: ./install.sh test dev $2"
  fi
  # Exit non-zero when the pods didn't all come up, so CI (GitHub Actions) doesn't show a broken deploy as green.
  # Nothing is undone: the release stays and the pods keep starting.
  if [[ "$ROLLOUT_OK" != true ]]; then
    local then_run="./install.sh test $ENVIRONMENT $2"
    [[ "$ENVIRONMENT" == prod ]] && then_run="CONFIRM=yes $then_run"
    die "installed, but not every pod is ready yet. Check: ./install.sh status   Once they are: $then_run"
  fi
}

# wait until new pods of every deployment / statefulset are ready, then the Keycloak setup Job
ROLLOUT_OK=true
wait_for_rollout() {
  log "Waiting for pods to roll out (max $TIMEOUT each)"
  local r
  for r in $(kubectl get deploy,statefulset -n "$NAMESPACE" -l "app.kubernetes.io/instance=$RELEASE" -o name 2>/dev/null); do
    if kubectl rollout status "$r" -n "$NAMESPACE" --timeout="$TIMEOUT" >/dev/null 2>&1; then
      ok "${r#*/} ready"
    else
      warn "${r#*/} not ready yet (check: kubectl get pods -n $NAMESPACE)"; ROLLOUT_OK=false
    fi
  done
  if [[ "$MODE" != credentials ]]; then
    if kubectl wait --for=condition=complete job -l app.kubernetes.io/name=keycloak-init -n "$NAMESPACE" \
        --timeout="$TIMEOUT" >/dev/null 2>&1; then
      ok "keycloak-init done (admin-api client secret set)"
    else
      warn "keycloak-init not done yet (check: kubectl logs -l app.kubernetes.io/name=keycloak-init -n $NAMESPACE)"
      ROLLOUT_OK=false
    fi
  fi
}

cmd_status() {
  log "Release"
  helm status "$RELEASE" -n "$NAMESPACE" 2>/dev/null | awk '/^(STATUS|REVISION|LAST DEPLOYED):/' | sed 's/^/  /' \
    || warn "no release '$RELEASE' in namespace '$NAMESPACE'"

  log "Pods in $NAMESPACE"
  kubectl get pods -n "$NAMESPACE" -o wide || true

  if kubectl get jobs -n "$NAMESPACE" -l app.kubernetes.io/name=keycloak-init -o name 2>/dev/null | grep -q .; then
    log "Keycloak setup (sets the admin-api client's secret)"
    kubectl get jobs -n "$NAMESPACE" -l app.kubernetes.io/name=keycloak-init || true
  fi

  local ingress
  ingress="$(kubectl get ingress -n "$NAMESPACE" -o name 2>/dev/null || true)"
  if [[ -n "$ingress" ]]; then
    log "Public entry point (Ingress)"
    kubectl get ingress -n "$NAMESPACE" || true
  fi
}

next_steps() {
  log "Next"
  if [[ "$ENVIRONMENT" == dev ]]; then
    echo "  Reach the gateway from this machine:"
    echo "    kubectl -n $NAMESPACE port-forward svc/gateway 8080:80"
    echo "  then open http://localhost:8080 (test passwords: environments/dev/values-trial.yaml)"
    echo "  Run the tests any time:"
    echo "    ./install.sh test dev $2"
  else
    local host scheme
    host="$(value_of publicHost "$VALUES_FILE")"; scheme="$(value_of publicScheme "$VALUES_FILE")"
    echo "  Point the DNS record of $host to the Ingress ADDRESS above, then:"
    echo "    curl ${scheme:-https}://$host/registry/health     (Registry modes)"
    echo "  Check it end to end (creates sample records):"
    echo "    CONFIRM=yes ./install.sh test prod $2"
  fi
}

# -----------------------------------------------------------------------------
# Tests: the Docker Compose setups' example scripts (deploy/compose), run against this release through
# port-forwards. The passwords are read from the release's Secret, so dev and prod work the same way.
#   ./install.sh test <dev|prod> <registry|credentials|registry_credentials>
# -----------------------------------------------------------------------------
PF_PIDS=()
stop_port_forwards() {
  local p
  for p in ${PF_PIDS[@]+"${PF_PIDS[@]}"}; do kill "$p" 2>/dev/null || true; done
}

port_open() { python3 -c "import socket,sys; s=socket.socket(); s.settimeout(1); sys.exit(s.connect_ex(('127.0.0.1', $1)))"; }

free_port() { python3 -c "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1])"; }

# port_forward <service> <local port> <service port> <variable>: forwards the service to the local port, or to a free
# one when something else uses it, and sets <variable> to http://localhost:<the port>
port_forward() {
  local port="$2"
  if port_open "$port"; then
    port="$(free_port)"
    warn "local port $2 is in use: forwarding $1 to $port instead"
  fi
  kubectl -n "$NAMESPACE" port-forward "svc/$1" "$port:$3" >/dev/null 2>&1 &
  PF_PIDS+=($!)
  printf -v "$4" 'http://localhost:%s' "$port"
  local i
  for i in $(seq 30); do port_open "$port" && { ok "$1 -> localhost:$port"; return 0; }; sleep 1; done
  die "port-forward to $1 did not start (check: kubectl get pods -n $NAMESPACE)"
}

# a key of the release's Secret
secret_value() {
  kubectl get secret "$SECRET_NAME" -n "$NAMESPACE" -o go-template="{{index .data \"$1\"}}" \
    | python3 -c 'import base64,sys; print(base64.b64decode(sys.stdin.read()).decode())'
}

# run_test <name> <folder> <script> [VAR=value ...]
TEST_FAILED=""
run_test() {
  local name="$1" dir="$2" script="$3"; shift 3
  log "Test: $name ($script)"
  if (cd "$dir" && env "$@" python3 "$script"); then
    ok "$name passed"
  else
    warn "$name FAILED"; TEST_FAILED="$TEST_FAILED $name"
  fi
}

cmd_test() {
  parse_target "$@"
  check_tools
  command -v python3 >/dev/null 2>&1 || die "python3 is not installed (3.9 or later)"
  python3 -c 'import sys; sys.exit(sys.version_info < (3, 9))' || die "python3 is $(python3 --version 2>&1 | cut -d" " -f2): 3.9 or later is needed"
  ok "$(python3 --version)"

  local compose="$SCRIPT_DIR/../compose"
  [[ -f "$compose/registry/try.py" && -f "$compose/credentials/try.py" ]] \
    || die "the test scripts are in deploy/compose: get the whole deploy folder"
  helm status "$RELEASE" -n "$NAMESPACE" >/dev/null 2>&1 || die "release '$RELEASE' is not installed: run ./install.sh $ENVIRONMENT $2 first"

  if [[ "$ENVIRONMENT" == prod ]]; then
    warn "the tests create sample records, DIDs, schemas and credentials in this deployment"
    if [[ "${CONFIRM:-}" != yes ]]; then
      [[ -t 0 ]] || die "run with CONFIRM=yes to test prod"
      read -r -p "  Type yes to go on: " answer
      [[ "$answer" == yes ]] || die "stopped"
    fi
  fi

  SECRET_NAME="$RELEASE-secrets"
  [[ "$ENVIRONMENT" == prod ]] && SECRET_NAME="$(value_of existingSecret "$VALUES_FILE")"

  trap stop_port_forwards EXIT
  log "Port-forwards"
  local registry=false credentials=false
  [[ "$MODE" != credentials ]] && registry=true
  [[ "$MODE" != registry ]] && credentials=true
  local GATEWAY="" IDENTITY="" SCHEMA="" CREDENTIAL="" OID4VC=""
  if $registry; then port_forward gateway 8080 80 GATEWAY; fi
  if $credentials; then
    port_forward identity 3332 3332 IDENTITY; port_forward credential-schema 3333 3333 SCHEMA
    port_forward credential 3000 3000 CREDENTIAL; port_forward oid4vc-service 3400 3400 OID4VC
  fi
  local urls=(IDENTITY="$IDENTITY" SCHEMA="$SCHEMA" CREDENTIAL="$CREDENTIAL" OID4VC="$OID4VC")

  local client_secret="" signing=false
  if $registry; then
    client_secret="$(secret_value keycloak-client-secret)"
    [[ "$MODE" == registry-credentials ]] && signing=true
    run_test "Registry" "$compose/registry" try.py \
      KEYCLOAK_SECRET="$client_secret" KEYCLOAK_DEFAULT_USER_PASSWORD="$(secret_value keycloak-user-password)" \
      SIGNATURE_ENABLED="$signing" REGISTRY="$GATEWAY/registry" AUTH="$GATEWAY"
  fi
  if $credentials; then
    run_test "Credentials" "$compose/credentials" try.py "${urls[@]}"
    if $registry; then
      # with the Registry, the OID4VC service's issuer calls need a token from the release's Keycloak
      local token
      token="$(curl -sS "$GATEWAY/auth/realms/sunbird-rc/protocol/openid-connect/token" \
        -d grant_type=client_credentials -d client_id=admin-api --data-urlencode "client_secret=$client_secret" \
        | python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token", ""))')" || token=""
      [[ -n "$token" ]] || warn "no admin-api token from Keycloak (is keycloak-init done?)"
      run_test "OID4VC" "$compose/credentials" try-oid4vc.py "${urls[@]}" ISSUER_TOKEN="$token"
    else
      run_test "OID4VC" "$compose/credentials" try-oid4vc.py "${urls[@]}"
    fi
  fi

  echo
  if [[ -z "$TEST_FAILED" ]]; then
    echo -e "\033[1;32mALL TESTS PASSED\033[0m"
  else
    echo -e "\033[1;31mSOME TESTS FAILED:\033[0m$TEST_FAILED (see the output above)"
  fi
  stop_port_forwards; PF_PIDS=()
  [[ -z "$TEST_FAILED" ]]
}

# dev: removes the release and its namespace (test database, test passwords), so the next install starts clean.
# prod: removes the release only; your Secret is kept, and your Postgres and Vault are never touched.
cmd_uninstall() {
  case "${1:-}" in
    dev|prod) ;;
    *) die "say which environment: ./install.sh uninstall <dev|prod>" ;;
  esac
  check_tools
  # dev deletes the namespace: never one that holds the cluster's own things
  if [[ "$1" == dev ]]; then
    case "$NAMESPACE" in
      default|kube-*) die "won't delete namespace '$NAMESPACE': install dev in its own namespace (NAMESPACE=sunbird-rc)" ;;
    esac
  fi

  if ! helm status "$RELEASE" -n "$NAMESPACE" >/dev/null 2>&1; then
    if [[ "$1" == dev ]] && kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
      warn "no release '$RELEASE', but namespace '$NAMESPACE' is still there (from an earlier install)."
      warn "If it holds only a dev install, remove it with: kubectl delete namespace $NAMESPACE"
    fi
    die "no release '$RELEASE' in namespace '$NAMESPACE'"
  fi

  if [[ "$1" == prod ]]; then
    log "Uninstalling release '$RELEASE' from '$NAMESPACE'"
    helm uninstall "$RELEASE" -n "$NAMESPACE" --wait
    ok "release removed"
    warn "Kept on purpose: the namespace and your Secret. Your Postgres and Vault were not touched."
    return
  fi

  # dev deletes the whole namespace, so make sure it really is a dev install (Postgres and a dev-mode Vault in the
  # release, as environments/dev/values-trial.yaml sets) and not a production one.
  command -v python3 >/dev/null 2>&1 || die "python3 is not installed: it's needed to check this is a dev install"
  helm get values "$RELEASE" -n "$NAMESPACE" -o json | python3 -c '
import json, sys
v = json.load(sys.stdin) or {}
sys.exit(0 if (v.get("vault") or {}).get("dev") is True and (v.get("postgresql") or {}).get("enabled") is True else 1)' \
    || die "release '$RELEASE' is not a dev install (no in-release Postgres and dev Vault): use ./install.sh uninstall prod"

  log "Uninstalling dev release '$RELEASE' and deleting namespace '$NAMESPACE'"
  warn "this deletes everything in '$NAMESPACE', including the test database"
  helm uninstall "$RELEASE" -n "$NAMESPACE" --wait
  ok "release removed"
  kubectl delete namespace "$NAMESPACE" --wait=true >/dev/null
  ok "namespace '$NAMESPACE' deleted: the next ./install.sh dev ... starts clean"
}

usage() {
  # print the header comment block
  awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"
}

CMD="${1:-}"; [[ $# -gt 0 ]] && shift
case "$CMD" in
  dev|prod)  cmd_install "$CMD" "$@" ;;
  template)  cmd_template "$@" ;;
  test)      cmd_test "$@" ;;
  status)    check_tools; cmd_status ;;
  uninstall) cmd_uninstall "$@" ;;
  *)         usage; exit 1 ;;
esac
