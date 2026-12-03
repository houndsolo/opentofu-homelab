# One miner VM per Proxmox host (roots/miner-vms, Ansible inventory). %d = the node id.
miner_vms = {
  management_address = "10.20.99.%d/16" # eth0 on vmbr0, no gateway
  vlan_id            = 9                # eth1: a VLAN from vnis.auto.tfvars with a way out
  data_address       = "10.9.99.%d/16"
  data_gateway       = "10.9.0.1"
}
