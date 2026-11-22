# Changelog

All notable changes to this chart. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The version is the chart's own SemVer. The Shyft line it deploys is `appVersion` in `Chart.yaml`.

## [0.1.0] - 2026-11-20

### Added

* `service.loadBalancerSourceRanges`: the client networks a load balancer should accept, which AWS's and
  Azure's controllers turn into firewall rules. The AWS and Azure profiles set it. Not tested on a cloud yet.
* `core.podLabels` and `drms.podLabels` with another value for a label the chart sets, or with
  `helm.sh/chart`, and `core.extraEnv` and `drms.extraEnv` with a variable the chart sets, now fail at render
  time and say what to do instead. The chart's own value for one of its labels is accepted.

### Changed

* The core and drms pods no longer carry the `helm.sh/chart` label, so an upgrade that changes only the chart
  no longer restarts them. The upgrade to 0.1.0 restarts them once, to drop it. The `helm test` pods keep it.

### Fixed

* The Sigma2 profile used the Shyft 28 database claim, where Shyft 37 would try to open the Shyft 28
  databases, which sit at its own paths. It now names a new, empty claim: create one, and keep the old claim
  for migration.
* The README said `networkPolicy.clientPeers` keeps other networks away from a load balancer. Behind the
  profiles' load balancers the pods see the load balancer's or a node's address, not the client's: narrow
  clients with `service.loadBalancerSourceRanges` instead.

## [0.0.5] - 2026-11-19

### Added

* MIT licence: `LICENSE` in the chart package, and the `artifacthub.io/license` annotation.
* `maintainers` in `Chart.yaml`: Bevisera AS.

## [0.0.4] - 2026-11-19

### Changed

* The repository moved from personal `lazyoldbear/shyft-deployment` to `Bevisera-AS/shyft-deployment`, and the Helm repository to
  `https://bevisera-as.github.io/shyft-deployment`: `helm repo add` it again. `home` and `sources` follow.

## [0.0.3] - 2026-11-19 [YANKED]

### Changed

* Just dummy release to test the rig.

## [0.0.2] - 2026-11-19 [YANKED]

### Changed

* Just dummy release to test the rig.

## [0.0.1] - 2026-11-12 [YANKED]

### Added

* First release, for Shyft 37.3 (image `fedora44-shyft-app:37.3.0-1.1`).
* `core`: one StatefulSet pod with a container each for task, rmd, parameter, state, dtss, dstm, stm and
  goal_function, on one persistent volume.
* `drms`: a Deployment of compute nodes that register with task themselves. Scale with `drms.replicaCount`.
* Memory requests and limits on every container, test pods included; no CPU limits. A memory request above
  its limit fails at render time, naming the value to set.
* One ClusterIP Service for the core services. NetworkPolicies on by default. No Ingress.
* `service.type: LoadBalancer` only as an internal load balancer, on the cloud named in `service.cloud`.
* `helm test`: a read-only check of every core service, and an opt-in demo model run (`tests.modelRun.enabled`).
* Profiles for Sigma2 NIRD, AWS EKS and Azure AKS in `examples/`.
