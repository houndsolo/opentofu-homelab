# Checks the generated miner VMs against the real inventory.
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
      module.vm["venom"].name == "xmr-venom" &&
      local.miner_vms["venom"].vm_id == 9917 &&
      local.miner_vms["venom"].management_address == "10.20.99.17/16" &&
      local.miner_vms["venom"].network_devices[0].ipv4_address == "10.99.0.17/24" &&
      local.miner_vms["venom"].config.cpu_cores == 16
    )
    error_message = "xmr-venom: VM 9917, 10.20.99.17/16, 10.99.0.17/24, 16 vCPUs."
  }
  assert {
    condition     = module.greatfox_vm["greatfox"].name == "xmr-greatfox" && local.miner_vms["greatfox"].vm_id == 9920
    error_message = "greatfox gets xmr-greatfox (VM 9920) through the greatfox provider."
  }
}
