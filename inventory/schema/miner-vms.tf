variable "miner_vms" {
  description = "Miner VM addresses (roots/miner-vms and ansible/inventory/tfvars.py). %d = the Proxmox node id."
  type = object({
    management_address = string # e.g. "10.20.99.%d/16"
    vlan_id            = number
    data_address       = string # e.g. "10.99.0.%d/24"
    data_gateway       = string
  })
}
