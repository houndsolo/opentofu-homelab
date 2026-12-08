vnis = [
  {
    vlan_id   = 1000
    vni       = 6666
    roles     = ["external_l3"]
    vrf       = "lylat-external"
    vrf_table = 6666
    ext_l3    = true
    ext_l3_peer = {
      remote_as   = 420 # fw-wan (VXLAN_Border_Spine in its lylat-external VRF)
      description = "lylat-external L3 external connectivity"
    }
    ipv4_rt_imports = "700:6900 700:6700 700:5100 700:5200 700:5300 700:5400 700:6400 700:6500 700:5990" # not 5600: lylat-data has no external reach
    ipv4_rt_exports = "700:6666"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:6666",
      "700:6900",
      "700:6700",
      "700:5100",
      "700:5200",
      "700:5300",
      "700:5400",
      "700:6400",
      "700:6500",
      "700:5990",
    ]
    evpn_rt_exports = [
      "700:6666",
    ]
  },
  {
    vlan_id         = 69
    vni             = 6900
    roles           = ["proxmox", "external_l2"]
    vrf             = "lylat-lan"
    vrf_table       = 1337
    ipv4_rt_imports = "700:6700 700:5100 700:5300 700:6500" # 6500: lylat-k8s (nodes 10.100/16 + LB /32s), direct
    ipv4_rt_exports = "700:6900"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:6900",
      "700:6700",
      "700:6666",
      "700:5100",
      "700:5300",
      "700:6500", # lylat-k8s
    ]
    evpn_rt_exports = [
      "700:6900",
    ]

    l2 = {
      9 = {
        vni             = 9009
        vlan_id         = 9
        anycast_gw_ip   = "10.9.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:00:09:01"
        dhcp = {
          scope = {
            ranges = {
              0 = { start = "10.9.5.1", stop = "10.9.5.99" }
            }
          }
        }
      }
      10 = {
        vni             = 9010
        vlan_id         = 10
        anycast_gw_ip   = "10.10.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:00:10:01"
        dhcp = {
          scope = {
            ranges = {
              0 = { start = "10.10.5.1", stop = "10.10.5.99" }
            }
          }
        }
      }
      11 = {
        vni             = 9011
        vlan_id         = 11
        anycast_gw_ip   = "10.11.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:00:11:01"
      }
    }
  },

  # lylat-edge (zone design, DT-090): VLAN 2 / VNI 9002 / 10.2.0.0/16 kept as it was (moved from lylat_infra):
  # the nginx front end (proxy-vip 10.2.11.107) and other VLAN 2 hosts. 10.51.0.0/16 stays reserved, unused.
  {
    vlan_id         = 1100
    vni             = 5100
    roles           = ["proxmox"]
    vrf             = "lylat-edge"
    vrf_table       = 5100
    ipv4_rt_imports = "700:6900 700:6700 700:6666 700:5300"
    ipv4_rt_exports = "700:5100"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:5100",
      "700:6900",
      "700:6700",
      "700:6666",
      "700:5300",
    ]
    evpn_rt_exports = [
      "700:5100",
    ]

    l2 = {
      2 = {
        vni             = 9002
        vlan_id         = 2
        anycast_gw_ip   = "10.2.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:00:02:01"
        anycast_gw_ipv6 = "fd69:9002::1/64"
        dhcp = {
          scope = {
            ranges = {
              0 = { start = "10.2.5.1", stop = "10.2.5.99" }
            }
          }
        }
      }
    }
  },

  # lylat-app: Grafana and its VIP, OpenBao, Hermes, the proxy's upstream leg. 10.52.0.0/16.
  {
    vlan_id         = 1200
    vni             = 5200
    roles           = ["proxmox"]
    vrf             = "lylat-app"
    vrf_table       = 5200
    ipv4_rt_imports = "700:5300 700:5400 700:5600 700:6666"
    ipv4_rt_exports = "700:5200"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:5200",
      "700:5300",
      "700:5400",
      "700:5600",
      "700:6666",
    ]
    evpn_rt_exports = [
      "700:5200",
    ]

    l2 = {
      1201 = {
        vni             = 5201
        vlan_id         = 1201
        anycast_gw_ip   = "10.52.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:12:01:01"
        anycast_gw_ipv6 = "fd69:5201::1/64"
        router_advert   = true
      }
    }
  },

  # lylat-dns: dns01/02, VIP 10.53.53.53 on 1301 and the kept VLAN 8 / 9008 / 10.8.0.0/16 (VIP 10.8.53.53,
  # gateway 10.8.0.1) moved from lylat_service. Imports every zone and client VRF it answers.
  {
    vlan_id         = 1300
    vni             = 5300
    roles           = ["proxmox"]
    vrf             = "lylat-dns"
    vrf_table       = 5300
    ipv4_rt_imports = "700:5100 700:5200 700:5400 700:5600 700:6900 700:6700 700:6666 700:6400 700:6500 700:5990"
    ipv4_rt_exports = "700:5300"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:5300",
      "700:5100",
      "700:5200",
      "700:5400",
      "700:5600",
      "700:6500",
      "700:6900",
      "700:6700",
      "700:6666",
      "700:6400",
      "700:5990",
    ]
    evpn_rt_exports = [
      "700:5300",
    ]

    l2 = {
      1301 = {
        vni             = 5301
        vlan_id         = 1301
        anycast_gw_ip   = "10.53.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:13:01:01"
        anycast_gw_ipv6 = "fd69:5301::1/64"
        router_advert   = true
      }
      8 = {
        vni             = 9008
        vlan_id         = 8
        anycast_gw_ip   = "10.8.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:00:08:01"
        anycast_gw_ipv6 = "fd69:9008::1/64"
        dhcp = {
          scope = {
            ranges = {
              0 = { start = "10.8.5.1", stop = "10.8.5.99" }
            }
          }
        }
      }
    }
  },

  # lylat-obs: Prometheus/Alertmanager, Mimir, Loki query side (VIPs 10.54.16.102, .17.103, .18.101). 10.54.0.0/16.
  # lylat-obs and lylat-k8s import each other (700:5400 <-> 700:6500, 2026-11-30, same pattern as lylat-lan):
  # mon01/02 reach kube-state-metrics' LB IP, the nodes' zone IPs (ceph-csi, cilium-operator metrics) and the
  # Gateway (blackbox probes) directly, not via the border-leaf hairpin. Each side's export filter limits what
  # crosses: from obs only 10.54.0.0/16, from k8s 10.100.0.0/16 + the 10.101 /32s.
  {
    vlan_id         = 1400
    vni             = 5400
    roles           = ["proxmox"]
    vrf             = "lylat-obs"
    vrf_table       = 5400
    ipv4_rt_imports = "700:5200 700:5300 700:6666 700:6500" # 6500: lylat-k8s, direct
    ipv4_rt_exports = "700:5400"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:5400",
      "700:5200",
      "700:5300",
      "700:6666",
      "700:6500", # lylat-k8s
    ]
    evpn_rt_exports = [
      "700:5400",
    ]

    l2 = {
      1401 = {
        vni             = 5401
        vlan_id         = 1401
        anycast_gw_ip   = "10.54.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:14:01:01"
        anycast_gw_ipv6 = "fd69:5401::1/64"
        router_advert   = true
      }
    }
  },

  # lylat-data: no VMs since Patroni (pg01-03) was retired 2026-11-30. 10.56.0.0/16.
  {
    vlan_id         = 1600
    vni             = 5600
    roles           = ["proxmox"]
    vrf             = "lylat-data"
    vrf_table       = 5600
    ipv4_rt_imports = "700:5200 700:5300 700:6666"
    ipv4_rt_exports = "700:5600"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:5600",
      "700:5200",
      "700:5300",
      "700:6666",
    ]
    evpn_rt_exports = [
      "700:5600",
    ]

    l2 = {
      1601 = {
        vni             = 5601
        vlan_id         = 1601
        anycast_gw_ip   = "10.56.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:16:01:01"
        anycast_gw_ipv6 = "fd69:5601::1/64"
        router_advert   = true
      }
    }
  },

  # lylat-k8s: the Talos Kubernetes cluster (roots/talos). Own address block 10.100.0.0/13: L2 segment 10.100/16
  # (VLAN 100, L2VNI 9000 + VLAN like vpn_peer-k8s, gw 10.100.0.1), nodes 10.100.100.<h>; LoadBalancer pool 10.101.0.0/16
  # advertised by Cilium over BGP (bgp_listen) as /32s; pods 10.102/16 and Services 10.103/16 stay inside the cluster
  # (native routing on VLAN 100, masqueraded when leaving; never advertised); 10.104-10.107 reserved. L3VNI/table/RT
  # 6500 / 6500 / 700:6500 (L3 VLAN 2500 = VNI - 4000, as in the other zones). The pool is not an L2 subnet: bgp_listen also adds it to the VRF's local leak
  # (RM-LYLAT-K8S-BGP-TO-LOCAL-VPN rule 30), so lylat-dns/lylat-external on the same leaf see the /32s too. Imports DNS directly and 6666 (egress, and the border-leaf hairpin every zone uses to reach the others);
  # lylat-external and lylat-dns import 700:6500 back. lylat-lan and lylat-k8s import each other (700:6900 <->
  # 700:6500, 2026-11-28): LAN clients reach the nodes and LB IPs directly from their own leaf, not via the
  # border-leaf hairpin. What crosses is limited by each VRF's export filter: from k8s only 10.100.0.0/16 and the
  # 10.101 /32s (PL-LYLAT-K8S-L2VNI-SUBNETS, PL-LYLAT-K8S-K8S_NODES-IN); from lan 10.9/10.10/10.11 /16. Pods and
  # Services (10.102/10.103) never leave the cluster. lylat-obs <-> lylat-k8s the same way (700:5400 <-> 700:6500,
  # 2026-11-30, monitoring scrapes/probes). Other zones (the proxy in lylat-edge) still use the hairpin.
  {
    vlan_id         = 2500
    vni             = 6500
    roles           = ["proxmox"]
    vrf             = "lylat-k8s"
    vrf_table       = 6500
    ipv4_rt_imports = "700:5300 700:6666 700:6900 700:5400" # 6900: lylat-lan / 5400: lylat-obs, the return paths of both leaks
    ipv4_rt_exports = "700:6500"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:6500",
      "700:5300",
      "700:6666",
      "700:6900", # lylat-lan
      "700:5400", # lylat-obs
    ]
    evpn_rt_exports = [
      "700:6500",
    ]
    bgp_listen = {
      peer_group      = "K8S_NODES"
      ranges          = ["10.100.100.0/24"] # the Talos nodes (talos.cilium.bgp in talos.auto.tfvars)
      remote_as       = 65057               # = talos.cilium.bgp.local_asn
      local_as        = 65000               # = talos.cilium.bgp.peer_asn, on every leaf
      accept_prefixes = ["10.101.0.0/16"]   # = talos.cilium.lb_pools; /32s only
    }

    l2 = {
      100 = {
        vni             = 9100
        vlan_id         = 100
        anycast_gw_ip   = "10.100.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:01:00:01"
        anycast_gw_ipv6 = "fd69:9100::1/64"
        router_advert   = true
      }
    }
  },

  # lylat-telemetry (zone design, Obsidian homelab-docs/evpn-fabric/zone-design.md): scrapes and log
  # pushes from every service VM, one flat /16 segment, gateway .0.1. Isolated: no
  # ipv4 VPN leaking, EVPN RTs only its own, no DHCP. Numbering: L3VNI/table Z00, L3 VLAN Z00-4000,
  # segment L2VNI Z01, VLAN = VNI - 4000, 10.Z.0.0/16 (Z = 55).
  {
    vlan_id         = 1500
    vni             = 5500
    roles           = ["proxmox"]
    vrf             = "lylat-telemetry"
    vrf_table       = 5500
    import_ipv4_vpn = false
    export_vpn_ipv4 = false
    evpn_rt_imports = [
      "700:5500",
    ]
    evpn_rt_exports = [
      "700:5500",
    ]

    l2 = {
      1501 = {
        vni             = 5501
        vlan_id         = 1501
        anycast_gw_ip   = "10.55.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:15:01:01"
        anycast_gw_ipv6 = "fd69:5501::1/64"
      }
    }
  },

  {
    vlan_id         = 67
    vni             = 6700
    roles           = ["proxmox", "external_l2"]
    vrf             = "lylat-ai"
    vrf_table       = 6700
    ipv4_rt_imports = "700:6900 700:5100 700:5300"
    ipv4_rt_exports = "700:6700"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:6700",
      "700:6900",
      "700:6666",
      "700:5100",
      "700:5300",
    ]
    evpn_rt_exports = [
      "700:6700",
    ]

    l2 = {
      12 = {
        vni             = 9012
        vlan_id         = 12
        anycast_gw_ip   = "10.12.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:00:12:01"
        dhcp = {
          scope = {
            ranges = {
              0 = { start = "10.12.5.1", stop = "10.12.5.99" }
            }
          }
        }
      }
    }
  },

  # vpn_peer-k8s: a second Talos Kubernetes cluster (parallel to lylat-k8s), reachable from vpn_peer (fw-wan
  # vpn_peer export prefix-list) with internet egress (fw-wan nat source rule 330). One flat /16, legacy numbering:
  # L2VNI 9000 + VLAN, gateway 10.<vlan>.0.1. Imports lylat-external (default) and lylat-dns.
  {
    vlan_id         = 64
    vni             = 6400
    roles           = ["proxmox"]
    vrf             = "hay-k8s"
    vrf_table       = 6400
    ipv4_rt_imports = "700:6666 700:5300"
    ipv4_rt_exports = "700:6400"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:6400",
      "700:6666",
      "700:5300",
    ]
    evpn_rt_exports = [
      "700:6400",
    ]

    l2 = {
      33 = {
        vni             = 9033
        vlan_id         = 33
        anycast_gw_ip   = "10.33.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:00:33:01"
      }
    }
  },

  # lylat-miner: the Monero miner VMs (roots/miner-vms, xmr-<node>), one per Proxmox host. Outbound only: default
  # route from lylat-external (fw-wan nat source rule 990) and DNS from lylat-dns; no other VRF imports it, and
  # vpn_peer gets no export. Owner's numbering: segment VLAN 999 / L2VNI 5999, 10.99.0.0/24, gateway 10.99.0.1,
  # hosts .<node id>; L3VNI/table/RT 5990 / 5990 / 700:5990 (L3 VLAN 1990 = VNI - 4000).
  {
    vlan_id         = 1990
    vni             = 5990
    roles           = ["proxmox"]
    vrf             = "lylat-miner"
    vrf_table       = 5990
    ipv4_rt_imports = "700:6666 700:5300"
    ipv4_rt_exports = "700:5990"
    import_ipv4_vpn = true
    export_vpn_ipv4 = true
    evpn_rt_imports = [
      "700:5990",
      "700:6666",
      "700:5300",
    ]
    evpn_rt_exports = [
      "700:5990",
    ]

    l2 = {
      999 = {
        vni             = 5999
        vlan_id         = 999
        anycast_gw_ip   = "10.99.0.1"
        anycast_gw_cidr = 24
        anycast_mac     = "02:00:00:09:99:01"
      }
    }
  }
]
