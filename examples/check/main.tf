# Loads every example tfvars file against the real variable schema (the *.variables.tf links to
# inventory/schema/) plus the cross-file rules the roots rely on. No providers, no state:
# `tofu init && tofu plan` succeeds only when every example is valid. See README.md.

terraform {
  required_version = ">= 1.9.0"
}

# The same provider-free module the fabric roots use to list every leaf.
module "leaves" {
  source = "../../modules/fabric/leaves"
  fabric = var.fabric
  nodes  = var.nodes
}

# Leaf VM NIC MACs (fabric-vms); checks node IDs are 1..99 and the bridge names.
module "macs" {
  source           = "../../modules/fabric/macs"
  nodes            = var.nodes.proxmox
  underlay_bridges = var.fabric_vms.underlay_bridges
}

locals {
  l2_segments = merge(
    { for l2 in flatten([for l3 in var.vnis : values(l3.l2)]) : tostring(l2.vlan_id) => l2 },
    { for l2 in values(var.l2vnis) : tostring(l2.vlan_id) => l2 },
  )
  vm_nics = flatten([
    for name, vm in var.vms : [for nic in coalesce(vm.network_devices, []) : merge(nic, { vm = name })]
  ])
  dhcp_vlans = flatten([for l3 in var.vnis : [for l2 in values(l3.l2) : l2 if l2.dhcp != null]])
  fabric_ids = concat(
    [for node in values(var.nodes.proxmox) : node.id],
    [for leaf in values(var.fabric.leaves) : leaf.id],
    [for spine in values(var.fabric.spines) : spine.id],
  )
  sited_vms   = { for name, vm in var.vms : name => vm if vm.owner != "fabric-vms" }
  lb_prefixes = flatten([for l3 in var.vnis : l3.bgp_listen == null ? [] : l3.bgp_listen.accept_prefixes])
}

output "checked" {
  description = "What the examples describe, once every rule below holds."
  value = {
    leaves = sort(keys(module.leaves.leaves))
    vms    = sort(keys(var.vms))
    vrfs   = [for l3 in var.vnis : l3.vrf]
    # OpenTofu only validates a variable something reads: list every one so all are checked.
    inputs = length(keys({
      fabric                 = var.fabric, fabric_vms = var.fabric_vms, l2vnis = var.l2vnis, miner_vms = var.miner_vms,
      nodes                  = var.nodes, proxmox_settings = var.proxmox_settings, pve_network = var.pve_network,
      containers             = local.container_images, talos = var.talos, vips = var.vips, vm_config = var.vm_config,
      vm_images              = var.vm_images, vms = var.vms, vnis = var.vnis, dns_hosts = var.dns_hosts, dns_records = var.dns_records,
      pve_api_token          = var.pve_api_token, greatfox_api_token = var.greatfox_api_token, vyos_api_key = var.vyos_api_key,
      routeros_username      = var.routeros_username, routeros_password = var.routeros_password,
      state_passphrase       = var.state_passphrase, cloudflare = var.cloudflare,
      grafana_admin_password = var.grafana_admin_password, pve_exporter_token = var.pve_exporter_token,
      snmp_v3_auths          = var.snmp_v3_auths, loki_s3 = var.loki_s3, mimir_s3 = var.mimir_s3,
      app_db_passwords       = var.app_db_passwords, k8s_metrics = var.k8s_metrics, arr_cephfs_key = var.arr_cephfs_key,
      dns_tsig_secret        = var.dns_tsig_secret, k8s_ceph_key = var.k8s_ceph_key, k8s_cephfs_key = var.k8s_cephfs_key,
      k8s_s3                 = var.k8s_s3, cnpg_s3 = var.cnpg_s3, netbox_cephfs_key = var.netbox_cephfs_key,
      forgejo_cephfs_key     = var.forgejo_cephfs_key, nextcloud_cephfs_key = var.nextcloud_cephfs_key,
      k8s_app_secrets        = var.k8s_app_secrets,
    }))
  }

  precondition {
    condition     = contains(keys(var.nodes.proxmox), "greatfox")
    error_message = "inventory/provider-config/proxmox-providers.tf needs a host named greatfox."
  }
  precondition {
    condition     = length(distinct(local.fabric_ids)) == length(local.fabric_ids)
    error_message = "Node, leaf and spine IDs share the loopback prefix and the AS rule: they must be unique."
  }
  precondition {
    condition = alltrue([for vm in values(local.sited_vms) : contains(keys(var.nodes.proxmox), vm.node)]) && alltrue([
      for name, vm in var.vms : vm.owner != "fabric-vms" || contains([for n in keys(var.nodes.proxmox) : "${var.fabric_vms.hostname_prefix}${n}"], name)
    ])
    error_message = "Every VM's node is in nodes.proxmox; a fabric-vms override is named <hostname_prefix><node>."
  }
  precondition {
    condition = (
      length(distinct([for vm in values(local.sited_vms) : vm.vm_id])) == length(local.sited_vms) &&
      length(distinct([for vm in values(local.sited_vms) : split("/", vm.management_address)[0]])) == length(local.sited_vms)
    )
    error_message = "VM IDs and management addresses must be unique."
  }
  precondition {
    condition = alltrue([
      for vm in values(var.vms) : vm.image == null || contains(keys(var.vm_images), coalesce(vm.image, "-")) || (vm.owner == "talos" && vm.image == "talos")
    ])
    error_message = "A VM's image must be a vm_images key (talos VMs: \"talos\")."
  }
  precondition {
    condition     = alltrue([for vm in values(var.vms) : alltrue([for k in vm.config.ssh_pubkeys : contains(keys(local.ssh_pubkeys), k)])])
    error_message = "config.ssh_pubkeys names must exist in inventory/ssh_pubkeys.tf."
  }
  precondition {
    condition     = alltrue([for nic in local.vm_nics : nic.vlan_id == null || contains(keys(local.l2_segments), tostring(nic.vlan_id))])
    error_message = "Every VM NIC's vlan_id must be an L2VNI in vnis or l2vnis."
  }
  precondition {
    condition = alltrue([
      for l2 in values(var.l2vnis) : !contains(flatten([for l3 in var.vnis : concat([l3.vni, l3.vlan_id], flatten([for x in values(l3.l2) : [x.vni, x.vlan_id]]))]), l2.vni) &&
      !contains(flatten([for l3 in var.vnis : concat([l3.vni, l3.vlan_id], flatten([for x in values(l3.l2) : [x.vni, x.vlan_id]]))]), l2.vlan_id)
    ])
    error_message = "l2vnis must not reuse a VNI or VLAN from vnis."
  }
  precondition {
    condition = alltrue([
      for l2 in local.dhcp_vlans : l2.vlan_id >= 1 && l2.vlan_id <= 99 &&
      cidrhost("${l2.anycast_gw_ip}/${l2.anycast_gw_cidr}", 0) == cidrhost("10.${l2.vlan_id}.67.1/${l2.anycast_gw_cidr}", 0)
    ]) && contains(keys(var.l2vnis), "ha_dhcp") == (length([for vm in values(var.vms) : vm if vm.role == "dhcp"]) > 0)
    error_message = "DHCP VLANs are 1..99 with a subnet holding 10.<VLAN>.67.1/.2; a DHCP pair needs l2vnis.ha_dhcp."
  }
  precondition {
    condition     = alltrue([for vip in values(var.vips) : contains([for vm in values(var.vms) : coalesce(vm.role, "-")], vip.role)])
    error_message = "Every VIP's role must be the role of some VM."
  }
  precondition {
    condition = alltrue([for pool in values(var.talos.cilium.lb_pools) : contains(local.lb_prefixes, pool)]) && alltrue([
      for vm in values(var.vms) : vm.owner != "talos" || contains([for nic in coalesce(vm.network_devices, []) : coalesce(nic.ipv4_gateway, "-")], var.talos.cilium.bgp.peer_address)
    ])
    error_message = "Each talos.cilium.lb_pools CIDR is a bgp_listen.accept_prefixes entry; talos VMs use bgp.peer_address as their gateway."
  }
  precondition {
    condition     = contains(keys(local.l2_segments), tostring(var.miner_vms.vlan_id))
    error_message = "miner_vms.vlan_id must be an L2VNI in vnis."
  }
  precondition {
    condition = alltrue([
      for k in keys(var.proxmox_settings.datacenter) : k == "cluster" || try(var.nodes.proxmox[k].standalone, false)
    ])
    error_message = "proxmox_settings.datacenter keys are \"cluster\" or the standalone host's name."
  }
}
