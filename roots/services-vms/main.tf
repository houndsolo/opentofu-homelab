locals {
  selected_vms = { for name, vm in var.vms : name => vm if vm.owner == "services-vms" }
  dhcp_vms     = { for name, vm in local.selected_vms : name => vm if vm.role == "dhcp" }
}

module "dhcp_macs" {
  source = "../../modules/services/dhcp/macs"
  vms    = local.dhcp_vms
  vnis   = var.vnis
  # Kea HA NIC on its own L2VNI, after the DHCP data NICs.
  ha_vlan_id = var.l2vnis["ha_dhcp"].vlan_id
}

module "vm" {
  source             = "../../modules/proxmox/vm"
  for_each           = local.selected_vms
  name               = each.key
  configure_data_ips = each.value.role != "dhcp"
  vm = merge(each.value, each.value.role == "dhcp" ? {
    # The VM module adds management as net0. The DHCP data NICs come only from the VNI
    # inventory (modules/services/dhcp/macs); a network_devices list in vms.auto.tfvars is replaced.
    network_devices = module.dhcp_macs.network_devices[each.key]
  } : {})
  vm_config   = each.value.image == "vyos" && !var.vm_dns_vyos ? var.vm_config : merge(var.vm_config, local.vm_dns_config) # dns.tf
  ssh_pubkeys = local.ssh_pubkeys
  vm_images   = var.vm_images
}
