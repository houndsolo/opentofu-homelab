# One network profile for every cluster host (not the standalone one), so NIC names must be the
# same on all of them. Map keys become interface names: eths 7 -> eth7, bonds 0 -> bond0,
# bridges 4000 -> vmbr4000, vlans 2 on port vmbr4000 -> vmbr4000.2.
pve_network = {
  eths = {
    0    = { mtu = 9119, description = "mgmt" }
    22   = { mtu = 9600, description = "ceph" }
    23   = { mtu = 9600, description = "ceph" }
    4001 = { mtu = 9189, description = "link to spine 1" }
    4002 = { mtu = 9189, description = "link to spine 2" }
  }

  bonds = {
    0 = {
      mtu                   = 9600
      slaves                = ["eth22", "eth23"]
      bond_mode             = "802.3ad"
      bond_xmit_hash_policy = "layer3+4"
      description           = "ceph" # optional
    }
  }

  bridges = {
    0 = {
      mtu         = 9119
      description = "mgmt"
      vlan_aware  = false
      ports       = ["eth0"]
      ipv4 = {
        cidrhost_prefix = "10.20.7.0/24" # host address = .<node id>: pve1 -> 10.20.7.11
        cidr            = 16             # configured prefix length: 10.20.7.11/16
      }
      # gateway = "10.20.0.1" # optional, the same on every host
    }
    27 = {
      mtu         = 9600
      description = "ceph public"
      ports       = ["bond0.27"]
      ipv4        = { cidrhost_prefix = "10.27.0.0/24", cidr = 16 }
    }
    # The VLAN-aware access bridge every VM NIC plugs into (with a VLAN tag), and the leaf VM's
    # eth3 trunk. No ports: it only connects VMs on this host to their leaf.
    4000 = { mtu = 9119, description = "fabric access", vlan_aware = true }
    4001 = { mtu = 9189, description = "leaf to spine 1", ports = ["eth4001"] }
    4002 = { mtu = 9189, description = "leaf to spine 2", ports = ["eth4002"] }
  }

  vlans = {
    # A host address in a tenant VLAN, behind the local leaf's anycast gateway.
    2 = {
      port        = "vmbr4000"
      mtu         = 1500
      description = "web ui"
      gateway     = "10.2.0.1" # default route of every host
      ipv4        = { cidrhost_prefix = "10.2.0.0/24", cidr = 16 }
    }
    27 = { port = "bond0", mtu = 9600, description = "ceph public" }
  }
}
