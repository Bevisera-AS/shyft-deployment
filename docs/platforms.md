# Platform notes

One section per platform, to go with the profiles in
[`charts/shyft-hydrology/examples/`](../charts/shyft-hydrology/examples/). The chart is installed and tested
on kind in CI. None of these three has been run on the real platform yet: treat every step here as a plan to
verify, and correct this file when you have.

## Sigma2 NIRD

Profile: [`sigma2-nird.yaml`](../charts/shyft-hydrology/examples/sigma2-nird.yaml).

What changes against today's setup ([Zenodo 17813414](https://doi.org/10.5281/zenodo.17813414)):

| Today | With the chart |
|---|---|
| Shyft 28.0.0 | Shyft 37.4. The chart does not deploy Shyft 28: upstream no longer publishes that image |
| `shyftservices`: seven services started in the background of one container | one container per service in the `core` pod; each restarts on its own |
| `shyftdtss`: its own Deployment | a container in the same `core` pod, with its own resources. It stays reachable through the Service while another service is down, but restarts with the pod |
| `shyftdrms`: Deployment of 8, Service on port 20008 while drms listens on 22008 | Deployment of 8, no Service: each drms registers its pod IP with task |
| HTTP Ingresses in front of a binary protocol | no Ingress; `kubectl port-forward` or in-cluster clients |
| pod IP read from `/etc/hosts` | pod IP from the Kubernetes downward API |
| clients use `shyftservices:<port>` and `shyftdtss:22010` | clients use one Service, `shyft-hydrology:<port>` (same ports at base 22000) |

Steps:

1. **Mirror the image.** NIRD pulls only from Sigma2's registry. Read the tag and digest from the release's
   `shyft.bevisera.com/default-image` annotation in `Chart.yaml`. Copy that digest and verify it at the
   destination before setting `image.repository` to the mirror's repository:

   ```sh
   upstream=registry.gitlab.com/shyft-os/shyft/fedora44-shyft-app
   mirror='<sigma2-registry>/<project>/fedora44-shyft-app'
   tag=37.4.0-1.1
   digest=sha256:c79502dc94168337a7a3f6418a085b373e1d6edaef722ed86733672aa60ef993
   skopeo copy --all --preserve-digests "docker://$upstream@$digest" "docker://$mirror:$tag"
   skopeo inspect --raw "docker://$mirror@$digest" | sha256sum
   ```

   `--all` retains the full index if the image has one. Stop if the copy fails or the hash differs from
   the digest. Leave `image.tag` and `image.digest` empty to use the chart pin. Repeat for every new pin.
   For a repository migration use `helm upgrade --reset-then-reuse-values` and pass the new repository if
   the release has a saved `image.repository` override.
2. **Databases.** Create a new, empty claim for `persistence.var.existingClaim` (the profile calls it
   `shyft-var-37`), and keep the input data claim. Do not reuse the claim Shyft 28 mounts at `/shyft-var`:
   the chart mounts a claim's root as Shyft's root, and Shyft 37 keeps its databases at the same paths
   (`<root>/<service>/db`), so it would try to open the Shyft 28 databases. Whether that works, and what it
   does to them, has not been tried. This chart migrates nothing.
   Moving the old data over is upstream's tools, and a separate choice.
3. **User.** The services run as uid and gid 1000 by default. NIRD storage does not honour `fsGroup`: set
   `podSecurityContext.runAsUser`, `runAsGroup` and `fsGroup` to the ids that own the two directories.
4. **Install** with the profile, then `helm test`.

Open:

- Can NIRD projects install with Helm? If not, apply plain manifests:
  `mise run render sigma2-nird | kubectl --namespace <project> apply -f -`. The manifests name no namespace,
  so the command must. They leave out the `helm test` pods, which `kubectl apply` would start as ordinary
  pods: `helm test` is then not available.
- Does NIRD's network plugin enforce NetworkPolicy? If not, the policies are accepted and do nothing.
- Which Kubernetes version does NIRD run? The chart needs 1.30 or newer.
- The names of the two claims and of the registry.

## AWS EKS

Profile: [`aws-eks.yaml`](../charts/shyft-hydrology/examples/aws-eks.yaml).

The cluster needs:

- The **EBS CSI driver** and a `gp3` storage class for the database volume. An EBS volume lives in one
  availability zone, so the `core` pod always runs in that zone.
- A **node group for drms**: x86-64 (the image is amd64 only), on-demand, 16 vCPU or more per node, with the
  taint `dedicated=shyft-drms:NoSchedule`. Not spot: see "Scaling drms" in the chart README.
- A node for `core` with 48 GiB of memory free to schedule, mostly for dtss: that is the sum of the core
  pod's requests, and a node's allocatable memory is less than its size (system reservations, DaemonSets).
  In practice, a 64 GiB node.
- **NetworkPolicy enforcement**: enable it in the VPC CNI add-on (`enableNetworkPolicy`), or run Calico or
  Cilium. Without it the chart's policies do nothing.
- For the internal load balancer: the **AWS Load Balancer Controller**. Without it, drop the `service` block
  from the profile and stay on ClusterIP. The controller turns `loadBalancerSourceRanges` into the load
  balancer's security group rules. With IP targets the NLB hides the client's address from the pods, so the
  NetworkPolicy admits the load balancer's subnets and cannot tell clients apart.

Then set the node group name, storage class and client CIDRs in the profile, install, and run `helm test`.
Check from a client network that is not in `loadBalancerSourceRanges` that it cannot connect.

Not known: what the load balancer does while one core service is down. In the cluster the other seven stay
reachable (the Service publishes the pod while it is not Ready). The load balancer checks the health of its
targets itself.

## Azure AKS

Profile: [`azure-aks.yaml`](../charts/shyft-hydrology/examples/azure-aks.yaml).

The cluster needs:

- A **network policy engine**, chosen when the cluster is created (Cilium, Calico or Azure).
- A **node pool for drms**: x86-64, regular priority, 16 vCPU or more per node, with the taint
  `dedicated=shyft-drms:NoSchedule`. Not spot.
- A node for `core` with 48 GiB of memory free to schedule; in practice a 64 GiB node (see AWS above).
- The built-in `managed-csi-premium` storage class works for the database volume. A managed disk lives in
  one zone, so the `core` pod always runs in that zone.

According to the AKS docs, AKS turns `loadBalancerSourceRanges` into network security group rules. With the
default `externalTrafficPolicy: Cluster` the pods see a node's address, so the NetworkPolicy admits the nodes'
subnet and cannot tell clients apart.

Then set the node pool name and client CIDRs in the profile, install, and run `helm test`. Check from a client
network that is not in `loadBalancerSourceRanges` that it cannot connect. As on AWS, what the load balancer
does while one core service is down is not known.
