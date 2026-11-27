output "nodes" {
  description = "Talos nodes: role, Proxmox host it was created on, VM id, management (Talos API) and node (Kubernetes) IP."
  value = {
    for name, vm in local.nodes : name => {
      role          = vm.role
      host          = vm.node
      vm_id         = vm.vm_id
      management_ip = local.management_ip[name]
      node_ip       = local.node_ip[name]
    }
  }
}

output "cluster_endpoint" {
  description = "Kubernetes API (Talos L2 VIP on the control planes' management NIC)."
  value       = local.cluster_endpoint
}

output "schematic_id" {
  description = "Image Factory schematic of every node (extensions + kernel args)."
  value       = talos_image_factory_schematic.this.id
}

output "installer_image" {
  description = "Installer image the nodes run/upgrade to."
  value       = local.installer_image
}

output "cilium_manifest_sha256" {
  description = "Hash of the rendered Cilium manifest in the control planes' inlineManifests (the patch itself is hidden in plans)."
  value       = sha256(data.helm_template.cilium.manifest)
}

output "ha_groups" {
  description = "Proxmox HA groups and their VMs (kept on separate hosts)."
  value       = local.ha_groups
}

# Credentials: only on request, never written to disk by this root.
#   tofu -chdir=roots/talos output -raw talosconfig > ~/.talos/config      (chmod 600)
#   tofu -chdir=roots/talos output -raw kubeconfig  > ~/.kube/lylat-k8s    (chmod 600; roots/talos-addons reads it)
output "talosconfig" {
  description = "talosctl client config (admin)."
  value       = data.talos_client_configuration.this.talos_config
  sensitive   = true
}

output "kubeconfig" {
  description = "Cluster-admin kubeconfig (server = the VIP)."
  value       = talos_cluster_kubeconfig.this.kubeconfig_raw
  sensitive   = true
}
