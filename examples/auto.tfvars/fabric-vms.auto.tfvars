# The generated leaf VM on every Proxmox host. Its management address comes from
# fabric.settings (management_prefix + node id); hardware defaults from vm_config.
fabric_vms = {
  hostname_prefix = "vtep-" # VM name = prefix + node: vtep-pve1
  vm_id_offset    = 700     # VM ID = node id + offset: 711
  # Data NICs in order: eth1 = spine 1, eth2 = spine 2, eth3 = access trunk. The leaf config
  # assumes this order (spine N on ethN, access port eth<spines + 1>).
  underlay_bridges = ["vmbr4001", "vmbr4002", "vmbr4000"]
}
