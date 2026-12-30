#!/usr/bin/env bash
# Not a test of the chart: it characterises upstream. Task never expires a drms registration (AGENTS.md,
# "Shyft invariants"), and the chart README advises against spot nodes because of it. This shows what a dead
# registration costs and checks that restarting task clears it. If task never tries the dead drms, inspect
# the logs and upstream behaviour before interpreting the result.
#
# Six extra model runs, about two minutes. Run it after a Shyft bump: `mise run upstream-drms`.
# shellcheck source=hack/lib.sh
source "$(dirname "$0")/lib.sh"
use_namespace shyft-e2e-drms-dead

scale 1
wait_registered 1

log "a registration of a dead drms: runs still finish, task keeps retrying it"
since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
register_unreachable_drms
start=$SECONDS
for _ in 1 2 3; do model_run; done
tries=$(unreachable_since "$since" "$UNREACHABLE_DRMS") || fail "could not read task logs after registering the unreachable drms"
[ "$tries" -gt 0 ] || fail "task never tried the dead drms, or the expected log message changed"
echo "3 runs finished in $((SECONDS - start)) s; task tried the dead drms $tries times (about 2 s each)"

log "restarting task is what clears it: the live drms registers again within 5 s"
k delete pod "$(core_pod)" --wait >/dev/null
k rollout status "statefulset/${RELEASE}-core" --timeout "$HELM_TIMEOUT" >/dev/null
since=$(date -u +%Y-%m-%dT%H:%M:%SZ)
for _ in 1 2 3; do model_run; done
tries=$(unreachable_since "$since") || fail "could not read task logs after the restart"
[ "$tries" = 0 ] || fail "task still tries the dead drms after a restart"
echo "3 runs, task tried no dead drms"

log "PASS drms dead registration"
