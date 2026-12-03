# Proxmox hosts. Keys are the real PVE node names. The ID drives addresses, VM IDs, MACs and
# AS numbers (see inventory/README.md "How IDs become names and addresses"): keep it stable,
# unique and in 1..99.
nodes = {
  management_prefix = "10.20.7.0/24" # host management IP = cidrhost(prefix, id): pve1 -> 10.20.7.11
  cluster_api_node  = "pve1"         # the default proxmox provider talks to this node's API
  proxmox = {
    pve1 = { id = 11, cpus = 8 } # cpus = physical cores; only roots/miner-vms reads it
    pve2 = { id = 12, cpus = 8 }
    pve3 = { id = 13, cpus = 16 }
    # The one host outside the cluster. inventory/provider-config/proxmox-providers.tf looks it up
    # by the name "greatfox" for the proxmox.greatfox provider, so that name is required.
    greatfox = { id = 20, cpus = 8, standalone = true }
  }
}
