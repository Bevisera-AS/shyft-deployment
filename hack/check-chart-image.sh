#!/usr/bin/env bash
# Compare rendering with the independent default recorded in the chart's metadata.
set -euo pipefail
cd "$(dirname "$0")/.."
chart=${CHART:-charts/shyft-hydrology}
pin=$(yq -e '.annotations["shyft.bevisera.com/default-image"]' "$chart/Chart.yaml")
repo=$(yq -e .image.repository "$chart/values.yaml")
nird="$chart/examples/sigma2-nird.yaml"
mirror=$(yq -e .image.repository "$nird")

check_images() {
  local expected="$1:$pin" images actual count=0
  shift
  images=$(helm template image "$chart" --set tests.modelRun.enabled=true "$@" |
    yq -rN '(.spec.template.spec.containers[]?, .spec.containers[]?) | .image')
  while IFS= read -r actual; do
    [ "$actual" = "$expected" ] || {
      printf 'Expected default image %s, got %s\n' "$expected" "$actual" >&2
      exit 1
    }
    count=$((count + 1))
  done <<<"$images"
  # Eight core containers, one drms pod spec and two Helm test pods.
  [ "$count" = 11 ] || { printf 'Expected 11 image references, got %s\n' "$count" >&2; exit 1; }
}

check_images "$repo"
check_images "$mirror" -f "$nird"
