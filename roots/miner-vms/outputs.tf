output "miner_vms" {
  description = "Each miner VM: VM ID, host, addresses, vCPUs."
  value = {
    for name, vm in local.miner_vms : "xmr-${name}" => {
      vm_id      = vm.vm_id
      node       = vm.node
      management = vm.management_address
      data       = vm.network_devices[0].ipv4_address
      cpu_cores  = vm.config.cpu_cores
    }
  }
}
