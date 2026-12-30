#!/usr/bin/env bash
# Exercise the real Bash callers without a cluster. The kind guard runs against the stub too.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .tmp
TEST_DIR=$(mktemp -d "$PWD/.tmp/drms-logs.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
export TEST_DIR KIND_CLUSTER=log-test KIND_NODE_IMAGE=kindest/node:v0.0.0
export PATH="$TEST_DIR:$PATH"

# Only the test clock advances. The scenarios still call their own sleep unchanged.
sleep() { SECONDS=$((SECONDS + 10)); }
export -f sleep

cat >"$TEST_DIR/kubectl" <<'BASH'
#!/usr/bin/env bash
set -eu
case "$*" in
  'config current-context') echo kind-log-test ;;
  'get --raw /version') echo '{"gitVersion":"v0.0.0"}' ;;
  'delete namespace '*|'create namespace '*) ;;
  '--namespace '*' get pods '*)
    if [[ "$*" == *nodeName* ]]; then
      echo 'node-a node-b'
    else
      replicas=$(cat "$TEST_DIR/replicas")
      if [ "$replicas" = 3 ] && [ "$TEST_MODE" = missing-worker ] && [ -f "$TEST_DIR/ran-model" ]; then
        replicas=2
      fi
      for ((n=1; n <= replicas; n++)); do echo "pod/worker-$n"; done
    fi ;;
  '--namespace '*' logs shyft-hydrology-core-0 '*)
    case "$TEST_MODE" in
      matches) printf '%s\n' 'Failed to connect to drms client' other 'Failed to connect to drms client' ;;
      empty-error) echo 'test log read failed' >&2; exit 1 ;;
      partial) echo 'Failed to connect to drms client 10.255.255.1:1, retrying'; echo 'test log read failed' >&2; exit 1 ;;
      control|wrong-worker)
        if [ -f "$TEST_DIR/registered" ]; then
          address=10.255.255.1:1
          if [ "$TEST_MODE" = wrong-worker ]; then address=10.255.255.2:1; fi
          echo "Failed to connect to drms client $address, retrying"
        fi ;;
    esac ;;
  '--namespace '*' logs pod/worker-'*)
    case "$TEST_MODE" in
      recover|timeout)
        reads=$(cat "$TEST_DIR/reads")
        reads=$((reads + 1))
        echo "$reads" >"$TEST_DIR/reads"
        if [ "$TEST_MODE" = timeout ] || [ "$reads" -eq 3 ]; then
          echo 'Successfully registered'; echo 'test worker disappeared' >&2; exit 1
        fi ;;
      *) printf '%s\n' 'Successfully registered' 'Extract attr' ;;
    esac ;;
  '--namespace '*' rollout status '*) ;;
  '--namespace '*' exec -i '*) touch "$TEST_DIR/registered" ;;
  *) echo "Unexpected kubectl: $*" >&2; exit 2 ;;
esac
BASH

cat >"$TEST_DIR/helm" <<'BASH'
#!/usr/bin/env bash
set -eu
if [ "$1" = test ]; then touch "$TEST_DIR/ran-model"; fi
for arg; do
  case "$arg" in drms.replicaCount=*) echo "${arg#*=}" >"$TEST_DIR/replicas" ;; esac
done
BASH
chmod +x "$TEST_DIR/kubectl" "$TEST_DIR/helm"

check_failure() {
  local diagnostic=$1 status=0
  shift
  failure_output=$("$@" 2>&1) || status=$?
  if [[ "$status" != 1 || "$failure_output" != *"$diagnostic"* || "$failure_output" == *'Unexpected kubectl:'* ]]; then
    printf 'Expected failure with "%s": %s (exit %s)\n%s\n' "$diagnostic" "$*" "$status" "$failure_output" >&2
    exit 1
  fi
}

check_read_failure() {
  local namespace=$1 diagnostic=$2 script=$3
  check_failure "FAIL: $diagnostic" bash "$script"
  [[ "$failure_output" == *'test log read failed'* && "$failure_output" == *"namespace $namespace kept for diagnostics"* ]] ||
    { printf '%s\n' "$failure_output" >&2; exit 1; }
}

export TEST_MODE=empty
count=$(bash -euo pipefail -c 'source hack/lib.sh; NS=test; unreachable_since 1970-01-01T00:00:00Z')
[ "$count" = 0 ]
TEST_MODE=matches
count=$(bash -euo pipefail -c 'source hack/lib.sh; NS=test; unreachable_since 1970-01-01T00:00:00Z')
[ "$count" = 2 ]

for TEST_MODE in empty-error partial; do
  check_read_failure shyft-e2e-drms 'could not read task logs after scale-down' hack/drms-test.sh
  check_read_failure shyft-e2e-drms-dead 'could not read task logs after registering the unreachable drms' \
    hack/drms-dead-registration.sh
done

TEST_MODE=recover
echo 1 >"$TEST_DIR/replicas"
echo 0 >"$TEST_DIR/reads"
bash -euo pipefail -c 'source hack/lib.sh; NS=test; wait_registered 1'
# The third poll fails before the original quiet interval can end. A fresh interval takes four polls.
[ "$(cat "$TEST_DIR/reads")" -eq 7 ]

TEST_MODE='timeout'
echo 0 >"$TEST_DIR/reads"
check_failure 'could not read logs for pod/worker-1: Successfully registered' \
  bash -euo pipefail -c 'source hack/lib.sh; NS=test; wait_registered 1'
[ "$(cat "$TEST_DIR/reads")" -gt 1 ]

TEST_MODE=empty
check_failure 'the unreachable registration produced no matching task log' bash hack/drms-test.sh
rm -f "$TEST_DIR/registered"
TEST_MODE=wrong-worker
check_failure 'the unreachable registration produced no matching task log' bash hack/drms-test.sh
rm -f "$TEST_DIR/registered" "$TEST_DIR/ran-model"
TEST_MODE=missing-worker
check_failure 'the drms pod set changed during the model runs' bash hack/drms-test.sh
TEST_MODE=control
bash hack/drms-test.sh >/dev/null
echo 'DRMS log regression checks passed'
