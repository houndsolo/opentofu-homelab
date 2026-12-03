# lylat VyOS image: patches and build

The fleet runs VyOS rolling built by us, because the stock nightly can't do what the fabric needs:
**EVPN D-VNI (SVD `external` + `vnifilter`, route leaking) with IPv6 VTEPs**. Forum background:
"EVPN D-VNI with IPv6 VTEPs: upstream fixes and possible FRR UDP checksum bug" (forum.vyos.io/t/17612).
Owner guide with the full manual procedure and the test results: vault `Instructions/vyos/building-vyos-evpn-ipv6-dvni.md`.

## What we change against stock rolling

| # | Change | Why (what breaks without it) | Carried by us? | Drop when |
|---|---|---|---|---|
| 1 | Kernel **b853b94** "ipv6: Allow for nexthop device mismatch with onlink" (Ido Schimmel), `patches/kernel/1001-lylat-ipv6-allow-nexthop-device-mismatch-with-onlink.patch`, byte-identical to upstream (sha256 `edce04ee…1fab7`) | zebra programs the D-VNI route as `via <remote VTEP> dev vxlan0 onlink`; the 6.18 kernel rejects it: `Nexthop has invalid gateway or device mismatch`. No IPv6 D-VNI route = no inter-subnet traffic between VTEPs | **yes** | the pinned kernel's `net/ipv6/route.c` no longer has that message (kernel ≥ 7.0, or a 6.18.y backport). `build.sh` checks this every build and skips the patch on its own |
| 2 | Flavor **generic** = `generic.toml` (iso **and** qcow2, + cloud-init, qemu-guest-agent, ifupdown, cloud-utils) overwrites vyos-build's tracked `data/build-flavors/generic.toml` | `add system image` refuses an ISO whose `version.json` flavor differs from the running image's; every lylat box (VMs, bare metal) runs `generic`. Stock generic is iso-only without cloud-init/guest agent; the VMs need both, and the qcow2 is what new VMs import | **yes**, permanent | never (it's our image definition) |
| 3 | FRR **390ddee** "zebra: fix DVNI route encap type for IPv6 VTEPs" | IPv6 VTEP address corrupted (IPv4 LWT encap type) | no: upstream in frr-10.7.1 (VyOS pin since 2026-10-10) | already dropped (was FRR patch 0026) |
| 4 | FRR **8bacfca** (master 035f25e) "zebra: add TUNNEL_CSUM to netlink EVPN DVNI IPv6 encode" | outer IPv6 UDP checksum 0, remote VTEP drops the packet | no: upstream in frr-10.7.1 | already dropped (was FRR patch 0027) |
| 5 | vyos-1x **e3643b2** (T9253) anycast gateway `bridge fdb add` → `fdb replace` per VLAN | anycast-gateway MAC fights on VLAN-aware bridges | no: upstream since ~2026-10-09 | already dropped |

`build.sh` fails the build if the FRR pin ever stops containing 3 and 4 (then the old FRR patches must come back).

State on 2026-12-03 (vyos-build rolling `5c91b38`): kernel **6.18.65** still lacks b853b94 (route.c line 3451 has the
old check) and the patch applies cleanly (`Hunk #1 succeeded at 3444`); FRR pin `9d7b378b80fed` contains 3 and 4.
Note VyOS now has its own `0006-perf-jitdump-…` kernel patch: ours is numbered **1001** so it can't collide with
theirs and applies after them.

The custom kernel signs its modules with a per-build key: VyOS-repo out-of-tree drivers (vyos-intel-*, realtek,
mlnx, jool, accel-ppp) won't load and Secure Boot rejects the kernel. Fine on virtio and on the bare-metal boxes
(fw-wan, leaf-18, leaf-19, leaf-42: in-tree `igc`, Secure Boot off; check before the first upgrade of a new box).

## Build

`build.sh [version]` on the build host (VM 150 `vyos-build-vm`, macbeth, `mechanic@10.20.0.150`):
fresh `rolling` clone → fix checks above → generic.toml + kernel patch → kernel + image in `vyos/vyos-build:rolling`
(`build-vyos-image --version 1.5-rolling-<UTC ts> generic`, ~1 h) → verify the ISO (version.json says
`generic`/amd64/the version; `live/vmlinuz` == the patched kernel deb; frr/cloud-init/guest agent in the squashfs)
→ `~/vyos-images/<version>/` with `vyos-<version>-generic-amd64.{iso,qcow2}`, `manifest.json`, logs; status file
last line `ok` or `failed: <step>`. Workspace deleted afterwards; the 3 newest builds are kept.

Normally n8n runs it: workflow **upgrade · VyOS rolling** → runner job `vyos-build` (tooling/n8n-jobs): starts
VM 150 if it's off, copies this directory over, runs the build, then publishes the iso to
`cephfs:import/` + `cephfs:iso/` and the qcow2 to `cephfs:import/` (through macbeth, sha256 checked on both ends) and
shuts VM 150 down again if it started it. It never changes `vm_images.vyos.import_image`: new VMs get the image
only when you bump that var.
