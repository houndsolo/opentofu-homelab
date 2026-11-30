# Proxmox HA across the service VMs (ha.tf), against the real inventory (vms.auto.tfvars).
mock_provider "proxmox" {}

run "ha_groups" {
  command = plan
  assert {
    condition = (
      local.ha_groups.logging == tolist(["loki01", "loki02", "loki03"]) && local.ha_groups.dns == tolist(["dns01", "dns02"]) &&
      local.ha_groups.bao == tolist(["bao01", "bao02", "bao03"]) && length(local.ha_groups) == 10
    )
    error_message = "Every service role is an HA group (logging = loki01-03, dns = dns01/02, ...)."
  }
  assert {
    condition = (
      proxmox_harule.spread["logging"].rule == "spread-logging" &&
      proxmox_harule.spread["logging"].type == "resource-affinity" &&
      proxmox_harule.spread["logging"].affinity == "negative" &&
      proxmox_harule.spread["logging"].resources == toset(["vm:1134", "vm:1135", "vm:1136"]) &&
      proxmox_harule.spread["dns"].resources == toset(["vm:5301", "vm:5302"])
    )
    error_message = "Each HA group's VMs are kept on separate nodes by one negative resource-affinity rule."
  }
  assert {
    condition = alltrue([
      for g, names in local.ha_groups :
      length(distinct([for n in names : var.vms[n].node])) == length(names)
    ])
    error_message = "The inventory creates each HA group's VMs on separate nodes (otherwise HA would migrate one right away)."
  }
}

# A group larger than the cluster gets no rule (PVE would drop it as infeasible). With only two
# cluster nodes, the 3-VM groups (logging, metrics, bao) lose their rule; pairs keep theirs.
run "ha_group_larger_than_cluster" {
  command = plan
  variables {
    nodes = {
      management_prefix = "10.20.7.0/24"
      cluster_api_node  = "fichina"
      proxmox = {
        fichina  = { id = 11 }
        macbeth  = { id = 12 }
        greatfox = { id = 20, standalone = true }
      }
    }
  }
  assert {
    condition = (
      local.ha_cluster_node_count == 2 &&
      !contains(keys(proxmox_harule.spread), "metrics") && !contains(keys(proxmox_harule.spread), "logging") &&
      contains(keys(proxmox_harule.spread), "dns") && length(local.ha_groups.logging) == 3
    )
    error_message = "Groups with more VMs than cluster nodes get no spread rule; smaller groups keep theirs."
  }
  expect_failures = [check.ha_group_size]
}
