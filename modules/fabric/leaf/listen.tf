locals {
  # Dynamic eBGP neighbors in a VRF (vnis[].bgp_listen; the Talos nodes' Cilium BGP): a peer-group with listen
  # ranges, the leaf answering as local_as (no-prepend replace-as: the neighbors only ever see local_as, whichever
  # leaf they reach), import only /32s inside accept_prefixes, export nothing, leak the /32s to the local VRFs. The accepted routes join the VRF's
  # BGP table, so RM-<VRF>-BGP-TO-EVPN sends them into EVPN as type-5 (it drops only routes with a fabric RT and the exact
  # L2VNI subnets) and the VRF's existing route-targets decide who imports them. Their local copies in other VRFs
  # (rule 30 below) carry this VRF's RT, so those VRFs don't advertise them again.
  bgp_listen_vrfs = { for name, vrf in local.role_vrfs : name => vrf if vrf.bgp_listen != null }

  bgp_listen_commands = flatten([
    for name, vrf in local.bgp_listen_vrfs : [
      [
        for i, prefix in vrf.bgp_listen.accept_prefixes : [
          "set policy prefix-list PL-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-IN rule ${(i + 1) * 10} action 'permit'",
          "set policy prefix-list PL-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-IN rule ${(i + 1) * 10} prefix '${prefix}'",
          "set policy prefix-list PL-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-IN rule ${(i + 1) * 10} ge '32'",
        ]
      ],
      "set policy route-map RM-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-IN rule 10 action 'permit'",
      "set policy route-map RM-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-IN rule 10 match ip address prefix-list 'PL-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-IN'",
      "set policy route-map RM-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-IN rule 100 action 'deny'",
      "set policy route-map RM-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-OUT rule 100 action 'deny'",
      # The pool needn't be an L2VNI subnet (lylat-k8s: nodes 10.100/16, pool 10.101/16). The vpn export route-map
      # only lets the L2VNI subnets through (policy.tf rule 10/20), so rule 30 adds the accepted /32s: the VRFs that
      # import this one's RT on the SAME leaf (lylat-dns, lylat-external) get them locally, the others via EVPN.
      # Rule 25: only the /32s THIS leaf learned from its own nodes (AS path = the nodes' AS). Copies of the
      # /32s learned over EVPN (spine AS in the path) must not be leaked: FRR 10.7 installs such a VRF->VPN->VRF
      # copy of an EVPN path with a bogus VXLAN id (seen as "label 51" / "encap ip6 id 51", a VNI no leaf has),
      # which blackholed every other flow to the LB IPs from lylat-lan and lylat-dns (2026-11-28). Those VRFs
      # import the same /32s straight from EVPN (RT 700:<vni>) with the right VNI anyway.
      "set policy route-map RM-${upper(name)}-BGP-TO-LOCAL-VPN rule 25 action 'deny'",
      "set policy route-map RM-${upper(name)}-BGP-TO-LOCAL-VPN rule 25 match as-path 'AS-FROM-SPINES'",
      "set policy route-map RM-${upper(name)}-BGP-TO-LOCAL-VPN rule 30 action 'permit'",
      "set policy route-map RM-${upper(name)}-BGP-TO-LOCAL-VPN rule 30 match ip address prefix-list 'PL-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-IN'",
      "set vrf name ${name} protocols bgp peer-group ${vrf.bgp_listen.peer_group} remote-as '${vrf.bgp_listen.remote_as}'",
      "set vrf name ${name} protocols bgp peer-group ${vrf.bgp_listen.peer_group} local-as ${vrf.bgp_listen.local_as} no-prepend replace-as",
      "set vrf name ${name} protocols bgp peer-group ${vrf.bgp_listen.peer_group} address-family ipv4-unicast route-map import 'RM-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-IN'",
      "set vrf name ${name} protocols bgp peer-group ${vrf.bgp_listen.peer_group} address-family ipv4-unicast route-map export 'RM-${upper(name)}-${upper(vrf.bgp_listen.peer_group)}-OUT'",
      "set vrf name ${name} protocols bgp peer-group ${vrf.bgp_listen.peer_group} address-family ipv4-unicast maximum-prefix '${vrf.bgp_listen.max_prefixes}'",
      "set vrf name ${name} protocols bgp peer-group ${vrf.bgp_listen.peer_group} address-family ipv4-unicast soft-reconfiguration inbound",
      vrf.bgp_listen.bfd ? ["set vrf name ${name} protocols bgp peer-group ${vrf.bgp_listen.peer_group} bfd"] : [],
      [for range in vrf.bgp_listen.ranges : "set vrf name ${name} protocols bgp listen range ${range} peer-group '${vrf.bgp_listen.peer_group}'"],
    ]
  ])
}
