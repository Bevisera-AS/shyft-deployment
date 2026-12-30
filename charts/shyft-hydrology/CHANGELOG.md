# Changelog

Chart changes, following [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Chart versions are independent of the Shyft version (`appVersion` in `Chart.yaml`).

## [0.1.2] - 2026-12-30

### Changed

* Pin the default Shyft image by digest. Upgrading from the tag-only default replaces the single core pod
  and interrupts all eight core services, even when the image bytes are identical.
  If you override only `image.repository`, verify that your mirror serves the chart's pinned digest before
  upgrading. A mirror that serves only the tag may leave the new core pod unable to start.
* An explicit `image.digest` with an empty `image.tag` now renders without a tag. Existing digest overrides
  still control the pull.
* Clarify Service reachability during partial outages and the limits of worker recovery and Helm tests.

## [0.1.1] - 2026-12-29

### Changed

* Update Shyft from `37.3.0-1.1` to `37.4.0-1.1` (`fedora44-shyft-app`).
* Shorten earlier changelog entries while retaining configuration details, upgrade instructions and testing caveats.

## [0.1.0] - 2026-12-29

### Added

* `service.loadBalancerSourceRanges`: client networks translated into firewall rules by AWS/Azure
  controllers; set in both profiles.
* `drms.strategy` configures rollouts. With fewer than four drms, the default needs one spare slot and
  stalls on a full pool. Use `rollingUpdate: {maxSurge: 0, maxUnavailable: 1}` there.
* Render-time checks reject conflicting chart-owned labels in `core.podLabels`/`drms.podLabels`, chart-owned
  variables in `core.extraEnv`/`drms.extraEnv`, and `helm.sh/chart` on workload pods. Matching chart-owned
  label values are accepted. Errors explain what to change.
* Reject `persistence.var.existingClaim` when `persistence.var.enabled: false`, instead of ignoring the
  claim and writing databases to emptyDir.

### Changed

* Keep the core pod in the Service while NotReady (`publishNotReadyAddresses: true`), so one failed service
  does not cut off the other seven or stop drms registration with task.
* Use `podManagementPolicy: Parallel` so upgrades can replace a core pod that never became Ready.
  **Upgrading from 0.0.x:** this field is immutable. Find the release's `-core` StatefulSet and orphan it
  before upgrading:

  ```sh
  kubectl --namespace <namespace> get statefulset --selector app.kubernetes.io/instance=<release>
  kubectl --namespace <namespace> delete statefulset <name> --cascade=orphan
  ```

  The pod and claim remain; the upgrade recreates the StatefulSet and restarts the pod.
* Remove `helm.sh/chart` from core and drms pod labels to avoid chart-only restarts. Upgrading to 0.1.0
  restarts them once; Helm test pods retain the label.

Core reachability was tested on kind. Cloud load-balancer filtering and health checks remain untested.

### Fixed

* The Sigma2 profile now names a new, empty claim: Shyft 37 would otherwise open Shyft 28 databases at the
  same paths. Create it and retain the old claim for migration.
* Correct load-balancer guidance: restrict clients with `service.loadBalancerSourceRanges`, not
  `networkPolicy.clientPeers`, which sees load-balancer or node addresses in the supplied profiles.
* Quote YAML-sensitive release names, `fullnameOverride`, claim and class names (`on`, `123`) so Kubernetes
  accepts them.
* Correct the README's upgrade behaviour and clarify that default `helm test` checks core services only,
  not drms.

## [0.0.5] - 2026-11-19

### Added

* MIT licence: `LICENSE` in the chart package, and the `artifacthub.io/license` annotation.
* `maintainers` in `Chart.yaml`: Bevisera AS.

## [0.0.4] - 2026-11-19

### Changed

* Moved from `lazyoldbear/shyft-deployment` to `Bevisera-AS/shyft-deployment`; the Helm repository is now
  `https://bevisera-as.github.io/shyft-deployment`. Re-add it with `helm repo add`. Updated `home` and `sources`.

## [0.0.3] - 2026-11-19

### Changed

* Test release for the release pipeline.

## [0.0.2] - 2026-11-19

### Changed

* Test release for the release pipeline.

## [0.0.1] - 2026-11-12

### Added

* Initial chart for Shyft 37.3 (`fedora44-shyft-app:37.3.0-1.1`).
* One persistent core StatefulSet pod, with separate containers for task, rmd, parameter, state, dtss, dstm,
  stm and goal_function.
* Scalable drms Deployment (`drms.replicaCount`) with automatic task registration.
* Memory requests and limits for all containers, including tests; no CPU limits. Requests above limits fail
  at render time and name the value to fix.
* One ClusterIP Service for core; NetworkPolicies enabled by default; no Ingress.
* Internal-only `service.type: LoadBalancer`, for the cloud named in `service.cloud`.
* `helm test`: read-only core-service checks and an opt-in demo model run (`tests.modelRun.enabled`).
* Sigma2 NIRD, AWS EKS and Azure AKS profiles in `examples/`.
