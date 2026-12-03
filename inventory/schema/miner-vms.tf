variable "miner_vms" {
  description = "One Monero miner VM per Proxmox host (roots/miner-vms). Only the VMs: the miner is installed later (Ansible)."
  type = object({
    hostname_prefix = optional(string, "xmr-")
    vm_id_offset    = optional(number, 9900) # VM ID = offset + node id (xmr-venom = 9917, xmr-greatfox = 9920)
    # eth0 (vmbr0, no gateway) = cidrhost(management_prefix, node id) / management_prefix_length.
    management_prefix        = string
    management_prefix_length = number
    # eth1: this fabric VLAN on data_bridge. Its subnet and gateway come from the vnis L2 entry with this VLAN;
    # address = cidrhost(<subnet>, node id), default route via the anycast gateway.
    vlan_id     = number
    data_bridge = optional(string, "vmbr4000")
    # vCPUs = max(1, floor(nodes.proxmox[<host>].cpus * cpu_fraction)).
    cpu_fraction = optional(number, 0.5)
    image        = optional(string, "debian13") # a key in vm_images
    cpu_type     = optional(string, "host")     # RandomX wants the host's AES/AVX2
    memory_mb    = optional(number, 4096)       # RandomX dataset (~2.1 GB) + hugepages + OS
    disk_size_gb = optional(number, 10)
    started      = optional(bool, true)  # running after create, so cloud-init and Ansible can reach it
    on_boot      = optional(bool, false) # power/autostart is handled outside this root
    ssh_username = optional(string, "mechanic")
    ssh_pubkeys  = optional(list(string), ["desktop"]) # names from inventory/ssh_pubkeys.tf
    tags         = optional(list(string), ["opentofu", "debian", "xmr"])
  })
  validation {
    condition     = var.miner_vms.cpu_fraction > 0 && var.miner_vms.cpu_fraction <= 1
    error_message = "miner_vms.cpu_fraction must be in (0, 1]."
  }
  validation {
    condition     = can(cidrhost(var.miner_vms.management_prefix, 0)) && !strcontains(var.miner_vms.management_prefix, ":")
    error_message = "miner_vms.management_prefix must be an IPv4 CIDR."
  }
}
