# shyft-deployment

Helm chart for the [Shyft](https://gitlab.com/shyft-os/shyft) hydrology micro-services on Kubernetes.

## What it deploys

- `core`: one StatefulSet pod with a container each for task, rmd, parameter, state, dtss, dstm, stm and
  goal_function. One volume holds every database; a second, optional one holds input data.
- `drms`: stateless compute nodes. Scale with `drms.replicaCount`; they register with task themselves.

Shyft uses a binary protocol without authentication, so there is no Ingress. Connect from inside the
cluster, with `kubectl port-forward` (printed after install), or through an internal load balancer.

Everything about the chart itself, including every value:
[charts/shyft-hydrology/README.md](charts/shyft-hydrology/README.md).

## Install

```sh
helm repo add shyft https://bevisera-as.github.io/shyft-deployment
helm install shyft-hydrology shyft/shyft-hydrology --version <x.y.z> --wait -f my-values.yaml
helm test shyft-hydrology
```

Platform profiles: [charts/shyft-hydrology/examples/](charts/shyft-hydrology/examples/), with notes in
[docs/platforms.md](docs/platforms.md).

Every chart package has a build-provenance attestation. To check one you downloaded from a release:
`gh attestation verify shyft-hydrology-<x.y.z>.tgz --repo Bevisera-AS/shyft-deployment`.

The repository moved from `lazyoldbear/shyft-deployment` on 2026-11-19. The old Helm repository URL,
`https://lazyoldbear.github.io/shyft-deployment`, no longer works: add the one above instead.

## Develop

Chart users need Helm and a Kubernetes cluster. Docker, kind and [mise](https://mise.jdx.dev) are for local
development and CI. The development tools are pinned in `mise.toml`.

```sh
mise trust && mise install
mise run check                                    # seconds, no cluster
mise run kind-up && mise run load-image && mise run e2e   # about 10 minutes, on a local kind cluster
mise run kind-down
```

`mise tasks` lists every task. The tasks create their own kind cluster with its own kubeconfig in `.tmp/`, and
refuse to run against anything else. The Shyft image is amd64 only; on an Apple Silicon Mac it runs under
emulation, which is slower but works.

The workflows call the same mise tasks used locally. Static checks validate manifests against Kubernetes
schemas from 1.30. Pull requests run kind on 1.37, and releases run both 1.34 and 1.37. The kind tests check
that data survives lifecycle changes, network policies allow and refuse the intended connections, and
registered drms workers can finish model runs. See [platform notes](docs/platforms.md) for the outstanding
live validation.

Rules for humans and agents: [AGENTS.md](AGENTS.md).
What the chart relies on in Shyft: [docs/shyft-services.md](docs/shyft-services.md).

## License

[MIT](LICENSE). The chart package carries the same text, so a downloaded chart has it too.
Maintained by [Bevisera AS](https://bevisera.com).

## References

- [Shyft with podman](https://gitlab.com/shyft-os/shyft/-/wikis/How-to/Run-a-complete-Shyft-micro-service-system-with-podman): the service layout this chart follows, and sizing
- [Sigma2 NIRD setup](https://doi.org/10.5281/zenodo.17813414) that this chart replaces
