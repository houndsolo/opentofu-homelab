locals {
  policy_commands = local.has_vnis ? concat(
    local.policy_base_commands,
    local.policy_vrf_commands
  ) : []
  policy_base_commands = [
    # local_as_rm (underlay export toward the spines): only routes this leaf originated (empty AS path), so a
    # leaf is never underlay transit.
    "set policy as-path-list local_as_export rule 10 action 'permit'",
    "set policy as-path-list local_as_export rule 10 regex '^$'",
    "set policy route-map local_as_rm rule 10 action 'permit'",
    "set policy route-map local_as_rm rule 10 match as-path 'local_as_export'",
    "set policy route-map local_as_rm rule 100 action 'deny'",
    "set policy prefix-list PL-DEFAULT-ROUTE rule 10 action 'permit'",
    "set policy prefix-list PL-DEFAULT-ROUTE rule 10 prefix '0.0.0.0/0'",
    "set policy prefix-list6 PL6-DEFAULT-ROUTE rule 10 action 'permit'",
    "set policy prefix-list6 PL6-DEFAULT-ROUTE rule 10 prefix '::/0'",
    # Any fabric route target (<route_target_as>:<vni>). A VRF's own routes carry no RT until they are exported;
    # a route leaked in from another VRF (local VPN import, or EVPN) always carries the source VRF's RT. The
    # character classes match both FRR spellings ("RT:700:6500" and "rt 700:6500").
    "set policy extcommunity-list EC-FABRIC-RT rule 10 action 'permit'",
    "set policy extcommunity-list EC-FABRIC-RT rule 10 regex '[Rr][Tt][: ]${var.fabric.settings.route_target_as}:[0-9]+'",
  ]
  policy_vrf_commands = flatten([
    #l2vni PLs
    [
      # IPv6 subnets of the L2VNIs that have an IPv6 anycast gateway.
      for vni in local.ipv6_l2vnis : [
        "set policy prefix-list6 PL6-${upper(vni.vrf)}-L2VNI-SUBNETS rule ${vni.vlan_id * 10} action 'permit'",
        "set policy prefix-list6 PL6-${upper(vni.vrf)}-L2VNI-SUBNETS rule ${vni.vlan_id * 10} prefix '${cidrsubnet(vni.anycast_gw_ipv6, 0, 0)}'",
      ]
    ],
    [
      for vni in local.l2vnis : [
        "set policy prefix-list PL-${upper(vni.vrf)}-L2VNI-SUBNETS rule ${vni.vlan_id * 10} action 'permit'",
        "set policy prefix-list PL-${upper(vni.vrf)}-L2VNI-SUBNETS rule ${vni.vlan_id * 10} prefix '${cidrhost("${vni.anycast_gw_ip}/${vni.anycast_gw_cidr}", 0)}/${vni.anycast_gw_cidr}'",
      ]
    ],
    [
      # Rule 1 of every local VPN leak: never copy a path that was learned over EVPN (a spine AS in its AS path).
      # Such paths have a remote VTEP next hop; FRR 10.7 installs the VRF->VPN->VRF copy with the copy's MPLS
      # label read as the VNI (implicit-null 3 -> bytes 00 00 33 -> "VNI 51", which no leaf has), blackholing that
      # ECMP share (2026-11-28, LB /32s via bgp_listen rule 30). Importing VRFs get remote prefixes from EVPN by RT
      # with the right VNI; the local leak is only for what this leaf originated (connected subnets, its own BGP
      # neighbors, the external VRF's fw-wan routes). Runs at export from the source VRF, inside the leaf.
      for vrf in local.role_vrfs : [
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-LOCAL-VPN rule 1 action 'deny'",
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-LOCAL-VPN rule 1 match as-path 'AS-FROM-SPINES'",
      ]
    ],
    [
      # A VRF without L2VNIs has an empty subnet prefix-list, so rule 10 below gets no match line. Only the
      # external VRF (ext_l3) may then permit everything (it leaks fw-wan's default into the local VRFs); any
      # other empty VRF denies, or it would re-export the default it imported (DT-090: lylat_infra and
      # lylat_service re-originated 0.0.0.0/0 with RT 6200/6600 after their VLANs moved out).
      for vrf in local.role_vrfs : [
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-EVPN rule 10 action 'permit'",
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-LOCAL-VPN rule 10 action '${length(vrf.l2) > 0 || vrf.ext_l3 ? "permit" : "deny"}'",
        "set policy route-map RM-${upper(vrf.vrf)}-CONNECTED-TO-BGP rule 10 action '${length(vrf.l2) > 0 || vrf.ext_l3 ? "permit" : "deny"}'",
        "set policy route-map RM-${upper(vrf.vrf)}-CONNECTED-TO-BGP rule 100 action 'deny'",
      ]
    ],
    [
      # A VRF advertises into EVPN only what it originated. FRR's "advertise ipv4/ipv6 unicast" turns every best
      # route of the VRF into a type-5, including routes another VRF's RT brought in, which then go out again under
      # this VRF's RD and RT (DT-090: imported defaults looping with labels 6200/6600/6700/6900; 2026-11-28: the
      # lylat-k8s LB /32s re-advertised by lylat-dns and lylat-lan as RD :5300/:6900). Rule 7 drops anything that
      # carries a fabric RT, the imported default included. The external VRF is exempt: it originates fw-wan's
      # default, and fw-wan's routes are not ours to judge by community.
      for vrf in local.role_vrfs : [
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-EVPN rule 7 action 'deny'",
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-EVPN rule 7 match extcommunity 'EC-FABRIC-RT'",
      ] if !vrf.ext_l3
    ],
    [
      # IPv6 (step 8): rule 20 lets the VRF's IPv6 L2VNI subnets through the same route-maps (rule 10 matches
      # IPv4 only, rule 100 denies the rest); BGP-TO-EVPN rule 9 keeps them out of type-5 (hosts come as type-2).
      for vrf in local.role_vrfs : [
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-LOCAL-VPN rule 20 action 'permit'",
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-LOCAL-VPN rule 20 match ipv6 address prefix-list 'PL6-${upper(vrf.vrf)}-L2VNI-SUBNETS'",
        "set policy route-map RM-${upper(vrf.vrf)}-CONNECTED-TO-BGP rule 20 action 'permit'",
        "set policy route-map RM-${upper(vrf.vrf)}-CONNECTED-TO-BGP rule 20 match ipv6 address prefix-list 'PL6-${upper(vrf.vrf)}-L2VNI-SUBNETS'",
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-EVPN rule 9 action 'deny'",
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-EVPN rule 9 match ipv6 address prefix-list 'PL6-${upper(vrf.vrf)}-L2VNI-SUBNETS'",
      ] if contains(local.ipv6_vrfs, vrf.vrf)
    ],
    [
      for vrf in local.role_vrfs : [
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-LOCAL-VPN rule 10 match ip address prefix-list 'PL-${upper(vrf.vrf)}-L2VNI-SUBNETS'",
        "set policy route-map RM-${upper(vrf.vrf)}-CONNECTED-TO-BGP rule 10 match ip address prefix-list 'PL-${upper(vrf.vrf)}-L2VNI-SUBNETS'",
      ] if length(vrf.l2) > 0
    ],
    [
      # No type-5 for the VRF's own L2VNI subnets: their hosts come as type-2 (symmetric IRB host routes), and every
      # leaf of the VRF has the subnet locally anyway. (Was per-VRF rules <vni>/<vni>+50 in RM-EVPN-SPINE-EXPORT,
      # which also caught leaked copies of other VRFs' subnets; rule 7 covers those now.)
      for vrf in local.role_vrfs : [
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-EVPN rule 8 action 'deny'",
        "set policy route-map RM-${upper(vrf.vrf)}-BGP-TO-EVPN rule 8 match ip address prefix-list 'PL-${upper(vrf.vrf)}-L2VNI-SUBNETS'",
      ] if length(vrf.l2) > 0
    ],
    [
      # Over eBGP a leaf would re-advertise the EVPN routes it learned from one spine to the other: deny
      # anything that already passed a spine (a spine's AS in the path) toward the spines. One rule per
      # spine AS.
      [
        for i, as in local.spine_as_numbers : [
          "set policy as-path-list AS-FROM-SPINES rule ${(i + 1) * 10} action 'permit'",
          "set policy as-path-list AS-FROM-SPINES rule ${(i + 1) * 10} regex '_${as}_'",
        ]
      ],
      "set policy route-map RM-EVPN-SPINE-EXPORT rule 1 action 'deny'",
      "set policy route-map RM-EVPN-SPINE-EXPORT rule 1 match as-path 'AS-FROM-SPINES'",
      "set policy route-map RM-EVPN-SPINE-EXPORT rule 65535 action 'permit'",
    ]
  ])
}
