output "miner_vms" {
  description = "One miner VM per Proxmox host: name, VM ID, node, addresses, vCPUs (input for the miner playbook)."
  value = {
    for name, vm in merge(module.vm, module.greatfox_vm) : name => {
      name               = vm.name
      vm_id              = vm.vm_id
      node_name          = vm.node_name
      management_address = vm.management_address
      data_address       = local.miner_vms[name].network_devices[0].ipv4_address
      cpu_cores          = local.miner_vms[name].config.cpu_cores
      ssh_username       = var.miner_vms.ssh_username
    }
  }
}
