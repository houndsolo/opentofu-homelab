# One Debian VM per Proxmox host for Monero mining. Only the VM: ansible/xmrig.yml installs the miner.
# Example, venom (node id 17): xmr-venom, VM 9917, eth0 10.20.99.17/16, eth1 10.99.0.17/24, 16 vCPUs.
locals {
  miner_vms = {
    for name, node in var.nodes.proxmox : name => {
      node               = name
      vm_id              = 9900 + node.id
      image              = "debian13"
      management_address = format(var.miner_vms.management_address, node.id) # eth0, vmbr0

      # eth1: fabric VLAN 999 (VRF lylat-miner), default route out to the internet.
      network_devices = [{
        bridge       = "vmbr4000"
        vlan_id      = var.miner_vms.vlan_id
        ipv4_address = format(var.miner_vms.data_address, node.id)
        ipv4_gateway = var.miner_vms.data_gateway
      }]

      config = {
        cpu_cores    = floor(node.cpus * 2 * 0.5) # 50% of the host threads: node.cpus = physical cores, 2 threads each
        cpu_type     = "host"                     # RandomX needs the real CPU flags (AES, AVX2)
        memory_mb    = 6144                       # RandomX: 3 GB of 1 GB hugepages + 384 MB of 2 MB ones (ansible/xmrig.yml)
        disk_size_gb = 10
        started      = true  # running after create; note an apply also starts a VM you stopped by hand
        on_boot      = false # autostart is handled outside tofu
        ssh_username = "mechanic"
        ssh_pubkeys  = ["desktop"]
        tags         = ["opentofu", "debian", "xmr"]
      }
    }
  }
}

# Two blocks only because greatfox needs its own provider (a provider can't be picked per VM).
module "vm" {
  source   = "../../modules/proxmox/vm"
  for_each = { for name, node in var.nodes.proxmox : name => node if !node.standalone }

  name        = "xmr-${each.key}"
  vm          = local.miner_vms[each.key]
  vm_config   = var.vm_config
  vm_images   = var.vm_images
  ssh_pubkeys = local.ssh_pubkeys
}

module "greatfox_vm" {
  source   = "../../modules/proxmox/vm"
  for_each = { for name, node in var.nodes.proxmox : name => node if node.standalone }

  providers = {
    proxmox = proxmox.greatfox
  }

  name        = "xmr-${each.key}"
  vm          = local.miner_vms[each.key]
  vm_config   = var.vm_config
  vm_images   = var.vm_images
  ssh_pubkeys = local.ssh_pubkeys
}
