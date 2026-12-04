# talos

The Talos Kubernetes cluster **lylat-k8s**, whole lifecycle in OpenTofu: Image Factory schematic and boot image,
the node VMs, machine secrets and configs, config apply, bootstrap, Talos OS and Kubernetes upgrades, kubeconfig.
Cilium (CNI, kube-proxy replacement, LB-IPAM, BGP) goes in at bootstrap as an inline manifest. Everything that
needs a running API server is the next root, [talos-addons](../talos-addons/README.md).

| What | Where |
| --- | --- |
| Nodes | `vms.auto.tfvars`, `owner = "talos"`: k8s-cp01-05 (VM 10011-10015 on fichina, venom, zoness, eldarad, fichina; local-lvm NVMe, no Proxmox HA), k8s-w01-03 (10021-10023 on macbeth, eldarad, fortuna) |
| Cluster settings, versions | [`talos.auto.tfvars`](../../inventory/auto.tfvars/talos.auto.tfvars) (schema `inventory/schema/talos.tf`) |
| Zone | `lylat-k8s` in `vnis.auto.tfvars`: VLAN 100 / VNI 9100 / 10.100.0.0/16, L3VNI 6500, `bgp_listen` for Cilium |
| Code | `image.tf`, `vms.tf`, `talos.tf`, `cilium.tf`; manifests and Helm values in `manifests/` |
| State | encrypted (`state-encryption.tf`, passphrase `state.secret.auto.tfvars`): it holds the cluster's CAs |

```text
              a0-nix (tofu, talosctl, kubectl)
                 │ mgmt 10.20/16 (on-link)
   ┌─────────────┼───────────────────────────────┐
   │ eth0  10.20.100.<h>   Talos API :50000, Kubernetes API VIP 10.20.100.10 (control planes)
   │ eth1  10.100.100.<h>   lylat-k8s: node IP, pods (native routing), BGP to 10.100.0.1, default route
   │ eth2  10.27.100.<h>   Ceph public (workers): ceph-csi to mons/OSDs/RGW
   │ eth2/3 10.55.100.<h>  lylat-telemetry: scrapes, log pushes
   └─────────────────────────────────────────────┘
```

## Numbers

- Address block `10.100.0.0/13`, and "100" wherever the cluster sits on a shared network: VM id `100<h>`,
  mgmt `10.20.100.<h>`, node segment `10.100.100.<h>` (lylat-k8s VLAN 100, `10.100.0.0/16`), Ceph `10.27.100.<h>`,
  telemetry `10.55.100.<h>`, LoadBalancer pool `10.101.0.0/16`, pods `10.102.0.0/16`, Services
  `10.103.0.0/16` (cluster DNS `10.103.0.10`), `10.104-10.107` reserved. Host `<h>` = 11-15 control planes,
  21-23 workers. Pods and Services never leave the cluster: pod-to-pod is native routing over VLAN 100 (direct
  node routes, no tunnel), egress is masqueraded to the node IP, and the fabric never learns either range.
  Not the Talos defaults: Services `10.96.0.0/12` would span 10.96-10.111, i.e. the nodes and the LB pool.
- Sizing: control planes 4 vCPU / 4 GiB / 10 GB on local-lvm (etcd + API server + Cilium, Talos recommends 4 GiB),
  workers 4 vCPU / 8 GiB / 50 GB (images and emptyDir; volumes are Ceph). 44 GiB RAM in total.
- Placement: never greatfox. Five control planes on the four hosts with NVMe local-lvm (fichina carries cp01 and
  cp05; the other hosts' local SSDs are too slow for etcd fsync), local disks, no Proxmox HA. etcd keeps 5 copies
  and quorum with two members down, so any one host failure (fichina = 2 members) keeps quorum; the `talos_placement`
  check allows at most (n-1)/2 control planes per host. Workers on Proxmox HA with spread rule `spread-k8s-worker`.

## Before the first apply

1. **Fabric** (fabric-leaves): the `lylat-k8s` VRF and its `bgp_listen`, and `700:6500` imported by lylat-external
   and lylat-dns. Without it the nodes have no gateway: no DNS, no image pulls.
1. **fw-wan** (by hand, not in tofu): internet egress for the nodes, like hay-k8s's rule 330:
   `set nat source rule 1000 description 'lylat-k8s egress'`, `... rule 1000 outbound-interface name 'eth5'`,
   `... rule 1000 source address '10.100.0.0/16'`, `... rule 1000 translation address 'masquerade'`.
   Without it Talos can't reach the Image Factory or the registries.
2. **DNS** (services-config): `k8s-api`, `hello` and the generated node records.
3. **Ceph** (by hand, on a Proxmox node), only for talos-addons:

   ```sh
   ceph osd pool create lylat-k8s 32 && ceph osd pool application enable lylat-k8s rbd && rbd pool init lylat-k8s && ceph osd pool set-quota lylat-k8s max_bytes 3298534883328 && ceph osd pool set lylat-k8s target_size_bytes 3298534883328  # 3 TiB, done 2026-11-30
   ceph auth get-or-create client.k8s mon 'profile rbd' osd 'profile rbd pool=lylat-k8s' mgr 'profile rbd pool=lylat-k8s'
   # haypool belongs to the friend's cluster (hay-k8s); lylat-k8s used it until 2026-11-30, then moved here.
   radosgw-admin user create --uid=k8s-apps --display-name="lylat-k8s apps"   # S3 example
   ```

   Keys go to `inventory/auto.tfvars.secret/k8s.secret.auto.tfvars` (`k8s_ceph_key`, `k8s_s3`), never to git.
4. **Links** (git-ignored): `proxmox.secret.auto.tfvars` and `state.secret.auto.tfvars` into this root.

## Deploy

```sh
tofu -chdir=roots/talos init
tofu -chdir=roots/talos plan -out=talos.tfplan      # 25 to add on an empty state
tofu -chdir=roots/talos apply talos.tfplan
tofu -chdir=roots/talos output -raw talosconfig > ~/.talos/config      && chmod 600 ~/.talos/config
tofu -chdir=roots/talos output -raw kubeconfig  > ~/.kube/lylat-k8s    && chmod 600 ~/.kube/lylat-k8s
talosctl health --nodes 10.20.100.11
KUBECONFIG=~/.kube/lylat-k8s kubectl get nodes -o wide
```

What happens: schematic -> qcow2 download to `cephfs:import/talos-nocloud-amd64.qcow2` -> six VMs (cloud-init
only carries their addresses: Talos's nocloud platform reads them in maintenance mode and ignores the
`#cloud-config` user-data) -> `talos_machine` applies each config over the maintenance API -> `talos_cluster`
bootstraps etcd on k8s-cp01 -> Talos applies the Cilium inline manifest -> nodes go Ready.

## Secrets

- `talos_machine_secrets` (cluster/etcd/Kubernetes CAs, tokens, encryption key) and the rendered configs and
  kubeconfig are in this root's state, encrypted like certs/radius/services-config. Lose the passphrase and the
  state is unreadable (the cluster keeps running; recovery = `talosctl` with a saved talosconfig).
- talosconfig/kubeconfig exist on disk only when you write them (above). The drain kubeconfig of
  `talos_machine` is ephemeral and write-only (never in state).
- `prevent_destroy` on the secrets: new secrets would be a new cluster.
- Alternative (not built): secrets in OpenBao (`kv/apps/talos-lylat-k8s`) via the vault provider and the
  provider's ephemeral resources, so state holds no CA keys. Needs an AppRole for tofu first.

## Upgrades

| Change | Edit | Apply | What runs |
| --- | --- | --- | --- |
| Talos OS | `talos_version` | `tofu apply -parallelism=1` | `talos_machine`: cordon, drain, upgrade to the factory installer, reboot, uncordon; one node at a time, control planes first |
| Extensions, kernel args | `extensions`, `extra_kernel_args` | same | new schematic id = new installer = same rolling upgrade |
| Kubernetes | `kubernetes_version` | `tofu apply` | `talos_cluster`: Talos's `upgrade-k8s` (pre-pull, static pods one by one with health gating, kubelets node by node, bootstrap manifests re-synced) |
| Cilium | `cilium.version` / `manifests/cilium/values.yaml` | `tofu apply`, then `talosctl -n 10.20.100.11 upgrade-k8s --to <current k8s version>` | the inline manifest changes in the config (no reboot); Talos only re-syncs bootstrap manifests during upgrade-k8s |
| Boot image for new VMs | `boot_image_version` | `tofu apply` | re-download under the same name; existing VMs see no change |

Never bump `config_contract`: it is the config format the cluster was created with. `-parallelism=1` matters:
without it the control planes could reboot together and etcd would lose quorum.

## Replacing a node

```sh
kubectl drain k8s-w02 --ignore-daemonsets --delete-emptydir-data
tofu -chdir=roots/talos apply -parallelism=1 \
  -replace='talos_machine.worker["k8s-w02"]' -replace='module.vm["k8s-w02"].proxmox_virtual_environment_vm.this'
kubectl delete node k8s-w02   # if the old Node object is still there
```

`talos_machine` is destroyed first (it depends on the VM) and resets the node (`on_destroy`: a control plane
leaves etcd gracefully). For a dead control plane, remove its etcd member from a healthy one first
(`talosctl -n 10.20.100.12 etcd members`, `etcd remove-member <id>`). Adding a node = a new `vms` entry.

## Load balancing

Cilium LB-IPAM (pool `10.101.0.0/16`) + Cilium BGP: each worker peers with `10.100.0.1`, the anycast gateway,
which is always the leaf of the host it runs on. Every leaf answers as AS 65000 (`local-as ... no-prepend
replace-as`), so one `CiliumBGPPeerConfig` fits every node and an HA move just re-establishes the session on the
new leaf. Leaves accept only /32s in the pool, send nothing back, and put the /32s into EVPN as type-5 (ECMP
across the workers' leaves). Clients in other VRFs reach them like any zone, via the lylat-external hairpin.

Alternative without a leaf change: `manifests/cilium/l2-alternative.yaml` (Cilium L2 announcements; one node
answers ARP, EVPN learns a type-2; no ECMP, failover = lease timeout). MetalLB L2 would do the same with an
extra component; Cilium already has both modes.

## Why two roots

The kubernetes/helm providers need a reachable API server when they are configured and when
`kubernetes_manifest` plans (it reads the CRDs). In the same root as the cluster the first plan can't work and a
cluster replacement plans against providers configured from unknown values. So this root ends at a healthy
cluster with Cilium; [talos-addons](../talos-addons/README.md) reads `~/.kube/lylat-k8s`.

## Validation

```sh
tofu -chdir=roots/talos test                      # mocked providers
# Talos configs: the same patches through talosctl (v1.14) gen config + validate --mode cloud --strict
kubectl kustomize roots/talos/manifests | kubeconform -strict -kubernetes-version 1.37.1 \
  -schema-location default -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
```

Talos 1.14 configs are multi-document: patch `KubeNodeConfig`, `KubeNetworkConfig`, `UnattendedInstallConfig`,
... not the old `machine.kubelet` / `cluster.network` fields (talosctl rejects those as "already set").
