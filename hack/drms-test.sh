#!/usr/bin/env bash
# drms scales by replicas: every replica registers with task and takes work, and a replica that is scaled
# away unregisters. What a dead registration costs is upstream behaviour, not the chart's: that is
# hack/drms-dead-registration.sh, outside `mise run e2e`.
# shellcheck source=hack/lib.sh
source "$(dirname "$0")/lib.sh"
use_namespace shyft-e2e-drms

log "2 drms"
scale 2
wait_registered 2
[ "$(k get pods -l app.kubernetes.io/component=drms -o jsonpath='{.items[*].spec.nodeName}' | tr ' ' '\n' | sort -u | wc -l | tr -d ' ')" = 2 ] ||
  fail "the 2 drms are on the same node: the spread constraint did nothing"

log "scale up to 3: task hands work to each of them in turn"
scale 3
wait_registered 3
pods=$(drms_pods | sort -u)
count=$(awk 'NF { n++ } END { print n+0 }' <<<"$pods")
[ "$count" = 3 ] || fail "expected three distinct running drms before the model runs, saw $count"
for _ in 1 2 3; do model_run; done
after=$(drms_pods | sort -u)
[ "$after" = "$pods" ] || fail "the drms pod set changed during the model runs"
for pod in $pods; do
  logs=$(k logs "$pod") || fail "could not read logs for $pod"
  [[ "$logs" == *'Extract attr'* ]] || fail "$pod took no run: it is not in task's queue, or cannot reach dtss"
done
echo "all 3 drms took a run and stored statistics in dtss"

log "scale down to 1: the two that leave unregister, so task never tries them again"
since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
scale 1
wait_registered 1
for _ in 1 2 3; do model_run; done
tries=$(unreachable_since "$since") || fail "could not read task logs after scale-down"
[ "$tries" = 0 ] || fail "task still tries a drms that was scaled away"
echo "3 runs on the remaining drms, task tried no dead one"

log "validate the log check: an unreachable registration must produce the expected task message"
# Use a later timestamp than the completed scale-down check, even at one-second timestamp precision.
sleep 1
since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
register_unreachable_drms
for _ in 1 2 3; do
  model_run
  tries=$(unreachable_since "$since" "$UNREACHABLE_DRMS") || fail "could not read task logs for the positive control"
  [ "$tries" = 0 ] || break
done
[ "$tries" -gt 0 ] || fail "the unreachable registration produced no matching task log in the control window"

log "PASS drms"
