# Miner VM addresses, used by roots/miner-vms and the Ansible inventory. %d = the Proxmox node id.
miner_vms = {
  management_address = "10.20.99.%d/16" # eth0 on vmbr0, no gateway
  vlan_id            = 999              # eth1: VRF lylat-miner (vnis.auto.tfvars)
  data_address       = "10.99.0.%d/24"
  data_gateway       = "10.99.0.1"
}
