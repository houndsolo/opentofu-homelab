# Talos Kubernetes cluster, day 0 and the lifecycle after it: Image Factory schematic + nocloud image on cephfs
# (image.tf), the node VMs from the inventory (vms.tf, owner = "talos"), machine secrets and configs, config apply,
# OS upgrades, bootstrap and Kubernetes upgrades (talos.tf), Cilium as an inline manifest (cilium.tf).
# Everything that needs a running cluster (LB pool + BGP, storage, HTTPS Gateway, database, apps, monitoring) is a
# separate root, roots/talos-addons: providers that talk to the Kubernetes API can't be configured from a cluster
# that the same plan creates (README.md#why-two-roots).
locals {
  nodes         = { for name, vm in var.vms : name => vm if vm.owner == "talos" }
  control_plane = { for name, vm in local.nodes : name => vm if vm.role == "controlplane" }
  workers       = { for name, vm in local.nodes : name => vm if vm.role == "worker" }

  # The NIC with the default gateway is the node's zone NIC (eth1, lylat-k8s): its address is the kubelet/etcd
  # node IP Kubernetes reports. tofu and talosctl reach every node on its management address (eth0, on-link from
  # a0-nix), so that is the Talos API endpoint.
  node_ip = {
    for name, vm in local.nodes : name => split("/", one([
      for nic in vm.network_devices : nic.ipv4_address if nic.ipv4_gateway != null
    ]))[0]
  }
  management_ip = { for name, vm in local.nodes : name => split("/", vm.management_address)[0] }
  # The node's lylat-telemetry address (metrics listeners, log pushes); null when the VM has no NIC there.
  telemetry_ip = {
    for name, vm in local.nodes : name => try(split("/", one([
      for nic in vm.network_devices : nic.ipv4_address
      if nic.ipv4_address != null && cidrsubnet("${split("/", coalesce(nic.ipv4_address, "0.0.0.0/32"))[0]}/${split("/", var.talos.telemetry_subnet)[1]}", 0, 0) == var.talos.telemetry_subnet
    ]))[0], null)
  }

  first_control_plane = sort(keys(local.control_plane))[0] # bootstraps etcd
  cluster_endpoint    = "https://${var.talos.endpoint_vip}:6443"

  # The zone the nodes live in (vnis.auto.tfvars): the VRF whose L2VNI holds node_subnet.
  k8s_zone = one([
    for vrf in var.vnis : vrf if anytrue([for l2 in values(vrf.l2) : cidrsubnet("${l2.anycast_gw_ip}/${l2.anycast_gw_cidr}", 0, 0) == var.talos.node_subnet])
  ])
  k8s_segment = one([for l2 in values(local.k8s_zone.l2) : l2 if cidrsubnet("${l2.anycast_gw_ip}/${l2.anycast_gw_cidr}", 0, 0) == var.talos.node_subnet])
}

# Inventory sanity the vms schema can't express (it doesn't know about Talos).
check "talos_inventory" {
  assert {
    condition     = length(local.control_plane) % 2 == 1 && length(local.control_plane) >= 3
    error_message = "Talos needs an odd number (>= 3) of control plane VMs for etcd quorum; have ${length(local.control_plane)}."
  }
  assert {
    condition     = alltrue([for name, ip in local.node_ip : cidrsubnet("${ip}/${split("/", var.talos.node_subnet)[1]}", 0, 0) == var.talos.node_subnet])
    error_message = "Every Talos VM's default-gateway NIC must be in talos.node_subnet (${var.talos.node_subnet})."
  }
  assert {
    condition     = alltrue([for vm in values(local.nodes) : vm.image == "talos"])
    error_message = "Talos VMs boot the image this root downloads: set image = \"talos\"."
  }
  assert {
    condition     = alltrue([for vm in values(local.nodes) : length(try(vm.config.ssh_pubkeys, [])) == 0])
    error_message = "Talos has no ssh and ignores cloud-init users: leave config.ssh_pubkeys empty."
  }
  assert {
    condition     = alltrue([for name in keys(local.control_plane) : local.telemetry_ip[name] != null])
    error_message = "Every control plane needs a NIC in talos.telemetry_subnet (${var.talos.telemetry_subnet}): etcd's metrics listener binds it."
  }
  assert {
    condition     = !contains(values(local.management_ip), var.talos.endpoint_vip) && !contains(values(local.node_ip), var.talos.endpoint_vip)
    error_message = "talos.endpoint_vip must not be a node address."
  }
}

# Cilium's side of the BGP peering (talos.cilium) must match the leaves' side (vnis: the zone's bgp_listen):
# both are written down once each, this keeps them in step.
check "bgp_matches_leaves" {
  assert {
    condition = try(
      local.k8s_zone.bgp_listen.remote_as == var.talos.cilium.bgp.local_asn &&
      local.k8s_zone.bgp_listen.local_as == var.talos.cilium.bgp.peer_asn &&
      local.k8s_segment.anycast_gw_ip == var.talos.cilium.bgp.peer_address &&
      alltrue([for pool in values(var.talos.cilium.lb_pools) : contains(local.k8s_zone.bgp_listen.accept_prefixes, pool)]) &&
      alltrue([for ip in values(local.node_ip) : anytrue([for r in local.k8s_zone.bgp_listen.ranges : cidrsubnet("${ip}/${split("/", r)[1]}", 0, 0) == r])]),
      false
    )
    error_message = "talos.cilium.bgp / lb_pools don't match the ${try(local.k8s_zone.vrf, "node_subnet's")} VRF's bgp_listen in vnis.auto.tfvars (remote_as = local_asn, local_as = peer_asn, peer_address = anycast gateway, every pool in accept_prefixes, every node in ranges)."
  }
}
