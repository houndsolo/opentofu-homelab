# Talos Kubernetes cluster (roots/talos, roots/talos-addons). Nodes are the owner = "talos" VMs in
# vms.auto.tfvars; the zone is the "k8s" VRF in vnis.auto.tfvars. Every field: inventory/schema/talos.tf.
talos = {
  cluster_name       = "lab-k8s"
  talos_version      = "v1.14.7" # installed OS; a bump upgrades the nodes in place (-parallelism=1)
  config_contract    = "v1.14"   # the version the cluster was created with; never bumped
  kubernetes_version = "v1.37.1"
  extensions         = ["siderolabs/qemu-guest-agent"]
  # extra_kernel_args = ["net.ifnames=0"] # default: eth0..ethN in Proxmox NIC order

  endpoint_vip  = "10.20.100.10"        # Kubernetes API, a Talos VIP on the control planes' eth0
  endpoint_name = "k8s-api.lylat.space" # optional: certificate SAN (add the DNS record yourself)

  node_subnet  = "10.100.0.0/16" # the zone segment (VLAN 100)
  pod_cidr     = "10.102.0.0/16" # default; must not overlap node_subnet, service_cidr or lb_pools
  service_cidr = "10.103.0.0/16" # default; the Talos default 10.96.0.0/12 would overlap
  nameservers  = ["10.8.53.53"]
  time_servers = ["10.20.0.1"]
  # log_endpoint = "10.55.18.101:5044" # optional: node logs over TCP to this address

  cilium = {
    version  = "1.20.5"
    lb_pools = { default = "10.101.0.0/16" } # each also in the zone's bgp_listen.accept_prefixes
    bgp = {
      local_asn    = 65057        # the cluster's AS
      peer_asn     = 65000        # the leaves' local_as toward it
      peer_address = "10.100.0.1" # the zone's anycast gateway = the local leaf
      # speakers   = "workers"    # or "all"
    }
  }
}
