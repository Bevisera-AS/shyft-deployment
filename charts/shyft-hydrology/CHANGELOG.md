# Changelog

All notable changes to this chart. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
The version is the chart's own SemVer. The Shyft line it deploys is `appVersion` in `Chart.yaml`.

## [0.1.99] - 2026-12-29

### Changed

* Set the temporary development version to `0.1.99` for the DTSS web API work.

## [0.1.0] - 2026-12-29

### Added

* `service.loadBalancerSourceRanges`: the client networks a load balancer should accept, which AWS's and
  Azure's controllers turn into firewall rules. The AWS and Azure profiles set it. Not tested on a cloud yet.
* `core.podLabels` and `drms.podLabels` with another value for a label the chart sets, or with
  `helm.sh/chart`, and `core.extraEnv` and `drms.extraEnv` with a variable the chart sets, now fail at render
  time and say what to do instead. The chart's own value for one of its labels is accepted.
* `drms.strategy`: the drms Deployment's rollout strategy. With fewer than four drms, Kubernetes' default
  needs room for one more drms, and on a full pool the rollout never finishes: set `maxSurge: 0` there.
* `persistence.var.existingClaim` with `persistence.var.enabled: false` now fails at render time. It used to
  install, with the databases in an emptyDir and the claim unused.

### Changed

* The Service keeps the core pod while it is not Ready (`publishNotReadyAddresses`). One service that is
  down no longer cuts clients off from the other seven, or the drms from task. Tested inside a cluster, not
  behind a cloud load balancer.
* The core StatefulSet has `podManagementPolicy: Parallel`, so an upgrade that fixes a core service that
  could not start now replaces the pod. With Kubernetes' default it waited for that pod to become Ready
  first. Kubernetes lets no upgrade change this field, so before upgrading from 0.0.x, find the release's
  StatefulSet, whose name ends in `-core`, and delete it without its pod:
  `kubectl --namespace <namespace> get statefulset --selector app.kubernetes.io/instance=<release>`, then
  `kubectl --namespace <namespace> delete statefulset <name> --cascade=orphan`. The pod and its claim stay;
  the upgrade then creates the StatefulSet again and restarts the pod.
* The core and drms pods no longer carry the `helm.sh/chart` label, so an upgrade that changes only the chart
  no longer restarts them. The upgrade to 0.1.0 restarts them once, to drop it. The `helm test` pods keep it.

### Fixed

* The Sigma2 profile used the Shyft 28 database claim, where Shyft 37 would try to open the Shyft 28
  databases, which sit at its own paths. It now names a new, empty claim: create one, and keep the old claim
  for migration.
* The README said `networkPolicy.clientPeers` keeps other networks away from a load balancer. Behind the
  profiles' load balancers the pods see the load balancer's or a node's address, not the client's: narrow
  clients with `service.loadBalancerSourceRanges` instead.
* A release name, `fullnameOverride`, claim or class name that YAML reads as a boolean or a number (`on`,
  `123`) gave manifests Kubernetes refuses. They are now quoted.
* The README said every chart upgrade restarts the core pod. The install notes said `helm test` checks every
  service: it checks the core services, not the drms.

## [0.0.5] - 2026-11-19

### Added

* MIT licence: `LICENSE` in the chart package, and the `artifacthub.io/license` annotation.
* `maintainers` in `Chart.yaml`: Bevisera AS.

## [0.0.4] - 2026-11-19

### Changed

* The repository moved from personal `lazyoldbear/shyft-deployment` to `Bevisera-AS/shyft-deployment`, and the Helm repository to
  `https://bevisera-as.github.io/shyft-deployment`: `helm repo add` it again. `home` and `sources` follow.

## [0.0.3] - 2026-11-19

### Changed

* Just dummy release to test the rig.

## [0.0.2] - 2026-11-19

### Changed

* Just dummy release to test the rig.

## [0.0.1] - 2026-11-12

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
