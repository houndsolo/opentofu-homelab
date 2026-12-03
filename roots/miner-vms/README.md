# miner-vms

One Debian VM per Proxmox host (`nodes.proxmox`, greatfox included) for Monero mining, generated the same way
as the [fabric-vms](../fabric-vms/README.md) leaves. This root only builds the VMs. The miner itself (built
locally, then copied out) and its configuration come later from a separate Ansible playbook.

## The VM on venom (ID 17)

| Setting | Value | From |
| --- | --- | --- |
| Name | `xmr-venom` | `miner_vms.hostname_prefix` + node name |
| VM ID | `9917` | `miner_vms.vm_id_offset` (9900) + node ID |
| `eth0` | `vmbr0`, `10.20.99.17/16`, no gateway | `miner_vms.management_prefix` + `management_prefix_length` |
| `eth1` | `vmbr4000` VLAN 999, `10.99.0.17/24`, gw `10.99.0.1` | the `vnis` L2 entry with `miner_vms.vlan_id` (VRF `lylat-miner`) |
| vCPUs | `floor(16 * 0.5)` = 8, type `host` | `nodes.proxmox.venom.cpus` x `miner_vms.cpu_fraction` |
| Memory, disk | 4096 MB, 10 GB on `ceph_rbd` | `miner_vms` defaults, `vm_config` |
| Image, login | `debian13`, user `mechanic` with the `desktop` key | `miner_vms` defaults |
| Power | started after create, `on_boot = false` | `miner_vms.started` / `on_boot` |

IDs: 9911-9917 for the cluster hosts, 9920 for greatfox. No HA (each VM stays on its host).

## Network

VRF `lylat-miner` (L3VNI 5990, segment VLAN 999 / L2VNI 5999, 10.99.0.0/24) in
[vnis.auto.tfvars](../../inventory/auto.tfvars/vnis.auto.tfvars). Outbound only: it imports the default route
(lylat-external, NAT on fw-wan `nat source rule 990`) and lylat-dns (resolvers 10.8.53.53, from the host's
resolv.conf via cloud-init). No other zone imports it.

## Before you run it

- [fabric-leaves](../fabric-leaves/README.md) applied with the `lylat-miner` VRF (else VLAN 999 goes nowhere),
  and the fw-wan NAT rule for internet.
- `proxmox.secret.auto.tfvars` linked in, like the other VM roots ([Secrets](../../inventory/README.md#secrets)).
- greatfox powered on, or plan/apply with `-exclude='module.greatfox_vm'`.

```sh
tooling/walk-roots.sh miner-vms
tofu -chdir=roots/miner-vms output -json miner_vms   # hosts for the miner playbook
```

## Good to know

- `started` and `on_boot` are managed: with `started = true` an apply boots a miner that was stopped by hand.
  Set `miner_vms.started = false` once you manage power elsewhere, or keep power changes in this file.
- Changing `cpu_fraction` or a host's `cpus` changes vCPUs in place (the provider reboots the VM).
