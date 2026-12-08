# TOPOLOGY.md

The whole lylat.space homelab on one page: hosts, switching, the EVPN fabric, addressing, storage and
services. Written for an agent with no other context. Start with [AGENTS.md](AGENTS.md) for how to work in
this repo.

Sources: `inventory/auto.tfvars/*.auto.tfvars` (the source of truth for everything tofu builds), the root
READMEs, and read-only live checks on 2026-12-07 around 05:30 EST (Proxmox API, `ceph -s`/`osd tree`,
RouterOS/VyOS/FS show commands). greatfox was powered off during the check. Anything marked
**UNVERIFIED** comes from older notes and was not confirmed live or in the repo.

## Physical hosts

### Proxmox VE cluster `lylat` (7 nodes, Ceph on all of them)

| Node | ID | Mgmt (vmbr0) | Cores / threads | RAM | Ceph OSDs (HDD, 10.9 TiB each) | Other Ceph roles |
| --- | --- | --- | --- | --- | --- | --- |
| fichina | 11 | 10.20.7.11 | 8 / 16 | 94 GiB | osd.13, osd.14 | - (Proxmox cluster API node for tofu) |
| macbeth | 12 | 10.20.7.12 | 12 / 24 | 126 GiB | osd.2, osd.3 | mon (leader at check time), mgr standby; NFS `vmbackups` 10.22.0.12 |
| titania | 13 | 10.20.7.13 | 8 / 16 | 126 GiB | osd.4, osd.5 | mon, mgr (active), RGW |
| zoness | 14 | 10.20.7.14 | 12 / 24 | 126 GiB | osd.10, osd.11 | mon, mgr standby, MDS standby |
| fortuna | 15 | 10.20.7.15 | 8 / 16 | 46 GiB | osd.7, osd.12 | MDS (active) |
| eldarad | 16 | 10.20.7.16 | 16 / 32 | 94 GiB | osd.0, osd.1, osd.6 | mon, mgr standby |
| venom | 17 | 10.20.7.17 | 16 / 32 | 94 GiB | osd.8, osd.9 | mon, mgr standby, MDS standby |

- Node ID = the last octet everywhere: mgmt `10.20.7.<id>`, leaf `leaf-<id>` / VM `7<id>`, AS `700+<id>`,
  Ceph `10.27.0.<id>` / `10.22.0.<id>`, miner `xmr-<node>` VM `99<id>`.
- Ceph: 5 mons (macbeth, zoness, venom, titania, eldarad), 15 OSDs, 3 RGW daemons on 3 hosts (titania
  confirmed; macbeth and venom per older notes, **UNVERIFIED**), CephFS with 1 active + 2 standby MDS.
- Corosync: link 0 = `10.7.0.<id>` (eth7/vmbr7, spine-1 ether1-7, VLAN 7), link 1 = `10.7.1.<id>`
  (eth10/vmbr1, spine-2 ether1-7, VLAN 17), link 2 = `10.20.7.<id>` (mgmt). The eth7/eth10 -> spine mapping is
  inferred from the spine port comments (`<node>-corosync-0/1`) and the addresses.
- All boards are consumer AM4/AM5 without a BMC: no IPMI.

### Other hosts

| Host | What | Addresses |
| --- | --- | --- |
| greatfox | Standalone PVE (not in the cluster), id 20, 16 cores. **Often powered off, esp. at night.** Runs leaf-20 (VM 720), gf.pbs (VM 100), xmr-greatfox (VM 9920), the owner's Arch VM `arch-6800xt-nvme` (VM 777, 10.20.20.69) and Windows VMs (**UNVERIFIED** ids). Host networking by hand. | 10.20.7.20; vmbr22 10.22/16, vmbr27 10.27/16, vmbr4000 trunk to leaf-20 |
| pbs | Bare-metal Proxmox Backup Server (MSI B550, Ryzen 7 1700, needs its GT 1030 to POST). Datastore `backup`. | mgmt 10.20.8.1 (switch-1 g0/14, trunk 5,20), 10.5.8.1 (VLAN 5, UI via proxy), bond0 to the 317 pair: 10.22.8.1, 10.27.8.1 |
| gf.pbs | PBS VM 100 on greatfox, datastore `pbs8tb` (ZFS mirror of 2x 8 TB passed through). Off when greatfox is off. | 10.20.8.20, 10.2.8.20, 10.22.8.20 |
| x370-c6e (v100) | Bare-metal Ubuntu 26.04, Tesla V100 (PG500-216) 32 GB, llama-server :8080 | 10.12.0.10 (lylat-ai) |
| rtx3080 | GPU VM 1211 on zoness, Ubuntu 26.04, RTX 3080, llama-server :8081 | 10.12.0.11; Ceph 10.27.12.11 (**UNVERIFIED**) |
| rx6800xt | GPU VM 1212 on eldarad, Ubuntu 26.04, RX 6800 XT, llama-server :8080 | 10.12.0.12; Ceph 10.27.12.12 (**UNVERIFIED**) |
| a0-nix (automation0) | NixOS LXC 7001 on venom: this repo, tofu state, secrets, `lylat` CLI, kubectl/talosctl, n8n job runner; jumphost to the GPU hosts | eth0 10.20.250.255, eth2 10.2.250.255, eth5 10.5.250.255 |
| hermes01 | Hermes agent host, VM 1165 on fortuna (services-vms, role `hermes`) | mgmt 10.20.11.65, lylat-app 10.52.24.65, telemetry 10.55.24.65 |
| arch | Owner's Arch Linux workstation (not a server) | 10.9.9.69 (VLAN 9), extra leg 10.8.6.69 (VLAN 8) |
| arwing | Owner's laptop (MSI GS66), Wi-Fi `sector-z` | 10.10.10.10 (static DHCP, `roots/services-config/static-dhcp.auto.tfvars`) |
| pdm | Proxmox Datacenter Manager, CT 660 on venom | 10.20.7.1 |
| torrent | qBittorrent CT 877 on zoness (hand-managed, Mullvad WireGuard) | 10.8.7.7, Ceph 10.27.7.7 |
| vyos-build-vm | VyOS image builder VM 150 on macbeth (often stopped) | 10.20.0.150 |

## Switching

| Switch | Model | Mgmt | Role | Managed by |
| --- | --- | --- | --- | --- |
| switch-1 | FS S3700-24T4F | 10.20.0.1 | 1G out-of-band mgmt (VLAN 20 = 10.20/16): every node's eth0, leaves 18/19/42, fw-wan, pbs, switch mgmt ports | hand (fs-automation repo) |
| switch-2 | FS S3910-24TF | 10.20.0.2 | 1G access: AP on Gi0/9 (VLAN 3), VLAN 5 ports, LAN; uplink to switch-1 g0/24 | hand |
| switch-3 / m317-1 | MikroTik CRS317-1G-16S+ | 10.20.0.3, 10.5.0.3 | Ceph/storage 10G, MLAG pair | hand |
| switch-4 / m317-2 | MikroTik CRS317-1G-16S+ | 10.20.0.4, 10.5.0.4 | Ceph/storage 10G, MLAG pair | hand |
| spine-1 / switch-5 / m326-1 | MikroTik CRS326-24G-2S+ | 10.20.0.5, 10.5.0.5 | EVPN spine (AS 701), corosync link 0 | fabric-spines (routing) + hand (bridge) |
| spine-2 / switch-6 / m326-2 | MikroTik CRS326-24G-2S+ | 10.20.0.6, 10.5.0.6 | EVPN spine (AS 702), corosync link 1 | fabric-spines (routing) + hand (bridge) |

### CRS317 pair (storage)

- RouterOS 7.25.2. Bridges are named crosswise (switch-3's bridge is `switch4`, switch-4's is `switch3`).
- `sfp-sfpplus1..10` = `p1-bond`..`p10-bond`, one 802.3ad bond per port with `mlag-id=N` on both switches:
  p1 fichina, p2 macbeth, p3 titania, p4 zoness, p5 fortuna, p6 eldarad, p7 venom, p8 empty, p9 greatfox,
  p10 pbs. Every host has `bond0` = eth22 + eth27 (802.3ad layer3+4, fast LACP, MTU 9600), one leg to each
  317 (real MLAG, both legs active).
- `sfp-sfpplus14-16` = `m317-bond`, the MLAG peer link between the two 317s.
- Bridge VLANs: only 22 (Ceph cluster / migration / backup data) and 27 (Ceph public), tagged on every bond.
  Mgmt on `ether1` (1G, to switch-1) and `vlan5`.
- Design rule (owner): Ceph's network failure domain is the two 317s only; the VyOS fabric and the 326
  spines must never be able to break Ceph.

### 317 <-> 326 storage-VLAN extension (live since 2026-12-07 ~05:37 EST)

- m317-1 sfp11+12 (`m326-bond`) <-> m326-1 sfp1+2 (`m317-bond`); m317-2 sfp11+12 (`m326-bond`) <->
  m326-2 sfp1+2 (`m317-bond`). 802.3ad, VLANs 22 and 27 tagged only (admit-only-vlan-tagged, VLAN 1 not
  carried).
- STP BPDUs are dropped on the 326 side by bridge filters: the 317 pair and the 326s stay separate STP
  domains (the 326s also reach the 317s' mgmt via switch-1, so RSTP would otherwise see a ring).
- `ether23` on each 326 = pbs RJ45 port, VLAN 22/27 tagged, edge + bpdu-guard. pbs is not cabled to it yet.
- Hand-managed: fabric-spines does not manage the 326 bridge. Tested with a temporary VLAN 22 address on
  each 326: pinged pbs 10.22.8.1 and fichina 10.22.0.11.

### CRS326 spines (port map, same on both)

| Ports | Use |
| --- | --- |
| ether1-7 | Corosync, one per cluster node in ID order (fichina..venom): spine-1 PVID 7 (link 0), spine-2 PVID 17 (link 1) |
| ether10 | leaf-42 (external_l2) |
| ether11-17 | leaf VMs on the cluster nodes (host eth4001 -> spine-1, eth4002 -> spine-2, passed to the leaf VM via vmbr4001/vmbr4002) |
| ether18, ether19 | border leaves leaf-18, leaf-19 |
| ether20 | leaf-20 (greatfox) |
| ether21, ether22 | VLAN 5 access (ether21 inactive at check time) |
| ether23 | pbs RJ45 port, VLAN 22/27 tagged (see above) |
| ether24 | mgmt (untagged, to switch-1: g0/23 spine-1, g0/2 spine-2) |
| sfp1+2 | `m317-bond` to the 317 of the same number |

Leaf ports: MTU 10000 / L2MTU 10218, BGP unnumbered over IPv6 link-local, RAs every 10-30 s (required:
leaves learn the spine's link-local from them), BFD. `switch1` has L3 HW offload on.

### Wireless

- Cisco C9800-CL controllers (VMs, hand-managed, N+1, no config sync): wlc-1 VM 20901 on zoness (mgmt
  10.20.1.1, Vlan3 10.3.1.1, Vlan5 10.5.1.1), wlc-2 VM 20902 on venom (.2). No default route on either.
- AP `lylat-AP-1` (C9130AXI) at 10.3.11.100 on switch-2 Gi0/9, FlexConnect local switching (clients don't
  drop on a controller failover).
- SSIDs: `sector-z` -> VLAN 10 (lylat-lan, 10.10/16), `gateway` -> VLAN 4 (guest, fw-wan `guest_vrf`,
  internet only).
- ap-dhcp: VyOS VM (10.20.10.254, 10.3.0.5 on VLAN 3, 10.5.10.254 on VLAN 5): DHCP for the AP and WLC mgmt,
  decommission planned. Its Proxmox host is **UNVERIFIED** (not in the cluster resource list).

### Cabling summary (per PVE cluster node)

| Host NIC | Bridge | Goes to | Network |
| --- | --- | --- | --- |
| eth0 | vmbr0 | switch-1 (1G) | mgmt 10.20.7.<id>/16 |
| eth7 | vmbr7 | spine-1 ether<n> | corosync link 0, 10.7.0.<id>/24 |
| eth10 | vmbr1 | spine-2 ether<n> | corosync link 1, 10.7.1.<id>/24 |
| eth1 | vmbr100 | VLAN 5 access (**UNVERIFIED** which switch) | monitoring net 10.5.1.<id>/16 |
| eth4001 / eth4002 | vmbr4001 / vmbr4002 | spine-1 / spine-2 ether11-17 | leaf VM uplinks (no host address) |
| eth22 + eth27 | bond0 -> vmbr22 / vmbr27 | m317-1 + m317-2 (MLAG) | 10.22.0.<id>/16, 10.27.0.<id>/16, MTU 9600 |
| - | vmbr4000 (no port) | the host's leaf VM eth3 | VLAN-aware fabric access for VMs; `vmbr4000.2` = host on VLAN 2 (10.2.0.<id>, default gw 10.2.0.1) |

The PVE hosts' default route goes through their own leaf VM (10.2.0.1), so internet for a host needs its
leaf and the fabric up; mgmt (10.20/16) is direct.

## Fabric (EVPN/VXLAN)

- **Spines**: m326-1 (AS 701, loopback 10.255.240.1 / fd69:255:240::1), m326-2 (AS 702). Plain eBGP
  forwarders, no route reflection, no VXLAN.
- **Leaves**: every leaf has AS 700 + ID, router-id 10.255.240.<id>, VTEP fd69:255:240::<id> on `dum240`,
  mgmt 10.20.10.<id> in VRF `mgmt`.

| Leaf | ID / AS | Kind | Role |
| --- | --- | --- | --- |
| leaf-11..17 (`vtep-<node>`) | 11-17 / 711-717 | VyOS VM 711-717 on each cluster node | proxmox |
| leaf-20 (`vtep-greatfox`) | 20 / 720 | VyOS VM 720 on greatfox | proxmox |
| leaf-18, leaf-19 (`external_l3_01/02`) | 18, 19 / 718, 719 | bare-metal VyOS mini PCs | external_l3: border to fw-wan |
| leaf-42 (`external_l2_01`) | 42 / 742 | bare-metal VyOS (ZERO-N100-4RJ) | external_l2: stretches lylat-lan/lylat-ai VLANs to the physical LAN (Wi-Fi, workstation, V100 box) |

- One eBGP session per leaf-spine link (IPv6 link-local, `interface v6only`) carries the underlay
  (ipv6-unicast, only the VTEP /128) and EVPN; BFD everywhere. `multipath-relax` gives ECMP across spines.
  Expected sessions: one per live leaf per spine (11 with greatfox on; 10 at check time).
- VXLAN over IPv6, one `vxlan0` (external mode) + VLAN-aware `br0` per leaf, head-end replication, symmetric
  IRB, distributed anycast gateway `.0.1` (MAC `02:00:00:00:<vlan>:01`). MTU 9119 tenant / 9189 underlay.
- Route targets `700:<VNI>`; which VRFs see each other is set per VRF in `vnis.auto.tfvars` (imports).
  Cross-VRF flows not covered by direct imports hairpin through the border leaves and fw-wan.
- lylat-k8s: every leaf answers the Talos workers' Cilium BGP as AS 65000 (`bgp_listen`, peer range
  10.100.100.0/24, remote AS 65057) and accepts only /32s from the LB pool 10.101.0.0/16.

### Edge: fw-wan

Bare-metal VyOS (hand-managed), AS 420, NTP server for the fabric (10.20.10.255). VRFs:

| VRF | Interfaces | Purpose |
| --- | --- | --- |
| `mgmt` | eth0 10.20.10.255/16 | management |
| `lylat-external` | eth1.1000 (leaf-18), eth2.1000 (leaf-19), eth3.5 10.5.0.255/16, dum69 | eBGP to the border leaves (AS 718/719), default route into the fabric; gateway of the VLAN 5 monitoring net |
| `wan_vrf` | eth5 (WAN, Spectrum) | internet; source NAT per internal prefix (e.g. rule 330 vpn_peer-k8s, 990 miners, 1000 lylat-k8s) |
| `guest_vrf` | eth3.4 10.4.0.5/24 | Wi-Fi guest VLAN 4, internet only (Kea on fw-wan) |
| `vpn_me` | wg77 (WireGuard, UDP 56969, 10.69.77.0/31 pairs per device), vti1 (IPsec to a VPS, BGP AS 477, 10.248.0.0/31) | owner's phones/laptops; access limited by firewall chain `vpn_me_FW` |
| `vpn_peer` | vti69 (IPsec, 10.69.69.68/31, BGP AS 69) | vpn_peer's network; exports filtered by the vpn_peer export prefix-list |

eth4 (`link-to-Guest-PVE`) was down at check time. fw-wan's firewall/NAT details are deliberately not in
this public repo.

### DNS and DHCP

- **DNS**: BIND in Podman on dns01 (VM 5301) / dns02 (VM 5302); dns01 is the writable primary. Service
  addresses 10.8.53.1 / 10.8.53.2 (VLAN 8) and 10.53.53.51/.52 (VLAN 1301); keepalived VIPs 10.8.53.53
  (`dns-vip`) and 10.53.53.53 (`dns-zone-vip`), VRID 53. Zones `lylat.space` and `10.in-addr.arpa`,
  records written by services-config over TSIG-signed RFC 2136: every VM, `<vm>.mgmt`, nodes, leaves,
  spines, VIPs, proxy CNAMEs, plus hand records in `dns-records.auto.tfvars`. SSH to dns01/02 goes to the
  mgmt addresses 10.20.53.1/.2, never the service IPs.
- **DHCP**: Kea HA pair on VyOS dhcp01/02 (VMs 6701/6702, mgmt 10.20.67.1/.2, heartbeat on `ha_dhcp`
  VLAN 1009). One NIC per DHCP VLAN (2, 8, 9, 10, 12) at `10.<vlan>.67.1/.2`; pools `10.<vlan>.5.1-99`.
  Static reservations in `roots/services-config/static-dhcp.auto.tfvars`. Guest VLAN 4: Kea on fw-wan;
  VLAN 3 (AP/WLC): ap-dhcp.

## Addressing

### Fabric VRFs and VLANs (`vnis.auto.tfvars`)

| VRF | L3VNI | Leaf roles | VLAN: subnet (L2VNI), gateway | DHCP | Used by |
| --- | --- | --- | --- | --- | --- |
| lylat-external | 6666 | external_l3 | none (routed only) | - | border leaves <-> fw-wan, the only VRF that sends 0.0.0.0/0 into EVPN |
| lylat-edge | 5100 | proxmox | 2: 10.2.0.0/16 (9002), gw 10.2.0.1 | yes | PVE hosts' default route, proxy01/02 + proxy-vip 10.2.11.107, arr01, a0-nix, gf.pbs |
| lylat-app | 5200 | proxmox | 1201: 10.52.0.0/16 (5201) | - | Grafana (VIP 10.52.11.100), OpenBao, Hermes, proxy upstream leg |
| lylat-dns | 5300 | proxmox | 8: 10.8.0.0/16 (9008); 1301: 10.53.0.0/16 (5301) | VLAN 8 yes | DNS servers + VIPs, torrent CT |
| lylat-obs | 5400 | proxmox | 1401: 10.54.0.0/16 (5401) | - | Prometheus/Alertmanager, Loki, Mimir query side |
| lylat-telemetry | 5500 | proxmox | 1501: 10.55.0.0/16 (5501) | - | scrapes and log pushes from every service VM; isolated (no VPN leaking) |
| lylat-data | 5600 | proxmox | 1601: 10.56.0.0/16 (5601) | - | empty since Patroni was retired |
| lylat-lan | 6900 | proxmox, external_l2 | 9: 10.9.0.0/16; 10: 10.10.0.0/16 (Wi-Fi sector-z); 11: 10.11.0.0/16 | 9, 10 | workstation, laptops, LAN clients |
| lylat-ai | 6700 | proxmox, external_l2 | 12: 10.12.0.0/16 (9012) | yes | GPU / local-AI hosts |
| lylat-k8s | 6500 | proxmox | 100: 10.100.0.0/16 (9100), gw 10.100.0.1 | - | Talos nodes; LB pool 10.101.0.0/16 via BGP |
| vpn_peer-k8s | 6400 | proxmox | 33: 10.33.0.0/16 (9033) | - | second Talos cluster reachable from vpn_peer; ebgptest11/15 (10.33.99.11/15) |
| lylat-miner | 5990 | proxmox | 999: 10.99.0.0/24 (5999), gw 10.99.0.1 | - | xmr-<node> miners (10.99.0.<id>), outbound only |

Zone VRFs (51-56): L3VNI Z00, segment VLAN Z01 / VNI Z01, `10.Z.0.0/16`, IPv6 `fd69:Z01::1/64`. Older VLANs:
L2VNI = 9000 + VLAN. Every gateway is `.0.1`.

HA peer segments (`l2vnis.auto.tfvars`, bridged only, no VRF/gateway, VLAN 10aa / VNI 50aa /
10.50.aa.0/24): ha_dhcp 1009, ha_proxy 1010, ha_grafana 1011, ha_monitor 1016, ha_mimir 1017,
ha_logging 1018, ha_dns 1053.

### Networks outside the fabric

| Network | Where | Contents |
| --- | --- | --- |
| 10.20.0.0/16 | VLAN 20 on switch-1 (untagged mgmt), vmbr0 | switches 10.20.0.x, WLCs 10.20.1.x, PVE nodes 10.20.7.x (pdm .7.1, arr01 .7.8), pbs/gf.pbs 10.20.8.x, leaves 10.20.10.<id> (ap-dhcp .254, fw-wan .255), service VMs 10.20.11.x, dns 10.20.53.x, dhcp 10.20.67.x, miners 10.20.99.x, k8s 10.20.100.x (API VIP 10.20.100.10), arch-greatfox 10.20.20.69, a0-nix 10.20.250.255 |
| 10.5.0.0/16 | VLAN 5 (monitoring / UI network), PVE vmbr100 | gateway fw-wan 10.5.0.255; switches 10.5.0.3-6; PVE 10.5.1.<id>; WLCs 10.5.1.1/.2; pbs 10.5.8.1; ap-dhcp 10.5.10.254; mon01/02 10.5.11.30/.31; loki01-03 10.5.11.34-36; logs-vip 10.5.11.101 (syslog); wlc-telemetry-vip 10.5.11.102; a0-nix 10.5.250.255 |
| 10.3.0.0/16 | VLAN 3 | wireless management: WLCs 10.3.1.x, AP 10.3.11.100, ap-dhcp 10.3.0.5 |
| 10.4.0.0/24 | VLAN 4 | Wi-Fi guest, fw-wan guest_vrf 10.4.0.5 |
| 10.7.0.0/24, 10.7.1.0/24 | spine bridges VLAN 7 / 17 | corosync links 0 / 1 |
| 10.22.0.0/16 | VLAN 22 on the 317s (+ 326 extension) | Ceph cluster network, PVE migration network, NFS `vmbackups` (10.22.0.12), pbs 10.22.8.1, gf.pbs 10.22.8.20 |
| 10.27.0.0/16 | VLAN 27 on the 317s (+ 326 extension) | Ceph public: nodes 10.27.0.<id> (mons .12/.13/.14/.16/.17), pbs 10.27.8.1, in-guest clients loki/mim 10.27.11.34-39, k8s workers 10.27.100.21-23, arr01 10.27.7.8, torrent 10.27.7.7 |
| 10.255.240.0/24, fd69:255:240::/64 | loopbacks | spines .1/.2, leaves .<id>, fw-wan fd69:255:240::255 |
| 10.69.77.0/24, 10.69.69.68/31, 10.248.0.0/31 | fw-wan tunnels | wg77 peers, vpn_peer IPsec, VPS IPsec |
| 10.101.0.0/16 | lylat-k8s LB pool (BGP /32s) | Gateway 10.101.0.20 (`gateway.lylat.space`, the cluster's HTTPS entry), postgres (CNPG) 10.101.0.40, whoami 10.101.0.12, hello 10.101.0.10 |
| 10.102.0.0/16, 10.103.0.0/16 | inside lylat-k8s only | pods, Services (cluster DNS 10.103.0.10); never routed by the fabric |

Key VIPs (`vips.auto.tfvars`, keepalived VRRPv3 over the HA segments): proxy-vip 10.2.11.107,
grafana-vip 10.52.11.100, monitoring-vip 10.54.16.102, mimir-vip 10.54.17.103, mimir-telemetry-vip
10.55.17.103, loki-vip 10.54.18.101, loki-telemetry-vip 10.55.18.101, logs-vip 10.5.11.101,
wlc-telemetry-vip 10.5.11.102, dns-vip 10.8.53.53, dns-zone-vip 10.53.53.53.

## Storage

| Proxmox storage | Type | Backing | Used for |
| --- | --- | --- | --- |
| `ceph_rbd` | RBD | pool `ceph_rbd` (size 3, min 2) | VM disks (default `datastore_id`) |
| `cephfs` | CephFS | pools `cephfs_data` / `cephfs_metadata` | `import/` (Debian and VyOS images), `snippets/` (vyos_api.yml), ISOs |
| `local-lvm` | LVM-thin per node | local disk | k8s control planes (etcd), backup fleecing |
| `vmbackups` | NFS | macbeth 10.22.0.12 | backups/images (legacy) |
| `pbs-backup` | PBS | bare-metal pbs, 10.5.8.1, datastore `backup` | every `pbs-*` vzdump job |
| `gf-pbs8tb` | PBS | gf.pbs 10.22.8.20, `pbs8tb` | disabled; second copy planned as a PBS pull-sync from pbs |
| `ns-pbs` | PBS | 10.22.8.30 `archive` | disabled (**UNVERIFIED** what it is) |

- Ceph: 15 x 10.9 TiB HDD OSDs, 164 TiB raw, all pools replicated size 3 / min_size 2. Other pools: RGW
  (`.rgw.root`, `default.rgw.*`; S3 at 10.27.0.x:7480 for Mimir/Loki and k8s), `lylat-k8s` (RBD for
  ceph-csi, 3 TiB quota), a pool for vpn_peer's cluster (vpn_peer-k8s).
- In-guest CephFS: the `/media` share for arr01 and torrent (hardlinks); the GPU VMs read models from
  CephFS (**UNVERIFIED**). Host-side librbd (VM disks) uses the node's own 10.27 address.
- Backup jobs (Proxmox, not tofu): family `pbs-<freq>-<class>`: daily-lxc 00:30 (660, 7001), daily-stateful-a/-b/-c
  01:00/01:20/01:40 split by HA member number, weekly-services Sun 03:30 (vteps, monitoring VMs, proxies,
  GPU VMs), weekly-wlc1/2, weekly-lxc (877). Not backed up: Talos nodes, miners, ebgptest. Retention = PBS
  prune job on pbs. Non-VM Ceph data (RGW buckets, CephFS snapshots) is pushed to pbs by a separate job
  (**UNVERIFIED**: its playbook is not in this repo's `ansible/`).

## Services

### Service VMs (services-vms; software from services-config / monitoring-config)

All on `debian13` (Podman Quadlets) except dhcp01/02 (VyOS). Every one is a Proxmox HA resource with a
`spread-<role>` anti-affinity rule; current node may differ from the inventory `node` (placement only).

| Service | VMs (VM ID, mgmt) | Front door |
| --- | --- | --- |
| DNS | dns01/02 (5301/5302, 10.20.53.1/.2) | 10.8.53.53, 10.53.53.53 |
| DHCP | dhcp01/02 (6701/6702, 10.20.67.1/.2) | per-VLAN `10.<vlan>.67.1/.2` |
| Reverse proxy | proxy01/02 (1150/1151, 10.20.11.50/.51) | proxy-vip 10.2.11.107: `https://<name>.lylat.space` for VM apps (grafana, bao, pbs, pdm, pve + pve-<node>, the arr apps) with the `*.lylat.space` cert from `roots/certs` |
| Prometheus + Alertmanager | mon01/02 (1130/1131, 10.20.11.30/.31) | monitoring-vip 10.54.16.102; Alertmanager receiver is `null` (nobody paged) |
| Grafana | graf01/02 (1132/1133, 10.20.11.32/.33) | grafana-vip 10.52.11.100, https://grafana.lylat.space; DB = CNPG postgres on lylat-k8s |
| Loki (+ Alloy syslog receiver) | loki01-03 (1134-1136, 10.20.11.34-36) | loki-vip, loki-telemetry-vip, logs-vip (syslog 514) |
| Mimir | mim01-03 (1137-1139, 10.20.11.37-39) | mimir-vip; long-term metrics (396 d) on RGW S3 |
| OpenBao | bao01-03 (1160-1162, 10.20.11.60-62), Raft | https://bao.lylat.space via the proxy |
| Hermes | hermes01 (1165, 10.20.11.65) | - |
| arr stack | arr01 (878, 10.20.7.8): Sonarr/Radarr/Prowlarr/Bazarr/Jellyfin/Seerr | via the proxy; code git-ignored (private) |

Monitoring path: every VM runs node_exporter + Alloy (journal -> Loki over lylat-telemetry); devices send
syslog (leaves TCP to loki01-03 mgmt, spines UDP to logs-vip); Prometheus scrapes VMs on their
10.55.x telemetry address, devices on mgmt/VLAN 5 (SNMP for switches and WLCs, PVE `pvestatd`, Ceph mgr,
blackbox probes, PBS API, llama-server, xmrig). Dashboards are generated from
`modules/services/monitoring/dashboards/`.

### lylat-k8s (Talos, roots/talos + roots/talos-addons)

- Talos v1.14.7, Kubernetes v1.37.1, Cilium 1.20.5 (CNI, kube-proxy replacement, LB-IPAM, BGP, Gateway).
- Control planes k8s-cp01-05 (VMs 10011-10015 on fichina, venom, zoness, eldarad, fortuna; local-lvm, no
  Proxmox HA, one per host; mgmt 10.20.100.11-15, node IP 10.100.100.11-15). API VIP 10.20.100.10
  (`k8s-api.lylat.space`).
- Workers k8s-w01-03 (VMs 10021-10023, Proxmox HA + spread rule; 10.100.100.21-23, Ceph 10.27.100.21-23).
- Storage: ceph-csi RBD (`ceph-rbd`, default StorageClass, pool `lylat-k8s`) and CephFS.
- Apps (`roots/talos/manifests/`): Gateway + cert-manager (edge), CNPG Postgres (db), Valkey, NetBox, Forgejo
  (git.lylat.space, this repo's `origin`), Nextcloud, Matrix, dark-triage (helpdesk), draw.io, n8n, SearXNG,
  cfgbk (device config history), Elasticsearch (search, ECK), homepage, hello, hermes-mcp, metrics-server,
  in-cluster Alloy. Web apps are CNAMEs to `gateway.lylat.space` (10.101.0.20).

### Other workloads

- Monero miners `xmr-<node>` (roots/miner-vms, VM 99<id>, mgmt 10.20.99.<id>, data 10.99.0.<id> in
  lylat-miner, xmrig via Ansible), on every node incl. greatfox.
- Local AI: llama-server on the three GPU hosts (see Physical hosts), monitored via Ansible-installed
  exporters.

## Diagrams

### Physical

```mermaid
flowchart TB
  internet((Internet / Spectrum)) --- fw[fw-wan<br/>VyOS bare metal, AS 420]
  fw ---|eth1.1000| l18[leaf-18<br/>border]
  fw ---|eth2.1000| l19[leaf-19<br/>border]

  subgraph spines[EVPN spines CRS326]
    s1[m326-1 / spine-1<br/>AS 701]
    s2[m326-2 / spine-2<br/>AS 702]
  end
  subgraph storage[Ceph switches CRS317 MLAG]
    m1[m317-1 / switch-3]
    m2[m317-2 / switch-4]
    m1 ===|m317-bond peer link| m2
  end
  s1 ===|VLAN 22/27 bond| m1
  s2 ===|VLAN 22/27 bond| m2

  l18 --- s1 & s2
  l19 --- s1 & s2
  l42[leaf-42<br/>external L2] --- s1 & s2

  subgraph pve["Proxmox cluster lylat: fichina, macbeth, titania, zoness, fortuna, eldarad, venom"]
    pvenode[each node<br/>leaf VM vtep-node]
  end
  pvenode ---|eth4001 / eth4002 leaf uplinks| s1 & s2
  pvenode ---|eth7 / eth10 corosync| s1 & s2
  pvenode ===|bond0 eth22+eth27 MLAG| m1 & m2
  gf[greatfox<br/>standalone, often off] ---|leaf-20 uplinks| s1 & s2
  gf ===|p9 MLAG| m1 & m2
  pbs[pbs bare metal] ===|p10 MLAG| m1 & m2

  sw1[switch-1 FS S3700<br/>1G mgmt 10.20/16] --- pvenode & fw & pbs & l18 & l19 & l42 & s1 & s2 & m1 & m2
  sw2[switch-2 FS S3910<br/>access] --- sw1
  sw2 --- ap[lylat-AP-1<br/>C9130]
  l42 --- lan[LAN / Wi-Fi clients<br/>arch, arwing, V100 box]
```

### Logical

```mermaid
flowchart LR
  subgraph fabric["EVPN/VXLAN fabric: eBGP per link, VTEP = IPv6 loopback"]
    ext[lylat-external 6666<br/>border leaves 18/19]
    edge[lylat-edge 5100<br/>VLAN 2 10.2/16]
    app[lylat-app 5200<br/>10.52/16]
    dns[lylat-dns 5300<br/>VLAN 8 + 10.53/16]
    obs[lylat-obs 5400<br/>10.54/16]
    tel[lylat-telemetry 5500<br/>10.55/16, isolated]
    lan[lylat-lan 6900<br/>VLAN 9/10/11]
    ai[lylat-ai 6700<br/>VLAN 12]
    k8s[lylat-k8s 6500<br/>10.100/16 + LB 10.101/16]
    miner[lylat-miner 5990<br/>10.99.0/24]
    peer[vpn_peer-k8s 6400<br/>10.33/16]
  end
  fw[fw-wan lylat-external] -->|default route| ext
  fw --- wan[wan_vrf: internet + NAT]
  fw --- vpn[vpn_me wg77 / vpn_peer]
  ext --- edge & app & dns & obs & lan & ai & k8s & miner & peer
  lan <-->|direct import| k8s
  obs <-->|direct import| k8s
  dns ---|imports every client VRF| lan
  proxy[proxy01/02<br/>proxy-vip 10.2.11.107] --- edge
  proxy -->|upstream| app
  graf[Grafana / OpenBao / Hermes] --- app
  monitoring[mon / loki / mim] --- obs
  monitoring -->|scrapes, log pushes| tel
  gw[Cilium Gateway 10.101.0.20] --- k8s
```

Both diagrams are simplified: see the tables above for exact ports and imports.
