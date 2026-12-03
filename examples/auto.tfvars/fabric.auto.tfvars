# Fabric-wide settings, the physical leaves and the spines. One "proxmox" leaf VM per host in
# nodes.auto.tfvars is generated; don't list those here.
fabric = {
  settings = {
    underlay_as_base         = 64700               # leaf/spine AS = this + its id: pve1's leaf 64711, spine-1 64701
    route_target_as          = 64700               # L2VNI route targets: 64700:<vni>, the same on every leaf
    loopback_ipv4_prefix     = "10.255.240.0/24"   # router-ID = .<id>
    loopback_ipv6_prefix     = "fd69:255:240::/64" # VTEP address = ::<id>
    loopback_interface       = "dum240"            # VyOS dummy interface holding both loopbacks
    management_prefix        = "10.20.10.0/24"     # leaf eth0 / API address = .<id> ...
    management_prefix_length = 16                  # ... with this prefix length: 10.20.10.11/16

    # Optional (shown with the lab's values). null or absent = not managed.
    # vxlan_mtu = 9119 # default; tenant side (VM NICs, vxlan0, br0)
    # outer_mtu = 9189 # default; underlay side (leaf-spine links, loopback)
    ntp_servers               = ["10.20.0.1"]    # default ["0.pool.ntp.org", "1.pool.ntp.org"]; [] = don't manage
    leaf_ntp_vrf              = "mgmt"           # VRF the leaf NTP client runs in
    leaf_prometheus_exporters = { vrf = "mgmt" } # node-exporter :9100 and frr-exporter :9342 on each leaf
    leaf_syslog = {                              # every leaf sends to every host (RFC 5424)
      hosts = ["10.20.11.34", "10.20.11.35"]
      vrf   = "mgmt"
      # port = 514, protocol = "tcp", facility = "all", level = "info"
    }
    spine_syslog = { host = "10.5.11.101" } # UDP 514, RFC 3164; port, facility, topics optional
  }

  leaves = {
    border_l3 = {
      role             = "external_l3" # proxmox, external_l2 or external_l3
      id               = 18            # unique across leaves, spines and nodes (shared loopback prefix and AS rule)
      access_interface = "eth3"        # toward the router / hosts
    }
    rack_l2 = {
      role             = "external_l2"
      id               = 42
      access_interface = "eth3"
      spine_uplink     = "ether10" # spine port facing this leaf, when it isn't ether<id>
    }
  }

  # At least one spine. On a leaf, spine N is ethN; on a spine, leaf <id> is ether<id>.
  spines = {
    spine-1 = {
      management_ip = "10.20.0.5" # RouterOS REST API at http://<management_ip>
      id            = 1
      # uplink_interface = "eth5" # leaf-side port, when it isn't eth<id>
    }
    spine-2 = {
      management_ip = "10.20.0.6"
      id            = 2
    }
  }
}
