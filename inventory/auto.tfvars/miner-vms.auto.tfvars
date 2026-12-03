miner_vms = {
  hostname_prefix          = "xmr-"
  vm_id_offset             = 9900 # 9911-9917, greatfox 9920
  management_prefix        = "10.20.99.0/24"
  management_prefix_length = 16  # eth0 10.20.99.<node id>/16
  vlan_id                  = 999 # lylat-miner, 10.99.0.<node id>/24 via 10.99.0.1 (vnis.auto.tfvars)
  cpu_fraction             = 0.5 # of nodes.proxmox.<host>.cpus (physical cores)
}
