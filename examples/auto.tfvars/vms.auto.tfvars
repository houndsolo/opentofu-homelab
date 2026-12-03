# Every VM in one map. `owner` picks the root that creates it; services-vms and talos VMs also
# take a `role`. Names become DNS names (<vm> and <vm>.mgmt). VM IDs and addresses must be unique.
vms = {
  dns01 = {
    owner              = "services-vms"
    role               = "dns" # configured by services-config (BIND)
    node               = "pve1"
    vm_id              = 5301
    image              = "debian13"      # key in vm_images
    management_address = "10.20.53.1/16" # eth0 on vmbr0, static IPv4 CIDR, required
    # gateway          = "10.20.0.1"     # optional, on the management NIC
    ha = { group = "dns" } # Proxmox HA; never on a node with another VM of the group
    network_devices = [    # eth1, eth2, ... in this order
      {
        # A DNS VM needs exactly one NIC with ipv4_address + ipv4_gateway: BIND listens there.
        bridge       = "vmbr4000"
        vlan_id      = 8 # Proxmox tags it; the guest sees an untagged NIC
        ipv4_address = "10.8.53.1/16"
        ipv4_gateway = "10.8.0.1" # the anycast gateway on the local leaf
        # ipv6_address, ipv6_gateway, mac_address, model, mtu, disconnected
      },
    ]
    config = { # any vm_config key, plus the cloud-init user and keys
      cpu_cores    = 2
      memory_mb    = 2048
      ssh_username = "admin"
      ssh_pubkeys  = ["desktop"] # names from inventory/ssh_pubkeys.tf
    }
  }
  dns02 = {
    owner              = "services-vms"
    role               = "dns"
    node               = "pve2"
    vm_id              = 5302
    image              = "debian13"
    management_address = "10.20.53.2/16"
    ha                 = { group = "dns" }
    network_devices = [
      { bridge = "vmbr4000", vlan_id = 8, ipv4_address = "10.8.53.2/16", ipv4_gateway = "10.8.0.1" },
    ]
    config = { cpu_cores = 2, memory_mb = 2048, ssh_username = "admin", ssh_pubkeys = ["desktop"] }
  }

  # The DHCP pair: exactly two or none, VyOS image. No network_devices: services-config gives them
  # one NIC per VLAN with a dhcp block plus the ha_dhcp link.
  dhcp01 = {
    owner              = "services-vms"
    role               = "dhcp"
    node               = "pve1"
    vm_id              = 6701
    image              = "vyos"
    management_address = "10.20.67.1/16"
    ha                 = { group = "dhcp" }
  }
  dhcp02 = {
    owner              = "services-vms"
    role               = "dhcp"
    node               = "pve2"
    vm_id              = 6702
    image              = "vyos"
    management_address = "10.20.67.2/16"
    ha                 = { group = "dhcp" }
  }

  # nginx reverse proxy pair (certs + services-config); VIP proxy-vip in vips.auto.tfvars.
  proxy01 = {
    owner              = "services-vms"
    role               = "proxy"
    node               = "pve2"
    vm_id              = 5150
    image              = "debian13"
    management_address = "10.20.11.50/16"
    ha                 = { group = "proxy" }
    network_devices = [
      { bridge = "vmbr4000", vlan_id = 2, ipv4_address = "10.2.11.50/16", ipv4_gateway = "10.2.0.1" },
      { bridge = "vmbr4000", vlan_id = 1010, ipv4_address = "10.50.10.50/24" }, # l2vnis.ha_proxy, no gateway
    ]
    config = { ssh_username = "admin", ssh_pubkeys = ["desktop"] }
  }
  proxy02 = {
    owner              = "services-vms"
    role               = "proxy"
    node               = "pve3"
    vm_id              = 5151
    image              = "debian13"
    management_address = "10.20.11.51/16"
    ha                 = { group = "proxy" }
    network_devices = [
      { bridge = "vmbr4000", vlan_id = 2, ipv4_address = "10.2.11.51/16", ipv4_gateway = "10.2.0.1" },
      { bridge = "vmbr4000", vlan_id = 1010, ipv4_address = "10.50.10.51/24" },
    ]
    config = { ssh_username = "admin", ssh_pubkeys = ["desktop"] }
  }

  # An ordinary VM (roots/workloads); nothing configures it after cloud-init.
  app01 = {
    owner              = "workloads"
    node               = "pve3"
    vm_id              = 8001
    image              = "debian13"
    management_address = "10.20.80.1/16"
    network_devices = [
      { bridge = "vmbr4000", vlan_id = 9, ipv4_address = "10.9.80.1/16", ipv4_gateway = "10.9.0.1" },
    ]
    config = {
      cpu_cores    = 2
      disk_size_gb = 40
      ssh_username = "admin"
      ssh_pubkeys  = ["desktop"]
    }
  }

  # Override of a generated leaf VM: the key is <fabric_vms.hostname_prefix><node>. Only the fields
  # set here change; node, vm_id and management_address may be left out.
  vtep-pve3 = {
    owner  = "fabric-vms"
    config = { cpu_cores = 4, memory_mb = 4096 }
  }

  # Talos Kubernetes nodes (roots/talos): role controlplane or worker, image "talos" (an entry
  # roots/talos adds itself), no ssh keys (Talos has no cloud-init user).
  k8s-cp01 = {
    owner              = "talos"
    role               = "controlplane"
    node               = "pve1"
    vm_id              = 10011
    image              = "talos"
    management_address = "10.20.100.11/16" # eth0: Talos API and the API VIP (talos.endpoint_vip)
    network_devices = [
      { bridge = "vmbr4000", vlan_id = 100, ipv4_address = "10.100.100.11/16", ipv4_gateway = "10.100.0.1" },
    ]
    config = { cpu_cores = 4, memory_mb = 4096, cpu_type = "x86-64-v3", datastore_id = "local-lvm" }
  }
  k8s-w01 = {
    owner              = "talos"
    role               = "worker"
    node               = "pve2"
    vm_id              = 10021
    image              = "talos"
    management_address = "10.20.100.21/16"
    ha                 = { group = "k8s-worker" }
    network_devices = [
      { bridge = "vmbr4000", vlan_id = 100, ipv4_address = "10.100.100.21/16", ipv4_gateway = "10.100.0.1" },
    ]
    config = { cpu_cores = 4, memory_mb = 8192, cpu_type = "x86-64-v3", disk_size_gb = 50 }
  }
}
