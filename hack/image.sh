#!/usr/bin/env bash
# Print the image reference the chart deploys with its default values, exactly as the pods get it:
# This includes any tag or digest the chart selected. `mise run load-image` and the probe pods of
# hack/*-test.sh use this, so they use the same image as the chart.
set -euo pipefail

cd "$(dirname "$0")/.."
helm template image "${CHART:-charts/shyft-hydrology}" --show-only templates/core-statefulset.yaml "$@" |
  yq '.spec.template.spec.containers[0].image'
