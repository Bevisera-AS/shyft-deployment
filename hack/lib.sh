#!/usr/bin/env bash
# Shared by hack/*-test.sh: source it. Every test installs the chart into its own namespace on the kind
# cluster that `mise run kind-up` created, and removes the namespace when it passes.

set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CHART=${CHART:-charts/shyft-hydrology}
RELEASE=shyft-hydrology
HELM_TIMEOUT=${HELM_TIMEOUT:-600s}
cd "$ROOT"

log() { printf '\n--- %s\n' "$*"; }
fail() {
  printf '\nFAIL: %s\n' "$*" >&2
  exit 1
}

# The repo's kind cluster and nothing else: its kubeconfig, and hack/kind.sh's checks on the context and version.
export KUBECONFIG="$ROOT/.tmp/kubeconfig"
"$ROOT/hack/kind.sh" true

# use_namespace <name> [pod security level]: start from an empty namespace. It is deleted when the test
# passes and kept when it fails, so `mise run dump` can collect it. With a level (e.g. restricted), Kubernetes
# rejects every pod in it that does not meet that Pod Security Standard.
use_namespace() {
  NS=$1
  kubectl delete namespace "$NS" --ignore-not-found --wait >/dev/null
  kubectl create namespace "$NS" >/dev/null
  if [ -n "${2:-}" ]; then
    kubectl label namespace "$NS" "pod-security.kubernetes.io/enforce=$2" >/dev/null
  fi
  trap cleanup EXIT
}
cleanup() {
  local rc=$?
  if [ "$rc" -eq 0 ]; then
    kubectl delete namespace "$NS" --wait=false >/dev/null
  else
    echo "namespace $NS kept for diagnostics"
  fi
}

k() { kubectl --namespace "$NS" "$@"; }

# install [chart dir] [helm args…]: install or upgrade the release and wait until it is ready.
install() {
  local chart=$1
  shift
  helm upgrade --install "$RELEASE" "$chart" --namespace "$NS" --wait --timeout "$HELM_TIMEOUT" "$@" >/dev/null
}

# The chart's own tests. The model-run test seeds the demo model and adds one case per call.
helm_test() { helm test "$RELEASE" --namespace "$NS" --timeout "$HELM_TIMEOUT" "$@" >/dev/null; }
model_run() { helm_test --filter "name=${RELEASE}-test-model-run"; }

core_pod() { echo "${RELEASE}-core-0"; }

# What the databases hold, as one line of JSON. Runs inside the core pod, against localhost.
fingerprint() { k exec -i "$(core_pod)" -c task -- python3 - <"$ROOT/hack/fingerprint.py"; }
persistence_fixture() { k exec -i "$(core_pod)" -c task -- python3 - "$1" <"$ROOT/hack/persistence-fixture.py"; }
expect_fingerprint() {
  local before=$1 stage=$2 after
  after=$(fingerprint) || fail "could not read persisted data $stage"
  [ "$after" = "$before" ] || fail "data changed $stage"
}

# image: the Shyft image the chart deploys. Probe pods use it too: it is already on the nodes and has Python.
image() { "$ROOT/hack/image.sh"; }

# probe <pod name> <labels> <host> <port>: run a throwaway pod that opens one TCP connection, and print how
# that ended:
#   connects
#   blocked   no answer in 5 seconds. That is what a NetworkPolicy does: Calico drops the packets
#   closed    refused: nothing listens on that port, or the Service has no endpoint to send it to
# Any other end (a name that does not resolve, a probe that crashed) fails the test, and the probe pod stays
# for its log.
probe() {
  local name=$1 labels=$2 host=$3 port=$4
  k delete pod "$name" --ignore-not-found --wait >/dev/null
  k run "$name" --image "$(image)" --image-pull-policy IfNotPresent --restart Never --labels "$labels" \
    --command -- python3 -c "
import socket, sys
s = socket.socket()
s.settimeout(5)
try:
    s.connect(('$host', $port))
except TimeoutError as e:
    print('no answer:', e)
    sys.exit(3)
except ConnectionRefusedError as e:
    print('refused:', e)
    sys.exit(4)
print('connected')
" >/dev/null
  local phase code deadline=$((SECONDS + 90))
  while :; do
    phase=$(k get pod "$name" -o jsonpath='{.status.phase}')
    case "$phase" in Succeeded | Failed) break ;; esac
    [ $SECONDS -lt $deadline ] || break
    sleep 1
  done
  code=$(k get pod "$name" -o jsonpath='{.status.containerStatuses[0].state.terminated.exitCode}')
  case "$phase:$code" in
    Succeeded:0) echo connects ;;
    Failed:3) echo blocked ;;
    Failed:4) echo closed ;;
    *) fail "probe pod $name ended in phase '$phase' with exit code '$code': $(k logs "$name" --tail 5 2>&1)" ;;
  esac
  k delete pod "$name" --wait=false >/dev/null
}

# expect <connects|blocked|closed> <what it shows> <probe arguments…>
expect() {
  local want=$1 what=$2 got
  shift 2
  got=$(probe "$@")
  [ "$got" = "$want" ] || fail "$what: expected '$want', got '$got'"
  echo "ok  $what: $got"
}

# --- drms helpers, for drms-test.sh and drms-dead-registration.sh

UNREACHABLE_DRMS=10.255.255.1:1
drms_pods() { k get pods -l app.kubernetes.io/component=drms -o name --field-selector=status.phase=Running "$@"; }

log_count() { awk -v event="$1" 'index($0, event) { n++ } END { print n+0 }'; }

# Task has no API that lists its drms, so their logs have to do. A drms says "Successfully registered" only
# when that happens in its first 10 seconds. Later it registers silently, and only its failures show: "Failed
# to register", every 5 to 11 seconds (measured on kind). So the drms count as registered when each said so,
# or when the same pods have logged no new failure for 25 seconds. Task says so when a drms is unreachable.
# That makes this a wait, not a proof: a drms that logs nothing at all passes too. Follow it with a model_run.
wait_registered() {
  local want=$1 pod pods logs n=0 said=0 fails=0 poll_ok last_error=''
  local seen='' quiet=$SECONDS deadline=$((SECONDS + 120))
  while [ "$SECONDS" -lt "$deadline" ]; do
    n=0 said=0 fails=0
    poll_ok=true
    if pods=$(drms_pods --request-timeout="$((deadline - SECONDS))s" 2>&1); then
      for pod in $pods; do
        n=$((n + 1))
        [ "$SECONDS" -lt "$deadline" ] || break
        if ! logs=$(k logs "$pod" --request-timeout="$((deadline - SECONDS))s" 2>&1); then
          last_error="could not read logs for $pod: $logs"
          poll_ok=false
          break
        fi
        if [[ "$logs" == *'Successfully registered'* ]]; then said=$((said + 1)); fi
        fails=$((fails + $(log_count 'Failed to register' <<<"$logs")))
      done
    else
      last_error="could not list drms pods: $pods"
      poll_ok=false
    fi
    [ "$SECONDS" -lt "$deadline" ] || break
    if [ "$poll_ok" = true ] && [ "$n" = "$want" ]; then
      [ "$said" = "$want" ] && return 0
      if [ "$pods $fails" != "$seen" ]; then
        seen="$pods $fails"
        quiet=$SECONDS
      elif [ $((SECONDS - quiet)) -ge 25 ]; then
        return 0
      fi
    else
      seen=''
    fi
    sleep 2
  done
  fail "expected $want registered drms: last poll saw $n pods, $said said so, $fails failed registrations${last_error:+; $last_error}"
}
unreachable_since() {
  local logs marker='Failed to connect to drms client'
  if [ -n "${2:-}" ]; then marker+=" $2,"; fi
  logs=$(k logs "$(core_pod)" -c task --since-time "$1") || return
  log_count "$marker" <<<"$logs"
}
scale() {
  install "$CHART" --set tests.modelRun.enabled=true --set drms.replicaCount="$1"
  k rollout status "deployment/${RELEASE}-drms" --timeout "$HELM_TIMEOUT" >/dev/null
}
# task <python>: run a few lines against task from inside the core pod.
task() {
  k exec -i "$(core_pod)" -c task -- python3 -c "
from hydrology.service.config import HydroServiceConfig
from hydrology.task.fx import register_drms_node, unregister_drms_node
tc = HydroServiceConfig().task.client()
$1"
}

register_unreachable_drms() {
  task "assert register_drms_node(tc, '$UNREACHABLE_DRMS'), 'could not register the unreachable drms'"
}
