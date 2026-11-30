# Talos: machine secrets, per-node machine configs, config apply + OS upgrades (talos_machine), bootstrap +
# Kubernetes upgrades (talos_cluster), kubeconfig and talosconfig.
#
# Secrets: talos_machine_secrets (cluster CA, etcd CA, bootstrap token, encryption keys) lives in this root's
# state, which is encrypted (state-encryption.tf, PBKDF2 + AES-GCM, passphrase in state.secret.auto.tfvars, as for
# certs/radius/services-config). So do the rendered machine configs and the kubeconfig. Nothing is written to disk:
# `tofu output -raw talosconfig` / `kubeconfig` when you need them (README.md#secrets).
resource "talos_machine_secrets" "this" {
  talos_version = var.talos.config_contract

  lifecycle {
    # New secrets = a new cluster (every node would be re-keyed). Remove this only to rebuild from scratch.
    prevent_destroy = true
  }
}

locals {
  installer_image = data.talos_image_factory_urls.installer.urls.installer

  # Talos 1.14 config is multi-document (v1.14 contract): the generated config already holds KubeletConfig,
  # KubeNetworkConfig, KubePrismConfig (7445), KubeProxyConfig, KubeFlannelCNIConfig, UnattendedInstallConfig, ...
  # and rejects the old v1alpha1 fields for them ("already set in v1alpha1 config"). Each patch below is one
  # document of a kind: Talos merges it into the generated document of the same kind (and name).
  common_documents = [
    {
      # Booted from the nocloud disk image, so nothing is installed at first boot; this is what upgrades use.
      apiVersion   = "v1alpha1"
      kind         = "UnattendedInstallConfig"
      installer    = { image = local.installer_image }
      provisioning = { diskSelector = { match = "disk.dev_path == \"${var.talos.install_disk}\"" } }
    },
    {
      # Node IP = the zone NIC (eth1), not mgmt, Ceph or telemetry.
      apiVersion = "v1alpha1"
      kind       = "KubeNodeConfig"
      nodeIP     = { validSubnets = [var.talos.node_subnet] }
    },
    {
      apiVersion     = "v1alpha1"
      kind           = "KubeNetworkConfig"
      podSubnets     = [var.talos.pod_cidr]
      serviceSubnets = [var.talos.service_cidr]
    },
    {
      # No Flannel: Cilium is the CNI (control planes' KubeInlineManifestConfig "cilium").
      apiVersion = "v1alpha1"
      kind       = "KubeFlannelCNIConfig"
      "$patch"   = "delete"
    },
    {
      # Lab DNS VIP; the generated ResolverConfig's hostDNS (CoreDNS forwards to the node) stays.
      apiVersion  = "v1alpha1"
      kind        = "ResolverConfig"
      nameservers = [for ns in var.talos.nameservers : { address = ns }]
    },
    {
      apiVersion = "v1alpha1"
      kind       = "TimeSyncConfig"
      ntp        = { servers = var.talos.time_servers }
    },
  ]
  # A blackhole route per LB pool on every node. Cilium answers an LB IP only in eBPF, for its Service's
  # protocol/port; anything else (ping, a closed port) reached the kernel, which has no route for the pool and
  # sent it back out its default route to the leaf, which routed it to the node again: a loop until TTL ran out
  # ("Time to live exceeded" from 10.100.0.1, 2026-11-28). Service traffic is caught by eBPF before the routing
  # lookup and is unaffected; the rest is now dropped on the node. (Talos 1.14 has no "unreachable" route type.)
  lb_blackhole_documents = [
    for name, cidr in var.talos.cilium.lb_pools : {
      apiVersion = "v1alpha1"
      kind       = "BlackholeRouteConfig"
      name       = cidr
    }
  ]

  # Logs off the node (they otherwise live only in the in-memory ring buffers, minutes of etcd under load):
  # service logs as JSON lines (v1alpha1 machine.logging) and the kernel log (KmsgLogConfig), both to the Alloy
  # Talos listener behind the Loki telemetry VIP. Applied live, no reboot; host = the sender's telemetry address.
  logging_documents = var.talos.log_endpoint == null ? [] : [
    yamlencode({ machine = { logging = { destinations = [{ endpoint = "tcp://${var.talos.log_endpoint}/", format = "json_lines" }] } } }),
    yamlencode({ apiVersion = "v1alpha1", kind = "KmsgLogConfig", name = "loki", url = "tcp://${var.talos.log_endpoint}/" }),
  ]

  controlplane_documents = [
    {
      # Cilium replaces kube-proxy (kubeProxyReplacement). A control-plane-only document.
      apiVersion = "v1alpha1"
      kind       = "KubeProxyConfig"
      enabled    = false
    },
    {
      # Talos API (apid) certificate: also valid for the VIP and its name. Still a v1alpha1 field in 1.14.
      machine = { certSANs = compact([var.talos.endpoint_vip, var.talos.endpoint_name]) }
      cluster = {
        # etcd peers on the zone segment (no separate etcd document in 1.14).
        etcd = { advertisedSubnets = [var.talos.node_subnet] }
      }
    },
    {
      apiVersion    = "v1alpha1"
      kind          = "KubeAPIServerConfig"
      certExtraSANs = compact([var.talos.endpoint_vip, var.talos.endpoint_name])
    },
    {
      # Gateway API CRDs before Cilium needs them (gatewayAPI.enabled in manifests/cilium/values.yaml): Talos applies
      # external manifests at bootstrap and re-syncs them on `talosctl upgrade-k8s` (server-side apply).
      apiVersion = "v1alpha1"
      kind       = "KubeExternalManifestConfig"
      name       = "gateway-api-crds"
      url        = "https://github.com/kubernetes-sigs/gateway-api/releases/download/${var.talos.cilium.gateway_api}/standard-install.yaml"
    },
    {
      # Metrics for mon01/02 (outside the cluster). Talos binds scheduler and controller-manager to 127.0.0.1;
      # their kubelet liveness probes call https://localhost:10259/10257, so the bind is 0.0.0.0, not the telemetry
      # IP (/metrics needs a bearer token; only /healthz-style paths are anonymous). Leader election with slack
      # (lease 60 s, renew 40 s instead of 15/10 s): an etcd/API stall of 10-30 s no longer makes every
      # controller give up its lease and restart at once (2026-11-30 02:15:46Z). Failover takes up to 60 s.
      # kube-scheduler reads leader election from its config file (flags are ignored with --config).
      apiVersion = "v1alpha1"
      kind       = "KubeSchedulerConfig"
      extraArgs  = { "bind-address" = "0.0.0.0" }
      config     = { leaderElection = { leaseDuration = "60s", renewDeadline = "40s", retryPeriod = "5s" } }
    },
    {
      apiVersion = "v1alpha1"
      kind       = "KubeControllerManagerConfig"
      extraArgs = {
        "bind-address"                = "0.0.0.0"
        "leader-elect-lease-duration" = "60s"
        "leader-elect-renew-deadline" = "40s"
        "leader-elect-retry-period"   = "5s"
      }
    },
    {
      # Layer-2 VIP for the Kubernetes API on the management NIC (eth0 with net.ifnames=0): gratuitous ARP from
      # the etcd-elected holder. mgmt is flat, switched L2 (10.20/16), so it follows the VIP wherever HA moves a VM.
      apiVersion = "v1alpha1"
      kind       = "Layer2VIPConfig"
      name       = var.talos.endpoint_vip
      link       = "eth0"
    },
  ]
  # Drop the control-plane NoSchedule taint when control planes may run workloads.
  control_plane_scheduling_patch = yamlencode({
    apiVersion = "v1alpha1"
    kind       = "KubeNodeConfig"
    taints     = { "node-role.kubernetes.io/control-plane" = { "$patch" = "delete" } }
  })

  # Cilium at bootstrap (nodes stay NotReady without a CNI). Talos re-syncs it on upgrade-k8s, so a Cilium-only
  # bump also needs `talosctl upgrade-k8s --to <current version>` (README.md#upgrades). Marked sensitive only to
  # keep ~1800 lines of rendered chart out of every plan; output cilium_manifest_sha256 shows when it changes.
  cilium_patch = sensitive(yamlencode({
    apiVersion = "v1alpha1"
    kind       = "KubeInlineManifestConfig"
    name       = "cilium"
    manifest   = data.helm_template.cilium.manifest
  }))

  # YAML strings first: the document objects have different types, a conditional over them can't be typed.
  common_yaml       = concat([for doc in local.common_documents : yamlencode(doc)], [for doc in local.lb_blackhole_documents : yamlencode(doc)], local.logging_documents)
  controlplane_yaml = concat([for doc in local.controlplane_documents : yamlencode(doc)], var.talos.allow_scheduling_on_control_planes ? [local.control_plane_scheduling_patch] : [], [local.cilium_patch])
  # Per control plane: etcd's metrics listener on its own telemetry address (plain http :2381, the client port
  # stays mTLS) and the Raft timers (talos.etcd_*_ms).
  etcd_yaml = {
    for name in keys(local.control_plane) : name => yamlencode({ cluster = { etcd = { extraArgs = {
      "listen-metrics-urls" = "http://${local.telemetry_ip[name]}:2381"
      "heartbeat-interval"  = tostring(var.talos.etcd_heartbeat_ms)
      "election-timeout"    = tostring(var.talos.etcd_election_ms)
    } } } })
  }
  node_patches = {
    for name, vm in local.nodes : name => vm.role == "controlplane" ? concat(local.common_yaml, local.controlplane_yaml, [local.etcd_yaml[name]]) : local.common_yaml
  }
}

data "talos_machine_configuration" "node" {
  for_each           = local.nodes
  cluster_name       = var.talos.cluster_name
  cluster_endpoint   = local.cluster_endpoint
  machine_type       = each.value.role
  machine_secrets    = talos_machine_secrets.this.machine_secrets
  talos_version      = var.talos.config_contract    # pinned contract, not the installed version
  kubernetes_version = var.talos.kubernetes_version # used by new nodes; running ones follow talos_cluster
  config_patches     = local.node_patches[each.key]
  docs               = false
  examples           = false
}

# Drain kubeconfig for OS upgrades, derived from the secrets (no cluster round trip, never in state; write-only).
ephemeral "talos_cluster_kubeconfig" "drain" {
  cluster_name    = var.talos.cluster_name
  machine_secrets = talos_machine_secrets.this.machine_secrets
  endpoint        = local.cluster_endpoint
}

# Config apply (maintenance mode on first contact, then the authenticated API) and OS version: a talos_version or
# schematic change upgrades the node in place (cordon, drain, upgrade, reboot, uncordon). Run upgrades with
# `tofu apply -parallelism=1`: one node at a time, control planes before workers (depends_on), etcd keeps quorum.
resource "talos_machine" "controlplane" {
  for_each              = local.control_plane
  node                  = local.management_ip[each.key]
  client_configuration  = talos_machine_secrets.this.client_configuration
  machine_configuration = data.talos_machine_configuration.node[each.key].machine_configuration
  image                 = local.installer_image
  drain_on_upgrade      = true
  kubeconfig_wo         = ephemeral.talos_cluster_kubeconfig.drain.kubeconfig_raw
  # Kubernetes component versions belong to talos_cluster (upgrade-k8s), not to a parallel config re-apply.
  ignore_kubernetes_upgrade_drift = true
  # Replacing a node (README.md#replacing-a-node) destroys this before its VM (it depends on the VM): the node
  # leaves etcd and wipes itself, so etcd never keeps a dead member. A full destroy of the last control plane
  # can't leave etcd; that is a rebuild from scratch anyway (talos_machine_secrets has prevent_destroy).
  on_destroy = { graceful = true, reset = true, reboot = false }

  timeouts = {
    create = "20m"
    update = "30m"
  }

  depends_on = [module.vm]
}

resource "talos_machine" "worker" {
  for_each                        = local.workers
  node                            = local.management_ip[each.key]
  client_configuration            = talos_machine_secrets.this.client_configuration
  machine_configuration           = data.talos_machine_configuration.node[each.key].machine_configuration
  image                           = local.installer_image
  drain_on_upgrade                = true
  kubeconfig_wo                   = ephemeral.talos_cluster_kubeconfig.drain.kubeconfig_raw
  ignore_kubernetes_upgrade_drift = true
  on_destroy                      = { graceful = false, reset = true, reboot = false } # workers hold no etcd

  timeouts = {
    create = "20m"
    update = "30m"
  }

  # Control planes first, on create and on upgrades.
  depends_on = [module.vm, talos_machine.controlplane]
}

# etcd bootstrap on the first control plane, then the Kubernetes version: bumping talos.kubernetes_version runs
# Talos's upgrade-k8s (pre-pull, static pods one by one with health gating, kubelets one node at a time, bootstrap
# manifests re-synced). node = the IP Kubernetes reports (zone NIC); endpoint = where tofu connects (mgmt).
resource "talos_cluster" "this" {
  node                 = local.node_ip[local.first_control_plane]
  endpoint             = local.management_ip[local.first_control_plane]
  control_plane_nodes  = [for name in sort(keys(local.control_plane)) : local.node_ip[name]]
  client_configuration = talos_machine_secrets.this.client_configuration
  kubernetes_version   = var.talos.kubernetes_version

  timeouts = {
    create = "30m"
    update = "60m"
  }

  depends_on = [talos_machine.controlplane]
}

resource "talos_cluster_kubeconfig" "this" {
  node                 = local.node_ip[local.first_control_plane]
  endpoint             = local.management_ip[local.first_control_plane]
  client_configuration = talos_machine_secrets.this.client_configuration

  depends_on = [talos_cluster.this]
}

data "talos_client_configuration" "this" {
  cluster_name         = var.talos.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  # talosctl talks to the control planes' own mgmt addresses (not the VIP: it moves with etcd, and talosctl
  # must still work when etcd doesn't).
  endpoints = [for name in sort(keys(local.control_plane)) : local.management_ip[name]]
  nodes     = [for name in sort(keys(local.nodes)) : local.management_ip[name]]
}

# Whole-cluster health on every plan/apply once the cluster exists (a warning, never a blocker).
check "cluster_health" {
  data "talos_cluster_health" "this" {
    client_configuration = talos_machine_secrets.this.client_configuration
    endpoints            = [for name in sort(keys(local.control_plane)) : local.management_ip[name]]
    control_plane_nodes  = [for name in sort(keys(local.control_plane)) : local.node_ip[name]]
    worker_nodes         = [for name in sort(keys(local.workers)) : local.node_ip[name]]
    timeouts = {
      read = "5m"
    }
  }

  assert {
    condition     = data.talos_cluster_health.this.id != null
    error_message = "Talos cluster health check failed (talosctl health shows details)."
  }
}
