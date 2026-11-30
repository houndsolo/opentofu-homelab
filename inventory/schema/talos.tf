variable "talos" {
  description = <<-EOT
    The Talos Kubernetes cluster built by roots/talos (VMs = vms entries with owner "talos") and configured by
    roots/talos-addons. Versions, schematic, API endpoint, cluster networks, Cilium and its BGP peering.
    Values: inventory/auto.tfvars/talos.auto.tfvars. Design and runbook: roots/talos/README.md.
  EOT
  type = object({
    cluster_name = string # kubeconfig/talosconfig context, etcd/cluster name

    # Installed Talos OS on every node. Bumping it upgrades the nodes in place (talos_machine.image): run that
    # apply with -parallelism=1 so nodes go one at a time (roots/talos/README.md#upgrades).
    talos_version = string # "v1.14.7"
    # Version contract of the generated machine config (talos_machine_configuration.talos_version). Pin it to the
    # version the cluster was created with; it is not the installed version and is not bumped on upgrades.
    config_contract = string # "v1.14"
    # Kubernetes. Bumping it runs Talos's upgrade-k8s procedure (talos_cluster), node by node with health gating.
    kubernetes_version = string # "v1.37.1"

    # Image Factory schematic: official system extensions and extra kernel arguments. Changing either gives a
    # new schematic id = a new installer image = an in-place upgrade of every node (same as a version bump).
    extensions        = list(string)                              # ["siderolabs/qemu-guest-agent"]
    extra_kernel_args = optional(list(string), ["net.ifnames=0"]) # eth0..ethN in PCI order = Proxmox net0..netN

    # The nocloud qcow2 new VMs are created from (cephfs:import/<image_file_name>). Only used when a VM is
    # created; an existing VM never sees a change here (same file name, see roots/talos/image.tf). null = talos_version.
    boot_image_version = optional(string)
    image_datastore    = optional(string, "cephfs")
    image_file_name    = optional(string, "talos-nocloud-amd64.qcow2")

    # Kubernetes API: a Talos layer-2 VIP on the control planes' management NIC (eth0, flat 10.20/16), shared by
    # tofu, talosctl/kubectl on a0-nix and the workers' KubePrism bootstrap. endpoint_name gets a DNS record
    # (dns-records.auto.tfvars) and a certificate SAN.
    endpoint_vip  = string           # "10.20.100.10"
    endpoint_name = optional(string) # "k8s-api.lylat.space"

    # Networks. node_subnet = the zone segment the kubelets/etcd advertise on (the NIC with the default route).
    node_subnet = string # "10.100.0.0/16"
    # Pods and Services sit in the cluster's 10.100/13 block too. NOT the Talos defaults: 10.96.0.0/12 spans
    # 10.96-10.111 and would swallow the node segment and the LB pool (validation below).
    pod_cidr     = optional(string, "10.102.0.0/16")
    service_cidr = optional(string, "10.103.0.0/16")
    nameservers  = list(string) # node resolvers (lab DNS VIP)
    time_servers = list(string) # NTP (fw-wan on mgmt)
    install_disk = optional(string, "/dev/vda")

    allow_scheduling_on_control_planes = optional(bool, false)

    # Service logs (machine.logging, json_lines) and the kernel log (KmsgLogConfig) of every node, over TCP to
    # this <ip>:<port>: the Alloy Talos listener on loki01-03 (monitoring-config, port 5044) behind the Loki
    # telemetry VIP, on-link from the nodes' telemetry NIC. null = logs stay in the nodes' ring buffers.
    log_endpoint = optional(string)

    # lylat-telemetry (flat, on-link from mon01/02): etcd's metrics listener (:2381, plain http) binds each control
    # plane's address in it, so the scrape needs no route and the port isn't on the zone or mgmt address.
    telemetry_subnet = optional(string, "10.55.0.0/16")
    # etcd Raft timers in ms (etcd defaults 100 / 1000). Raised for the Ceph RBD disks: fsync latency of tens of ms
    # and 1-2 s stalls cost leader elections at the defaults. Keep election >= 10 x heartbeat; same on every member.
    etcd_heartbeat_ms = optional(number, 300)
    etcd_election_ms  = optional(number, 3000)

    # Cilium (CNI, kube-proxy replacement, LB-IPAM, BGP). The chart is rendered by roots/talos (helm_template) into
    # the control planes' inlineManifests; the LB pool and BGP CRs are roots/talos-addons.
    cilium = object({
      version = string # chart + image version, "1.20.5"
      # Gateway API CRD bundle (standard channel) for Cilium's Gateway; the version this Cilium release declares
      # (Cilium 1.20 needs >= v1.6.1, TLSRoute v1). Installed by Talos (KubeExternalManifestConfig) on the control planes.
      gateway_api = optional(string, "v1.6.3")
      # LB-IPAM pools: name => CIDR, each also in the zone's bgp_listen.accept_prefixes (checked in roots/talos).
      # They may sit outside node_subnet (10.101/16): the leaves accept the /32s over BGP and leak them to the other
      # local VRFs through RM-<VRF>-BGP-TO-LOCAL-VPN rule 30 (modules/fabric/leaf/listen.tf).
      lb_pools = map(string) # { default = "10.101.0.0/16" }
      bgp = object({
        local_asn    = number # the cluster's AS (every node)
        peer_asn     = number # the leaves' local-as toward the cluster (same on every leaf, so HA moves don't matter)
        peer_address = string # the zone's anycast gateway = the local leaf, wherever the VM runs
        # Nodes that speak BGP: "workers" (default), "all".
        speakers = optional(string, "workers")
      })
    })
  })

  validation {
    condition = (
      can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.talos.talos_version)) &&
      can(regex("^v[0-9]+\\.[0-9]+$", var.talos.config_contract)) &&
      can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.talos.kubernetes_version)) &&
      (var.talos.boot_image_version == null || can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", coalesce(var.talos.boot_image_version, "v0.0.0"))))
    )
    error_message = "talos_version, kubernetes_version and boot_image_version are v<major>.<minor>.<patch>; config_contract is v<major>.<minor>."
  }
  validation {
    condition = alltrue([
      can(cidrhost(var.talos.node_subnet, 0)), can(cidrhost(var.talos.pod_cidr, 0)), can(cidrhost(var.talos.service_cidr, 0)),
      can(cidrhost("${var.talos.endpoint_vip}/32", 0)), can(cidrhost("${var.talos.cilium.bgp.peer_address}/32", 0)),
    ]) && alltrue([for cidr in values(var.talos.cilium.lb_pools) : can(cidrhost(cidr, 0))])
    error_message = "node_subnet, pod_cidr, service_cidr and lb_pools are IPv4 CIDRs; endpoint_vip and bgp.peer_address are IPv4 addresses."
  }
  validation {
    # node_subnet, pod_cidr, service_cidr and every LB pool must not overlap: two CIDRs overlap when their network
    # addresses agree at the shorter of the two prefix lengths.
    condition = try(alltrue(flatten([
      for i, a in concat([var.talos.node_subnet, var.talos.pod_cidr, var.talos.service_cidr], values(var.talos.cilium.lb_pools)) : [
        for j, b in concat([var.talos.node_subnet, var.talos.pod_cidr, var.talos.service_cidr], values(var.talos.cilium.lb_pools)) : j <= i || cidrsubnet("${cidrhost(a, 0)}/${min(tonumber(split("/", a)[1]), tonumber(split("/", b)[1]))}", 0, 0) != cidrsubnet("${cidrhost(b, 0)}/${min(tonumber(split("/", a)[1]), tonumber(split("/", b)[1]))}", 0, 0)
      ]
    ])), true)
    error_message = "node_subnet, pod_cidr, service_cidr and cilium.lb_pools must not overlap (e.g. the Talos default Services 10.96.0.0/12 covers 10.96-10.111)."
  }
  validation {
    condition     = contains(["workers", "all"], var.talos.cilium.bgp.speakers) && var.talos.cilium.bgp.local_asn != var.talos.cilium.bgp.peer_asn
    error_message = "cilium.bgp.speakers is workers or all; local_asn and peer_asn differ (eBGP)."
  }
  validation {
    condition     = var.talos.etcd_election_ms >= 10 * var.talos.etcd_heartbeat_ms && var.talos.etcd_election_ms <= 50000 && can(cidrhost(var.talos.telemetry_subnet, 0))
    error_message = "etcd_election_ms must be >= 10 x etcd_heartbeat_ms and <= 50000 (etcd's limit); telemetry_subnet is an IPv4 CIDR."
  }
}
