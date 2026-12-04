# The node VMs: every vms entry with owner = "talos", through the shared VM module (same disk/NIC/cloud-init
# handling as every other VM). Talos-specific settings come from the inventory entry (no ssh keys; image "talos").
module "vm" {
  source   = "../../modules/proxmox/vm"
  for_each = local.nodes
  name     = each.key
  vm       = each.value
  # The VM module's cloud-init writes the NIC addresses (ip_config) Talos reads on the nocloud platform; no user,
  # no keys (Talos has neither). DNS comes from the machine config, not cloud-init.
  vm_config = var.vm_config
  vm_images = merge(var.vm_images, {
    # A literal, not the download's id: an unknown value during a re-download would plan a disk change on
    # every VM. depends_on below orders the first download before the VMs.
    talos = { import_image = local.boot_image_id, tags = ["opentofu", "talos"] }
  })
  ssh_pubkeys = local.ssh_pubkeys

  depends_on = [proxmox_download_file.talos]
}

# Proxmox HA spread rules, as in roots/services-vms/ha.tf: each group's VMs (k8s-cp, k8s-worker) never share a
# host, so a host failure costs at most one control plane (etcd keeps quorum) and one worker.
locals {
  ha_cluster_node_count = length([for node in values(var.nodes.proxmox) : node if !node.standalone])
  ha_groups = {
    for g in distinct(compact([for vm in values(local.nodes) : try(vm.ha.group, null)])) :
    g => sort([for name, vm in local.nodes : name if try(vm.ha.group, null) == g])
  }
}

resource "proxmox_harule" "spread" {
  for_each  = { for g, names in local.ha_groups : g => names if length(names) >= 2 && length(names) <= local.ha_cluster_node_count }
  rule      = "spread-${each.key}"
  type      = "resource-affinity"
  affinity  = "negative"
  comment   = "Managed by OpenTofu (roots/talos): ${join(", ", each.value)} on separate nodes"
  resources = [for name in each.value : module.vm[name].ha_resource_id]
}

check "talos_placement" {
  assert {
    condition     = alltrue([for vm in values(local.nodes) : !var.nodes.proxmox[vm.node].standalone])
    error_message = "Talos VMs never go on the standalone host (greatfox is often off)."
  }
  assert {
    # At most (n-1)/2 control planes per host: any one host down still leaves etcd quorum (5 CPs: max 2 per host).
    condition     = alltrue([for h in distinct([for vm in values(local.control_plane) : vm.node]) : length([for vm in values(local.control_plane) : vm if vm.node == h]) <= floor((length(local.control_plane) - 1) / 2)])
    error_message = "Too many control planes on one host: one host down must not cost etcd quorum (max (n-1)/2 per host)."
  }
  assert {
    condition     = alltrue([for g, names in local.ha_groups : length(distinct([for n in names : local.nodes[n].node])) == length(names)])
    error_message = "Each HA group's VMs start on separate hosts (otherwise HA migrates one right away)."
  }
}
