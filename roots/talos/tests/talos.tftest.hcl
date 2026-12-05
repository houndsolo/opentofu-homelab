# roots/talos against the real inventory (vms, vnis, talos), every provider mocked: placement, HA spread rules,
# addresses, the Talos config patches per role, and the checks that keep Cilium's BGP in step with the leaves.
# Run: tofu -chdir=roots/talos test   (needs no credentials: the provider/secret variables get dummies below)
mock_provider "proxmox" {}
mock_provider "helm" {
  mock_data "helm_template" {
    defaults = { manifest = "apiVersion: v1\nkind: Namespace\nmetadata:\n  name: mock\n" }
  }
}
mock_provider "talos" {
  mock_data "talos_image_factory_urls" {
    defaults = {
      urls = {
        installer  = "factory.talos.dev/nocloud-installer/mock:v1.14.7"
        disk_image = "https://factory.talos.dev/image/mock/v1.14.7/nocloud-amd64.qcow2"
      }
    }
  }
  mock_data "talos_image_factory_extensions_versions" {
    defaults = { extensions_info = [{ name = "siderolabs/qemu-guest-agent", ref = "mock", digest = "mock", author = "", description = "" }] }
  }
}

variables {
  pve_api_token      = "mock"
  greatfox_api_token = "mock"
  state_passphrase   = "mock-passphrase-for-tests-only-0123456789"
}

run "nodes_and_placement" {
  command = plan
  # The cluster health check needs a live cluster: with no state its result is unknown at plan, which tofu test
  # reports as a check failure (every run below lists it too).
  expect_failures = [check.cluster_health]
  assert {
    condition = (
      keys(local.control_plane) == ["k8s-cp01", "k8s-cp02", "k8s-cp03", "k8s-cp04", "k8s-cp05"] &&
      keys(local.workers) == ["k8s-w01", "k8s-w02", "k8s-w03"] &&
      local.first_control_plane == "k8s-cp01"
    )
    error_message = "Five control planes and three workers from the inventory (owner talos)."
  }
  assert {
    condition = (
      local.node_ip["k8s-cp01"] == "10.100.100.11" && local.management_ip["k8s-cp01"] == "10.20.100.11" &&
      local.node_ip["k8s-w03"] == "10.100.100.23" && local.management_ip["k8s-w03"] == "10.20.100.23"
    )
    error_message = "Node IP = the zone NIC with the gateway, Talos API = the management address."
  }
  assert {
    condition     = length(distinct([for vm in values(local.control_plane) : vm.node])) == 5 && length(distinct([for vm in values(local.workers) : vm.node])) == 3 && module.vm["k8s-cp05"].node_name == "fortuna"
    error_message = "The five control planes start on five different Proxmox hosts (cp05 on fortuna), the three workers on three."
  }
  assert {
    condition = (
      keys(proxmox_harule.spread) == ["k8s-worker"] &&
      proxmox_harule.spread["k8s-worker"].resources == toset(["vm:10021", "vm:10022", "vm:10023"]) &&
      proxmox_harule.spread["k8s-worker"].affinity == "negative" &&
      alltrue([for n in keys(local.control_plane) : module.vm[n].ha_resource_id == null && local.nodes[n].config.datastore_id == "local-lvm"])
    )
    error_message = "Workers: HA + spread rule. Control planes: no Proxmox HA, disk on local-lvm (etcd keeps the copies)."
  }
  assert {
    condition     = module.vm["k8s-w01"].vm_id == 10021 && module.vm["k8s-cp02"].node_name == "venom"
    error_message = "VM ids and hosts come from the inventory."
  }
  assert {
    condition     = proxmox_download_file.talos.file_name == "talos-nocloud-amd64.qcow2" && proxmox_download_file.talos.content_type == "import" && local.boot_image_id == "cephfs:import/talos-nocloud-amd64.qcow2"
    error_message = "The boot image keeps one file name on cephfs:import, so re-downloads never touch the VMs."
  }
}

run "machine_config_patches" {
  command         = plan
  expect_failures = [check.cluster_health]
  # The installer URL and the rendered Cilium chart are only known at apply, so this checks the document
  # objects (common_documents / controlplane_documents) rather than the final YAML strings.
  assert {
    condition = (
      [for d in local.common_documents : d.kind] == ["UnattendedInstallConfig", "KubeNodeConfig", "KubeNetworkConfig", "KubeFlannelCNIConfig", "ResolverConfig", "TimeSyncConfig"] &&
      local.common_documents[3]["$patch"] == "delete" &&
      local.common_documents[0].provisioning.diskSelector.match == "disk.dev_path == \"/dev/vda\"" &&
      local.common_documents[1].nodeIP.validSubnets == ["10.100.0.0/16"] &&
      local.common_documents[2].podSubnets == ["10.102.0.0/16"] && local.common_documents[2].serviceSubnets == ["10.103.0.0/16"] &&
      local.common_documents[4].nameservers == [{ address = "10.8.53.53" }]
    )
    error_message = "Every node: unattended install on /dev/vda, kubelet node IP on the zone, pod CIDR, Flannel deleted, lab DNS."
  }
  assert {
    condition = (
      local.controlplane_documents[0].kind == "KubeProxyConfig" && local.controlplane_documents[0].enabled == false &&
      local.controlplane_documents[1].cluster.etcd.advertisedSubnets == ["10.100.0.0/16"] &&
      contains(local.controlplane_documents[2].certExtraSANs, "k8s-api.lylat.space") &&
      local.controlplane_documents[3].kind == "KubeExternalManifestConfig" &&
      local.controlplane_documents[3].url == "https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/standard-install.yaml" &&
      local.controlplane_documents[6].kind == "Layer2VIPConfig" &&
      local.controlplane_documents[6].link == "eth0" && local.controlplane_documents[6].name == "10.20.100.10"
    )
    error_message = "Control planes: kube-proxy off, etcd on the zone, API cert for k8s-api.lylat.space, Gateway API v1.6.3 CRDs, VIP 10.20.100.10 on eth0."
  }
  assert {
    condition     = local.lb_blackhole_documents == [{ apiVersion = "v1alpha1", kind = "BlackholeRouteConfig", name = "10.101.0.0/16" }]
    error_message = "Every node blackholes the LB pool (10.101.0.0/16), so stray ICMP to an LB IP doesn't loop node <-> leaf."
  }
  assert {
    condition = (
      length(local.node_patches["k8s-w01"]) == length(local.common_documents) + length(local.lb_blackhole_documents) + 2 &&
      length(local.node_patches["k8s-cp01"]) == length(local.common_documents) + length(local.lb_blackhole_documents) + 2 + length(local.controlplane_documents) + 2
    )
    error_message = "Workers get only the common documents + the LB blackhole + logging (Talos rejects KubeProxyConfig on workers); control planes add theirs + Cilium."
  }
  assert {
    condition = (
      yamldecode(local.logging_documents[0]).machine.logging.destinations == [{ endpoint = "tcp://10.55.18.101:5044/", format = "json_lines" }] &&
      yamldecode(local.logging_documents[1]).kind == "KmsgLogConfig" && yamldecode(local.logging_documents[1]).url == "tcp://10.55.18.101:5044/"
    )
    error_message = "Every node sends its service logs (json_lines) and kernel log to the Alloy Talos listener 10.55.18.101:5044 (Loki telemetry VIP)."
  }
  assert {
    condition = (
      yamldecode(local.etcd_yaml["k8s-cp02"]).cluster.etcd.extraArgs == { "listen-metrics-urls" = "http://10.55.100.12:2381", "heartbeat-interval" = "300", "election-timeout" = "3000" } &&
      local.telemetry_ip["k8s-w03"] == "10.55.100.23" &&
      local.controlplane_documents[4].kind == "KubeSchedulerConfig" && local.controlplane_documents[4].extraArgs["bind-address"] == "0.0.0.0" &&
      local.controlplane_documents[4].config.leaderElection.leaseDuration == "60s" &&
      local.controlplane_documents[5].kind == "KubeControllerManagerConfig" && local.controlplane_documents[5].extraArgs["leader-elect-renew-deadline"] == "40s"
    )
    error_message = "Control planes: etcd metrics on the telemetry IP :2381 + Raft timers 300/3000 ms; scheduler/controller-manager on 0.0.0.0 with 60 s/40 s leases."
  }
}

run "bgp_matches_leaves" {
  command         = plan
  expect_failures = [check.cluster_health]
  assert {
    condition     = local.k8s_zone.vrf == "lylat-k8s" && local.k8s_segment.anycast_gw_ip == "10.100.0.1"
    error_message = "node_subnet resolves to the lylat-k8s VRF and its segment."
  }
}

# Cilium's AS out of step with the leaves' bgp_listen: the check warns.
run "bgp_mismatch_is_caught" {
  command = plan
  variables {
    talos = {
      cluster_name       = "lylat-k8s"
      talos_version      = "v1.14.7"
      config_contract    = "v1.14"
      kubernetes_version = "v1.37.1"
      extensions         = ["siderolabs/qemu-guest-agent"]
      endpoint_vip       = "10.20.100.10"
      node_subnet        = "10.100.0.0/16"
      nameservers        = ["10.8.53.53"]
      time_servers       = ["10.20.10.255"]
      cilium = {
        version  = "1.20.5"
        lb_pools = { default = "10.101.0.0/16" }
        bgp      = { local_asn = 65058, peer_asn = 65000, peer_address = "10.100.0.1" }
      }
    }
  }
  expect_failures = [check.bgp_matches_leaves, check.cluster_health]
}

# The VIP may not be a node address.
run "vip_is_not_a_node" {
  command = plan
  variables {
    talos = {
      cluster_name       = "lylat-k8s"
      talos_version      = "v1.14.7"
      config_contract    = "v1.14"
      kubernetes_version = "v1.37.1"
      extensions         = ["siderolabs/qemu-guest-agent"]
      endpoint_vip       = "10.20.100.11"
      node_subnet        = "10.100.0.0/16"
      nameservers        = ["10.8.53.53"]
      time_servers       = ["10.20.10.255"]
      cilium = {
        version  = "1.20.5"
        lb_pools = { default = "10.101.0.0/16" }
        bgp      = { local_asn = 65057, peer_asn = 65000, peer_address = "10.100.0.1" }
      }
    }
  }
  expect_failures = [check.talos_inventory, check.cluster_health]
}

# The Talos default Services range 10.96.0.0/12 spans 10.96-10.111: it overlaps the node segment and the LB pool.
run "service_cidr_overlap_is_rejected" {
  command = plan
  variables {
    talos = {
      cluster_name       = "lylat-k8s"
      talos_version      = "v1.14.7"
      config_contract    = "v1.14"
      kubernetes_version = "v1.37.1"
      extensions         = ["siderolabs/qemu-guest-agent"]
      endpoint_vip       = "10.20.100.10"
      node_subnet        = "10.100.0.0/16"
      service_cidr       = "10.96.0.0/12"
      nameservers        = ["10.8.53.53"]
      time_servers       = ["10.20.10.255"]
      cilium = {
        version  = "1.20.5"
        lb_pools = { default = "10.101.0.0/16" }
        bgp      = { local_asn = 65057, peer_asn = 65000, peer_address = "10.100.0.1" }
      }
    }
  }
  expect_failures = [var.talos]
}
