locals {
  # Dynamic eBGP neighbors in a VRF (vnis[].bgp_listen; the Talos nodes' Cilium BGP): a peer-group with listen
  # ranges, the leaf answering as local_as (no-prepend replace-as: the neighbors only ever see local_as, whichever
  # leaf they reach), import only /32s inside accept_prefixes, export nothing. The accepted routes join the VRF's
  # BGP table, so RM-<VRF>-BGP-TO-EVPN sends them into EVPN as type-5 (RM-EVPN-SPINE-EXPORT only drops the exact
  # L2VNI subnets) and the VRF's existing route-targets decide who imports them.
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
