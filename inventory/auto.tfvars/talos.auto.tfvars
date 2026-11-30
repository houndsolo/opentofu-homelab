# Talos Kubernetes cluster (roots/talos + roots/talos-addons). Schema: inventory/schema/talos.tf. Nodes: the
# owner = "talos" entries in vms.auto.tfvars. Zone: lylat-k8s in vnis.auto.tfvars. Address block 10.100.0.0/13: nodes 10.100/16,
# LoadBalancer pool 10.101/16, pods 10.102/16, Services 10.103/16, 10.104-10.107 reserved.
#
# Versions checked 2026-11-27: Talos v1.14.7 (latest stable; v1.15 is beta), its default Kubernetes v1.37.1,
# Cilium 1.20.5, provider siderolabs/talos 0.12.0 (Talos SDK v1.14.0).
talos = {
  cluster_name       = "lylat-k8s"
  talos_version      = "v1.14.7"
  config_contract    = "v1.14" # pinned at creation: never bump on upgrades
  kubernetes_version = "v1.37.1"

  # qemu-guest-agent: Proxmox sees the IPs and shuts the VM down cleanly. No iscsi-tools/util-linux-tools:
  # ceph-csi RBD uses the kernel rbd module (in the Talos kernel), CephFS the kernel ceph client; neither needs
  # an extension (iscsi-tools is for Longhorn/democratic-csi/OpenEBS).
  extensions = ["siderolabs/qemu-guest-agent"]

  endpoint_vip  = "10.20.100.10"
  endpoint_name = "k8s-api.lylat.space"

  node_subnet  = "10.100.0.0/16"
  pod_cidr     = "10.102.0.0/16"     # per-node /24s; native routing on the node segment, masqueraded when leaving
  service_cidr = "10.103.0.0/16"     # ClusterIPs (cluster DNS 10.103.0.10); never routed by the fabric
  nameservers  = ["10.8.53.53"]      # lab DNS VIP (lylat-dns; lylat-k8s imports 700:5300)
  time_servers = ["10.20.10.255"]    # fw-wan, on-link on mgmt (what the leaves use)
  log_endpoint = "10.55.18.101:5044" # loki-telemetry-vip (vips.auto.tfvars): Alloy Talos listener on loki01-03

  # etcd on Ceph RBD: write latency ~30 ms average, stalls of 1-15 s (2026-11-29/30). 300/3000 ms rides out
  # the short ones without a leader election (owner's decision 2026-11-30); the disks are the real fix.
  etcd_heartbeat_ms = 300
  etcd_election_ms  = 3000

  cilium = {
    version  = "1.20.5"
    lb_pools = { default = "10.101.0.0/16" } # its own /16, outside the node segment (= bgp_listen.accept_prefixes)
    bgp = {
      local_asn    = 65057        # the cluster
      peer_asn     = 65000        # leaves' local-as toward it (vnis.auto.tfvars lylat-k8s bgp_listen.local_as)
      peer_address = "10.100.0.1" # anycast gateway of lylat-k8s = the leaf of whichever host the VM runs on
    }
  }
}
