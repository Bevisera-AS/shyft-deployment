#!/usr/bin/env bash
# One core service that is down must not take the other seven with it. The core pod is the only endpoint of
# the Service, and a pod is Ready only when all its containers are: without publishNotReadyAddresses on the
# Service nothing would connect here, and the drms could not register with task.
# An upgrade that fixes the service must then replace the pod: without podManagementPolicy: Parallel on the
# StatefulSet, Kubernetes would wait for the pod that never became Ready ("forced rollback").
# shellcheck source=hack/lib.sh
source "$(dirname "$0")/lib.sh"
use_namespace shyft-e2e-service

base=$(yq .basePort "$CHART/values.yaml")
ready_containers() {
  k get pod "$(core_pod)" -o jsonpath='{range .status.containerStatuses[?(@.ready==true)]}{.name} {end}' 2>/dev/null || true
}

# The one way to hold a single service down with values alone: a memory limit it cannot start in. No --wait:
# this pod never becomes Ready.
log "install with a dstm that cannot start"
helm upgrade --install "$RELEASE" "$CHART" --namespace "$NS" --set tests.modelRun.enabled=true \
  --set core.resources.dstm.requests.memory=6Mi --set core.resources.dstm.limits.memory=6Mi >/dev/null
deadline=$((SECONDS + 300))
until [ "$(ready_containers | wc -w | tr -d ' ')" = 7 ]; do
  [ $SECONDS -lt $deadline ] || fail "expected 7 ready core containers, saw: $(ready_containers)"
  sleep 2
done
case " $(ready_containers)" in *" dstm "*) fail "dstm is ready: nothing is held down" ;; esac
[ "$(k get pod "$(core_pod)" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" = False ] ||
  fail "the core pod is Ready with dstm down"
echo "7 of 8 core containers are ready, so the pod is not Ready"

log "task and dtss answer through the Service, dstm does not"
expect connects "pod -> task, dstm down" probe app=probe "$RELEASE" "$base"
expect connects "pod -> dtss, dstm down" probe app=probe "$RELEASE" $((base + 10))
expect closed "pod -> dstm, which is down" probe app=probe "$RELEASE" $((base + 12))

# A model run, not wait_registered: only a run proves that the drms registered. The demo model needs no dstm.
log "the drms registers with task meanwhile, and runs a model"
model_run

# --reset-values: without it Helm would keep the 6Mi.
log "give dstm its memory back: the upgrade replaces the pod that never became Ready"
uid=$(k get pod "$(core_pod)" -o jsonpath='{.metadata.uid}')
# Helm's watcher can fail on the old pod's intentional CrashLoopBackOff before the controller replaces it.
# Apply the upgrade, then wait for Kubernetes to finish rolling out the new StatefulSet revision.
helm upgrade "$RELEASE" "$CHART" --namespace "$NS" --reset-values --wait=hookOnly --timeout "$HELM_TIMEOUT" >/dev/null
k rollout status "statefulset/${RELEASE}-core" --timeout "$HELM_TIMEOUT" >/dev/null
[ "$(k get pod "$(core_pod)" -o jsonpath='{.metadata.uid}')" != "$uid" ] || fail "the upgrade did not replace the core pod"
[ "$(ready_containers | wc -w | tr -d ' ')" = 8 ] || fail "expected 8 ready core containers, saw: $(ready_containers)"
expect connects "pod -> dstm" probe app=probe "$RELEASE" $((base + 12))

log "PASS service"
