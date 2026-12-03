# Two blocks because a provider alias cannot be chosen per instance (same as fabric-vms).
module "vm" {
  source   = "../../modules/proxmox/vm"
  for_each = { for name, node in var.nodes.proxmox : name => node if !node.standalone }

  name        = "${var.miner_vms.hostname_prefix}${each.key}"
  vm          = local.miner_vms[each.key]
  vm_config   = var.vm_config
  ssh_pubkeys = local.ssh_pubkeys
  vm_images   = var.vm_images
}

module "greatfox_vm" {
  source   = "../../modules/proxmox/vm"
  for_each = { for name, node in var.nodes.proxmox : name => node if node.standalone }

  providers = {
    proxmox = proxmox.greatfox
  }

  name        = "${var.miner_vms.hostname_prefix}${each.key}"
  vm          = local.miner_vms[each.key]
  vm_config   = var.vm_config
  ssh_pubkeys = local.ssh_pubkeys
  vm_images   = var.vm_images
}
