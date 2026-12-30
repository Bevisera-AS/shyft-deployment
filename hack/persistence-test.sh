#!/usr/bin/env bash
# Requirement: the databases survive a pod restart, a chart upgrade, and uninstall + reinstall.
# The data is the demo model plus the results of real model runs, read back from all the stores.
# shellcheck source=hack/lib.sh
source "$(dirname "$0")/lib.sh"
# The namespace enforces the restricted Pod Security Standard: the chart's pods, test pods included, comply.
use_namespace shyft-e2e-persistence restricted

# Upgrade from the newest release: what users run. chart-releaser tags each one `<chart>-<version>`, and on a
# release run origin/master is the commit under test, so only the tag gives the previous version. Without a
# tag (a clone without tags), from origin/master; without that, from the working tree itself.
chart=$(yq .name "$CHART/Chart.yaml")
version=$(yq .version "$CHART/Chart.yaml")
from=$CHART
ref=$(git tag --list "${chart}-*" --sort=-v:refname | grep -vx "${chart}-${version}" | head -n 1 || true)
if [ -z "$ref" ] && git cat-file -e "origin/master:$CHART/Chart.yaml" 2>/dev/null; then
  ref=origin/master
fi
if [ -n "$ref" ]; then
  from=.tmp/chart-from-release
  rm -rf "$from" && mkdir -p "$from"
  git archive "$ref" "$CHART" | tar -x -C "$from" --strip-components 2
  log "install the chart from $ref ($(yq .version "$from/Chart.yaml"))"
else
  log "install the working tree (no release tag and no origin/master, so the upgrade below is from the same chart)"
fi
install "$from" --set tests.modelRun.enabled=true
helm_test
persistence_fixture seed-stm
log "running image before the upgrade"
k get pod "$(core_pod)" -o jsonpath='{.spec.containers[0].image}{" "}{.status.containerStatuses[*].imageID}{"\n"}'
before=$(fingerprint)
echo "$before"

log "restart: delete the core pod"
uid=$(k get pod "$(core_pod)" -o jsonpath='{.metadata.uid}')
k delete pod "$(core_pod)" --wait >/dev/null
k rollout status "statefulset/${RELEASE}-core" --timeout "$HELM_TIMEOUT" >/dev/null
[ "$(k get pod "$(core_pod)" -o jsonpath='{.metadata.uid}')" != "$uid" ] || fail "the core pod was not replaced"
[ "$(fingerprint)" = "$before" ] || fail "data changed across a pod restart"
echo "same data after the restart"

log "the new task has an empty drms registry: the drms must register again, or this run never starts"
model_run
before=$(fingerprint)

# Up to 0.0.5 the StatefulSet had another podManagementPolicy, and Kubernetes lets no upgrade change that
# field. So the StatefulSet goes, its pod and claim stay, and the upgrade creates it again. Remove this once
# the newest release has the chart's policy.
if [ "$(k get statefulset "${RELEASE}-core" -o jsonpath='{.spec.podManagementPolicy}')" != Parallel ]; then
  log "delete the StatefulSet and keep its pod: podManagementPolicy cannot change in place"
  k delete statefulset "${RELEASE}-core" --cascade=orphan >/dev/null
fi

log "upgrade to the working tree ($(yq .version "$CHART/Chart.yaml")), with a pod template change that forces a restart"
uid=$(k get pod "$(core_pod)" -o jsonpath='{.metadata.uid}')
install "$CHART" --set tests.modelRun.enabled=true --set-string core.podAnnotations.e2e=upgraded
[ "$(k get pod "$(core_pod)" -o jsonpath='{.metadata.uid}')" != "$uid" ] || fail "the upgrade did not replace the core pod"
[ "$(fingerprint)" = "$before" ] || fail "data changed across a chart upgrade"
echo "same data after the upgrade"

log "the upgraded core uses the preloaded chart pin"
expected=$(image)
pod=$(k get pod "$(core_pod)" -o json)
node=$(yq -p json '.spec.nodeName' <<<"$pod")
pod_uid=$(yq -p json '.metadata.uid' <<<"$pod")
configured_images=$(yq -p json '.spec.containers[].image' <<<"$pod")
[ -n "$configured_images" ] || fail "the upgraded core did not report configured images"
while IFS= read -r configured; do
  [ "$configured" = "$expected" ] || fail "the upgraded core uses $configured instead of $expected"
done <<<"$configured_images"
image_ids=$(yq -p json '.status.containerStatuses[].imageID' <<<"$pod")
[ -n "$image_ids" ] || fail "the upgraded core did not report image IDs"
pin_config=$(docker exec "$node" crictl inspecti "$expected" | yq -p json -e '.status.id')
# CRI may report a manifest or the image config ID. Resolve the reported ID through the same node's CRI
# when it is not the pin itself (e.g. an index that selects a platform manifest).
while IFS= read -r running; do
  if [ "${running##*@}" != "${expected##*@}" ]; then
    running_config=$(docker exec "$node" crictl inspecti "${running#*://}" | yq -p json -e '.status.id')
    [ "$running_config" = "$pin_config" ] || fail "running $running does not match $expected on $node"
  fi
  echo "running $expected as $running"
done < <(sort -u <<<"$image_ids")
events=$(k get events --field-selector "involvedObject.uid=$pod_uid,reason=Pulled" -o json)
event_messages=$(yq -p json '.items[].message' <<<"$events")
[[ "$event_messages" == *"Container image \"$expected\" already present on machine"* ]] ||
  fail "expected a preloaded image event for $expected on $node; run mise run load-image before e2e: $event_messages"

helm_test
before=$(fingerprint)

log "uninstall keeps the claim; reinstall finds the data"
helm uninstall "$RELEASE" --namespace "$NS" --wait >/dev/null
k get persistentvolumeclaim "var-$(core_pod)" >/dev/null || fail "helm uninstall removed the claim"
install "$CHART" --set tests.modelRun.enabled=true
[ "$(fingerprint)" = "$before" ] || fail "data changed across uninstall and reinstall"
echo "same data after the reinstall"

log "control: the comparison must detect a swap of two values with the same length and sum"
persistence_fixture swap-discharge
swapped=$(fingerprint)
before_discharge=$(yq -p json -o json '.discharge' <<<"$before")
swapped_discharge=$(yq -p json -o json '.discharge' <<<"$swapped")
[ "$swapped_discharge" != "$before_discharge" ] || fail "the fingerprint missed the swapped discharge samples"

log "dry-run an upgrade with a stored image override"
override_release="$RELEASE-image-override"
saved=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
replacement=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
repo=$(yq .image.repository "$CHART/values.yaml")
# The synthetic digest is never pulled. This release only supplies saved values for the server dry-runs.
helm install "$override_release" "$from" --namespace "$NS" --wait=hookOnly \
  --set-string "image.digest=$saved" --set image.pullPolicy=Never,basePort=22100,drms.replicaCount=0 >/dev/null

check_image_upgrade() {
  local want=$1 output stateful notes
  shift
  output=$(helm upgrade "$override_release" "$CHART" --namespace "$NS" --dry-run=server --output json \
    --reset-then-reuse-values "$@")
  stateful=$(yq -p json -r '.manifest' <<<"$output" | yq 'select(.kind == "StatefulSet")')
  [ "$(yq '.spec.template.spec.containers[0].image' <<<"$stateful")" = "$want" ] ||
    fail "upgrade did not select $want"
  [ "$(yq '.spec.template.spec.containers[0].env[] | select(.name == "SHYFT_SERVICE_BASE_PORT").value' <<<"$stateful")" = 22100 ] ||
    fail "upgrade lost the saved basePort"
  notes=$(yq -p json '.info.notes' <<<"$output")
  [[ "$notes" == *"with image $want."* ]] || fail "upgrade notes do not report $want"
  echo "dry-run selected $want and kept basePort 22100"
}

check_image_upgrade "$repo@$saved"
check_image_upgrade "$repo@$replacement" --set-string "image.digest=$replacement"
check_image_upgrade "$expected" --set-string 'image.tag=,image.digest='

log "PASS persistence"
