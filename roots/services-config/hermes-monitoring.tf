# Host monitoring for the Hermes VMs (hermes.tf), like the other service VMs: node_exporter (dns-node-exporter.tf's
# Quadlet) on the telemetry address :9100, where monitoring-config's node job scrapes it, and Grafana Alloy
# (alloy.tf: the journal, the gateway's and the egress guard's lines included, to Loki's telemetry VIP). Hermes
# serves no HTTP, so there is no blackbox probe. Separate from terraform_data.hermes, so changing it never
# restarts the gateway.
variable "hermes_monitoring" {
  description = "node_exporter and Alloy (journal to Loki, alloy.tf) on the role = \"hermes\" VMs. null = don't install them."
  type = object({
  })
  default = {}
}

locals {
  # The deployment's parts (node_exporter, Alloy), one module call per VM.
  hermes_monitoring_parts = {
    for name in(var.hermes_monitoring != null ? keys(local.hermes_vms) : []) : name => [
      for p in [local.node_exporter_parts[name], lookup(local.alloy_parts, name, null)] : p if p != null
    ]
  }
}

module "hermes_monitoring" {
  source   = "../../modules/services/quadlet-deploy"
  for_each = local.hermes_monitoring_parts

  name   = "hermes-monitoring"
  host   = each.key
  files  = flatten([for p in each.value : p.files])
  units  = flatten([for p in each.value : p.units])
  images = flatten([for p in each.value : p.images])
  dirs   = flatten([for p in each.value : p.dirs])
  checks = flatten([for p in each.value : p.checks])
  verify = flatten([for p in each.value : p.verify])
}

resource "terraform_data" "hermes_monitoring" {
  for_each = local.hermes_monitoring_parts

  triggers_replace = [
    sha256(module.hermes_monitoring[each.key].script),
    local.hermes_vms[each.key].management_address,
    local.hermes_vms[each.key].vm_id,
    local.hermes_vms[each.key].config.ssh_username,
  ]

  connection {
    type        = "ssh"
    host        = split("/", local.hermes_vms[each.key].management_address)[0]
    user        = local.hermes_vms[each.key].config.ssh_username
    private_key = file(pathexpand(var.ssh_private_key_path))
    timeout     = "5m"
  }

  provisioner "remote-exec" {
    inline = ["install -d -m 0700 /tmp/tofu-hermes-mon-${self.id}"]
  }

  provisioner "file" {
    content     = module.hermes_monitoring[each.key].script
    destination = "/tmp/tofu-hermes-mon-${self.id}/deploy.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "rc=0; sudo -n bash /tmp/tofu-hermes-mon-${self.id}/deploy.sh || rc=$?; rm -rf /tmp/tofu-hermes-mon-${self.id}; exit $rc",
    ]
  }
}
