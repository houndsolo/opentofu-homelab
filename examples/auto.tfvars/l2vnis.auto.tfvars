# Standalone L2VNIs for HA peer traffic (keepalived adverts, Kea HA, gossip): no VRF, no gateway,
# no DHCP. VIPs stay on the client-facing NICs. Lab numbering: app id aa -> VLAN 10aa, VNI 50aa,
# 10.50.aa.0/24; a VM's address keeps its usual host octet. VNIs and VLANs must not reuse any
# from vnis.auto.tfvars.
l2vnis = {
  # The DHCP pair's link: each DHCP VM gets a NIC here after its data NICs, .1 and .2 of prefix.
  ha_dhcp = {
    vni         = 5009
    vlan_id     = 1009
    prefix      = "10.50.9.0/24" # not configured on the fabric; the hosts' addresses come from it
    description = "DHCP Kea HA (dhcp01 .1, dhcp02 .2)"
  }
  ha_proxy = {
    vni         = 5010
    vlan_id     = 1010
    prefix      = "10.50.10.0/24"
    description = "proxy keepalived (proxy01 .50, proxy02 .51)"
    # roles = ["proxmox"]   # default: only the Proxmox hosts' leaves
    # on_standalone = false # default: not on the standalone host's leaf
  }
}
