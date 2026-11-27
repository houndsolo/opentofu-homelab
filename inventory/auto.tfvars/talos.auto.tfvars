# Talos Kubernetes cluster (roots/talos + roots/talos-addons). Schema: inventory/schema/talos.tf. Nodes: the
# owner = "talos" entries in vms.auto.tfvars. Zone: lylat-k8s (Z = 57) in vnis.auto.tfvars.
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

  endpoint_vip  = "10.20.57.10"
  endpoint_name = "k8s-api.lylat.space"

  node_subnet  = "10.57.0.0/16"
  nameservers  = ["10.8.53.53"]   # lab DNS VIP (lylat-dns; lylat-k8s imports 700:5300)
  time_servers = ["10.20.10.255"] # fw-wan, on-link on mgmt (what the leaves use)

  cilium = {
    version  = "1.20.5"
    lb_pools = { default = "10.57.200.0/24" } # host octets 10-99 are app ids; .200.x is the LB-IPAM range
    bgp = {
      local_asn    = 65057       # the cluster
      peer_asn     = 65000       # leaves' local-as toward it (vnis.auto.tfvars lylat-k8s bgp_listen.local_as)
      peer_address = "10.57.0.1" # anycast gateway of lylat-k8s = the leaf of whichever host the VM runs on
    }
  }
}
