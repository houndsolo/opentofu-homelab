# Miner VM generation against the real inventory (nodes, vnis, miner-vms tfvars).
mock_provider "proxmox" {}
mock_provider "proxmox" {
  alias = "greatfox"
}

run "miner_vms" {
  command = plan

  assert {
    condition     = length(local.miner_vms) == length(var.nodes.proxmox)
    error_message = "One miner VM per Proxmox host, greatfox included."
  }
  assert {
    condition = (
      local.miner_vms["venom"].vm_id == 9917 && local.miner_vms["fichina"].vm_id == 9911 &&
      local.miner_vms["greatfox"].vm_id == 9920
    )
    error_message = "VM ID = 9900 + node id."
  }
  assert {
    condition = (
      local.miner_vms["venom"].management_address == "10.20.99.17/16" &&
      local.miner_vms["greatfox"].management_address == "10.20.99.20/16"
    )
    error_message = "eth0 = 10.20.99.<node id>/16."
  }
  assert {
    condition = (
      local.miner_l2.vrf == "lylat-miner" &&
      local.miner_vms["venom"].network_devices[0].bridge == "vmbr4000" &&
      local.miner_vms["venom"].network_devices[0].vlan_id == 999 &&
      local.miner_vms["venom"].network_devices[0].ipv4_address == "10.99.0.17/24" &&
      local.miner_vms["venom"].network_devices[0].ipv4_gateway == "10.99.0.1"
    )
    error_message = "eth1 = vmbr4000 VLAN 999 (lylat-miner), 10.99.0.<node id>/24 via the anycast gateway 10.99.0.1."
  }
  assert {
    condition = alltrue([
      for name, vm in local.miner_vms :
      vm.config.cpu_cores == max(1, floor(var.nodes.proxmox[name].cpus * var.miner_vms.cpu_fraction)) &&
      vm.config.cpu_type == "host"
    ])
    error_message = "vCPUs = floor(host cores * cpu_fraction), CPU type host."
  }
  assert {
    condition     = module.vm["venom"].name == "xmr-venom" && module.greatfox_vm["greatfox"].name == "xmr-greatfox"
    error_message = "Cluster hosts use the default provider, greatfox the greatfox alias; names are xmr-<host>."
  }
}
