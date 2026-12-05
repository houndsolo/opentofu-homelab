# miner-vms

One Debian VM per Proxmox host for Monero mining. This root only creates the VMs; the miner is installed by
[ansible/xmrig.yml](../../ansible/README.md).

Everything about the VMs is in [main.tf](main.tf). The addresses are in
[miner-vms.auto.tfvars](../../inventory/auto.tfvars/miner-vms.auto.tfvars).

| | venom (node id 17) | Rule |
| --- | --- | --- |
| Name | `xmr-venom` | `xmr-<host>` |
| VM ID | 9917 | 9900 + node id (greatfox: 9920) |
| eth0 | 10.20.99.17/16 on vmbr0 | management, no gateway |
| eth1 | 10.99.0.17/24 on vmbr4000 VLAN 999, gw 10.99.0.1 | VRF `lylat-miner`: internet out through fw-wan (NAT rule 990) |
| vCPUs | 16 | `floor(node.cpus * 2 * 0.5)` = 50% of the host threads (`cpus` = physical cores in `nodes.auto.tfvars`, 2 threads each) |
| Rest | CPU type host, 6 GB RAM, 10 GB disk, Debian 13, user `mechanic` | |

## Changing things

- More CPU: change `0.5` in `main.tf` (e.g. `0.75` = 75% of the threads) and apply. The VMs reboot.
- `started = true`: an apply boots a VM you stopped by hand. Set it to `false` once you manage power elsewhere.
- greatfox off: add `-exclude='module.greatfox_vm'` to plan/apply.

```sh
tofu -chdir=roots/miner-vms plan
tofu -chdir=roots/miner-vms output miner_vms
```
