# Examples

A complete, commented example inventory for a small made-up lab: three cluster hosts (`pve1`-`pve3`)
plus the standalone `greatfox`, two spines, two physical leaves, five VRFs, DNS, DHCP and proxy pairs,
a workload VM and a two-node Talos cluster. Private (RFC 1918 / ULA) addresses and private AS
numbers throughout. **No root loads these files**; [check/](check/README.md) proves they are valid.

There is one file per file in [`inventory/auto.tfvars/`](../inventory/README.md#the-value-files),
with the same name, plus `secrets.example.auto.tfvars` for the git-ignored secret files.

| File | Shows |
| --- | --- |
| `nodes.auto.tfvars` | Hosts, IDs, cluster API host, the standalone host |
| `fabric.auto.tfvars` | AS numbers, loopbacks, leaf management, NTP/exporters/syslog, physical leaves, spines |
| `fabric-vms.auto.tfvars` | Leaf VM naming and NIC order |
| `pve-network.auto.tfvars` | Host NICs, bond, bridges, VLAN interfaces |
| `proxmox-settings.auto.tfvars` | Datacenter options, DNS, time zone, a per-host override |
| `vm-config.auto.tfvars` | Shared VM defaults and named images |
| `vms.auto.tfvars` | DNS, DHCP and proxy pairs with Proxmox HA, a workload VM, a leaf VM override, Talos nodes |
| `vnis.auto.tfvars` | Border VRF with external BGP, VRFs with route-target imports, DHCP, IPv6 gateway, `bgp_listen` |
| `l2vnis.auto.tfvars` | HA peer segments (`ha_dhcp`, `ha_proxy`) |
| `vips.auto.tfvars` | keepalived VIPs |
| `dns-records.auto.tfvars` | Extra records: A, CNAME, AAAA beside a generated A, MX, TXT, SRV, NS, several A values |
| `software-versions.auto.tfvars` | Container pins, one with a digest |
| `talos.auto.tfvars` | Talos versions, API VIP, networks, Cilium LB pool and BGP |
| `miner-vms.auto.tfvars` | Miner VM addresses |
| `secrets.example.auto.tfvars` | Every secret variable with a placeholder, grouped by the secret file that holds it; also the format of the single file `tooling/with-secrets` reads |

Use them as a guide: copy the **entries** you need into the matching inventory file and adapt
names, IDs, addresses and route targets, then plan.

> **Don't copy whole files** into `inventory/auto.tfvars/` or a root. OpenTofu doesn't merge a
> variable across tfvars files: a second file setting `vms` replaces the whole map, and the plan
> offers to **destroy** every VM missing from it.

Notes:

- The VMs select the SSH key `desktop`, the one name in
  [`inventory/ssh_pubkeys.tf`](../inventory/ssh_pubkeys.tf).
- tfvars hold literal values only: refer to keys and images by name, no `local.`/`var.`.
- The lab's own zone `lylat.space` is kept: services-config only manages that zone.
- Values that differ from the live lab on purpose: AS base and route targets 64700 (lab 700),
  host and leaf names, VRF names without the `lylat-` prefix.
