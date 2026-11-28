# Cilium, rendered locally (no cluster access) into the control planes' cluster.inlineManifests: Talos applies it at
# bootstrap, so the nodes go Ready without a second root. Values: manifests/cilium/values.yaml (shared with
# `helm template` for validation) plus what the inventory decides (pod CIDR, version).
#
# Talos specifics (Talos docs "Deploying Cilium CNI"): no kube-proxy (kubeProxyReplacement), API via KubePrism
# (localhost:7445), cgroup v2 already mounted at /sys/fs/cgroup, capabilities without SYS_MODULE (Talos forbids
# loading modules from pods).
# Routing: native, autoDirectNodeRoutes. Every node sits on one flat L2 segment (lylat-k8s, 10.100/16), so pod
# routes are plain next hops on eth1 and pod traffic is not wrapped in VXLAN inside the fabric's VXLAN.
data "helm_template" "cilium" {
  name         = "cilium"
  namespace    = "kube-system"
  repository   = "https://helm.cilium.io"
  chart        = "cilium"
  version      = var.talos.cilium.version
  kube_version = trimprefix(var.talos.kubernetes_version, "v")

  values = [
    file("${path.module}/manifests/cilium/values.yaml"),
    yamlencode({
      ipv4NativeRoutingCIDR = var.talos.pod_cidr
    }),
  ]
}
