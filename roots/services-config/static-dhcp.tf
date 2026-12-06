# Static DHCP reservations (Kea static-mapping) for clients outside the VM inventory, e.g. laptops.
# Entries: static-dhcp.auto.tfvars. module.dhcp (dhcp.tf) puts each one into the scope whose subnet holds
# its address, on both servers of the pair, and refuses an address outside every scope or inside a
# dynamic range. dns-records.tf adds <name> = A <ip> (and the PTR) to the generated records.

variable "static_dhcp" {
  description = "Static DHCP reservations: name => { mac, ip }. The name is both the Kea mapping and the DNS host name."
  type = map(object({
    mac = string
    ip  = string
  }))
  default = {}

  validation {
    condition     = alltrue([for name, entry in var.static_dhcp : can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", name))])
    error_message = "static_dhcp names must be lowercase DNS labels (a-z, 0-9, -)."
  }
  validation {
    condition     = alltrue([for name, entry in var.static_dhcp : can(regex("^([0-9a-f]{2}:){5}[0-9a-f]{2}$", entry.mac))])
    error_message = "static_dhcp MACs must be lowercase and colon-separated (aa:bb:cc:dd:ee:ff)."
  }
  validation {
    condition     = alltrue([for name, entry in var.static_dhcp : can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}$", entry.ip)) && can(cidrhost("${entry.ip}/32", 0))])
    error_message = "static_dhcp ip must be a plain IPv4 address (no prefix length)."
  }
  validation {
    condition = (
      length(distinct([for entry in values(var.static_dhcp) : entry.ip])) == length(var.static_dhcp) &&
      length(distinct([for entry in values(var.static_dhcp) : entry.mac])) == length(var.static_dhcp)
    )
    error_message = "Each static_dhcp ip and mac may appear only once."
  }
}

locals {
  static_dhcp_dns_hosts = { for name, entry in var.static_dhcp : name => { A = entry.ip } }
  # A reservation must not take over a name the inventory already generates (VM, VIP, node, leaf, spine, proxy).
  static_dhcp_clashes = sort(setintersection(keys(var.static_dhcp), setunion(
    keys(local.proxmox_dns_hosts), keys(local.spine_dns_hosts), keys(local.leaf_dns_hosts), keys(local.vm_dns_hosts),
    keys(local.vip_dns_hosts), keys(local.proxy_dns_hosts),
  )))
}

check "static_dhcp_names_unique" {
  assert {
    condition     = length(local.static_dhcp_clashes) == 0
    error_message = "static_dhcp names clash with generated DNS records: ${join(", ", local.static_dhcp_clashes)}. Pick another name."
  }
}
