# VRFs (L3VNIs), each with its VLANs (L2VNIs). A leaf gets a VRF when its role is in `roles`.
# Numbering used here, as in the lab: L2VNI = 9000 + VLAN for the small VLANs, gateway .0.1,
# anycast MAC 02:00:00:00:<VLAN>:01, and the L3 VLAN = L3VNI - 4000.
#
# Route targets are literal strings; fabric.settings.route_target_as only sets the generated
# L2VNI ones. To let VRF A reach VRF B, A imports B's RT and B imports A's (downstream VNI, see
# the top README). Here every VRF imports "external" (the default route) and "dns".
vnis = [
  {
    # Border VRF on the external_l3 leaves: BGP to the internet router, the only VRF that sends
    # 0.0.0.0/0 into EVPN. No VLANs.
    vrf       = "external" # unique, starts with a letter, at most 15 characters (VyOS)
    vrf_table = 6666       # unique
    vni       = 6666       # L3VNI, unique across every L2 and L3 VNI
    vlan_id   = 2666       # VLAN carrying the L3VNI on the leaf's br0, unique
    roles     = ["external_l3"]
    ext_l3    = true # this VRF peers with an outside router
    ext_l3_peer = {  # unnumbered eBGP on <access_interface>.<vlan_id>
      remote_as = 65100
      # peer_group = "FW_L3_out", bfd = true, description = "external L3 connectivity"
    }
    # Local leaking inside each leaf (BGP VPN), space-separated. Required when the bool is true.
    import_ipv4_vpn = true
    ipv4_rt_imports = "64700:5100 64700:5300 64700:6500 64700:6900"
    export_vpn_ipv4 = true
    ipv4_rt_exports = "64700:6666"
    # EVPN route targets between leaves.
    evpn_rt_imports = ["64700:6666", "64700:5100", "64700:5300", "64700:6500", "64700:6900"]
    evpn_rt_exports = ["64700:6666"]
  },
  {
    # Front end: the reverse proxy pair and its VIP.
    vrf             = "edge"
    vrf_table       = 5100
    vni             = 5100
    vlan_id         = 1100
    roles           = ["proxmox"]
    import_ipv4_vpn = true
    ipv4_rt_imports = "64700:6666 64700:5300"
    export_vpn_ipv4 = true
    ipv4_rt_exports = "64700:5100"
    evpn_rt_imports = ["64700:5100", "64700:6666", "64700:5300"]
    evpn_rt_exports = ["64700:5100"]
    l2 = {
      2 = { # label; by convention the VLAN number
        vni             = 9002
        vlan_id         = 2 # tag on vmbr4000, unique across L2 and L3 VLANs
        anycast_gw_ip   = "10.2.0.1"
        anycast_gw_cidr = 16 # a number: 10.2.0.0/16
        anycast_mac     = "02:00:00:00:02:01"
      }
    }
  },
  {
    # DNS servers, plus a client VLAN with a DHCP pool. Imports every VRF it answers.
    vrf             = "dns"
    vrf_table       = 5300
    vni             = 5300
    vlan_id         = 1300
    roles           = ["proxmox"]
    import_ipv4_vpn = true
    ipv4_rt_imports = "64700:6666 64700:5100 64700:6500 64700:6900"
    export_vpn_ipv4 = true
    ipv4_rt_exports = "64700:5300"
    evpn_rt_imports = ["64700:5300", "64700:6666", "64700:5100", "64700:6500", "64700:6900"]
    evpn_rt_exports = ["64700:5300"]
    l2 = {
      8 = {
        vni             = 9008
        vlan_id         = 8
        anycast_gw_ip   = "10.8.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:00:08:01"
        anycast_gw_ipv6 = "fd69:9008::1/64" # optional IPv6 gateway
        router_advert   = true              # RAs on it (default route, no SLAAC); needs anycast_gw_ipv6
        # dhcp present: the DHCP VMs get a NIC here (10.<VLAN>.67.1 and .2). DHCP VLANs must be
        # 1..99 and use 10.<VLAN>.0.0/16 (the VLAN becomes a MAC octet and part of the address).
        dhcp = {
          scope = {                                                           # present: the DHCP VMs also serve a pool
            ranges = { 0 = { start = "10.8.100.10", stop = "10.8.100.200" } } # keys become VyOS range ids
            # Optional, with their defaults:
            # name_servers  = ["10.8.53.53"] (the DNS VIP), domain_name = "lylat.space",
            # domain_search = [domain_name], lease_seconds = 86400, authoritative = true
            lease_seconds = 43200
          }
        }
      }
    }
  },
  {
    # Kubernetes nodes (roots/talos). Cilium on the nodes peers with the local leaf (bgp_listen)
    # and advertises LoadBalancer /32s from talos.cilium.lb_pools.
    vrf             = "k8s"
    vrf_table       = 6500
    vni             = 6500
    vlan_id         = 2500
    roles           = ["proxmox"]
    import_ipv4_vpn = true
    ipv4_rt_imports = "64700:6666 64700:5300"
    export_vpn_ipv4 = true
    ipv4_rt_exports = "64700:6500"
    evpn_rt_imports = ["64700:6500", "64700:6666", "64700:5300"]
    evpn_rt_exports = ["64700:6500"]
    bgp_listen = {
      peer_group      = "K8S_NODES"
      ranges          = ["10.100.100.0/24"] # the nodes' addresses
      remote_as       = 65057               # = talos.cilium.bgp.local_asn
      local_as        = 65000               # = talos.cilium.bgp.peer_asn, the same on every leaf
      accept_prefixes = ["10.101.0.0/16"]   # = talos.cilium.lb_pools; only /32s inside are accepted
      # max_prefixes = 256, bfd = false
    }
    l2 = {
      100 = {
        vni             = 9100
        vlan_id         = 100
        anycast_gw_ip   = "10.100.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:01:00:01"
      }
    }
  },
  {
    # Home LAN, also on the external_l2 leaf (a physical switch port). DHCP-only NIC: the DHCP VMs
    # listen here but serve no pool (another server does).
    vrf             = "lan"
    vrf_table       = 6900
    vni             = 6900
    vlan_id         = 2900
    roles           = ["proxmox", "external_l2"]
    import_ipv4_vpn = true
    ipv4_rt_imports = "64700:6666 64700:5300 64700:6500"
    export_vpn_ipv4 = true
    ipv4_rt_exports = "64700:6900"
    evpn_rt_imports = ["64700:6900", "64700:6666", "64700:5300", "64700:6500"]
    evpn_rt_exports = ["64700:6900"]
    l2 = {
      9 = {
        vni             = 9009
        vlan_id         = 9
        anycast_gw_ip   = "10.9.0.1"
        anycast_gw_cidr = 16
        anycast_mac     = "02:00:00:00:09:01"
        dhcp            = {}
      }
    }
  },
]
