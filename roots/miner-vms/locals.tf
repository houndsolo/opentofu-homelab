locals {
  # The miners' fabric segment: the vnis L2 entry with miner_vms.vlan_id (exactly one).
  miner_l2 = one(flatten([
    for l3 in var.vnis : [
      for l2 in values(l3.l2) : merge(l2, { vrf = l3.vrf }) if l2.vlan_id == var.miner_vms.vlan_id
    ]
  ]))
  miner_gw_cidr = "${local.miner_l2.anycast_gw_ip}/${local.miner_l2.anycast_gw_cidr}"

  miner_vms = {
    for name, node in var.nodes.proxmox : name => {
      image              = var.miner_vms.image
      node               = name
      vm_id              = var.miner_vms.vm_id_offset + node.id
      management_address = "${cidrhost(var.miner_vms.management_prefix, node.id)}/${var.miner_vms.management_prefix_length}"
      network_devices = [{
        bridge       = var.miner_vms.data_bridge
        vlan_id      = local.miner_l2.vlan_id
        ipv4_address = "${cidrhost(local.miner_gw_cidr, node.id)}/${local.miner_l2.anycast_gw_cidr}"
        ipv4_gateway = local.miner_l2.anycast_gw_ip
      }]
      config = {
        # CPU sizing: the host's physical cores times miner_vms.cpu_fraction.
        cpu_cores    = max(1, floor(node.cpus * var.miner_vms.cpu_fraction))
        cpu_type     = var.miner_vms.cpu_type
        memory_mb    = var.miner_vms.memory_mb
        disk_size_gb = var.miner_vms.disk_size_gb
        started      = var.miner_vms.started
        on_boot      = var.miner_vms.on_boot
        tags         = var.miner_vms.tags
        ssh_username = var.miner_vms.ssh_username
        ssh_pubkeys  = var.miner_vms.ssh_pubkeys
      }
    }
  }
}

check "miner_inputs" {
  assert {
    condition     = alltrue([for node in values(var.nodes.proxmox) : node.cpus != null])
    error_message = "Every nodes.proxmox host needs cpus (physical cores) for its miner VM."
  }
}
