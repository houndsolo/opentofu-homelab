# Host monitoring for the draw.io VMs (drawio.tf), like the OpenBao VMs: node_exporter (dns-node-exporter.tf's
# Quadlet) on the telemetry address :9100, where monitoring-config's node job scrapes it, and Grafana Alloy
# (alloy.tf: the journal, the drawio container's log included, to Loki's telemetry VIP). draw.io itself is
# probed through the proxy (monitoring-config blackbox_https_targets). Separate from terraform_data.drawio, so
# changing it never restarts draw.io.
variable "drawio_monitoring" {
  description = "node_exporter and Alloy (journal to Loki, alloy.tf) on the role = \"drawio\" VMs. null = don't install them."
  type = object({
  })
  default = {}
}

locals {
  # The deployment's parts (node_exporter, Alloy), one module call per VM.
  drawio_monitoring_parts = {
    for name in(var.drawio_monitoring != null ? keys(local.drawio_vms) : []) : name => [
      for p in [local.node_exporter_parts[name], lookup(local.alloy_parts, name, null)] : p if p != null
    ]
  }
}

module "drawio_monitoring" {
  source   = "../../modules/services/quadlet-deploy"
  for_each = local.drawio_monitoring_parts

  name   = "drawio-monitoring"
  host   = each.key
  files  = flatten([for p in each.value : p.files])
  units  = flatten([for p in each.value : p.units])
  images = flatten([for p in each.value : p.images])
  dirs   = flatten([for p in each.value : p.dirs])
  checks = flatten([for p in each.value : p.checks])
  verify = flatten([for p in each.value : p.verify])
}

resource "terraform_data" "drawio_monitoring" {
  for_each = local.drawio_monitoring_parts

  triggers_replace = [
    sha256(module.drawio_monitoring[each.key].script),
    local.drawio_vms[each.key].management_address,
    local.drawio_vms[each.key].vm_id,
    local.drawio_vms[each.key].config.ssh_username,
  ]

  connection {
    type        = "ssh"
    host        = split("/", local.drawio_vms[each.key].management_address)[0]
    user        = local.drawio_vms[each.key].config.ssh_username
    private_key = file(pathexpand(var.ssh_private_key_path))
    timeout     = "5m"
  }

  provisioner "remote-exec" {
    inline = ["install -d -m 0700 /tmp/tofu-drawio-mon-${self.id}"]
  }

  provisioner "file" {
    content     = module.drawio_monitoring[each.key].script
    destination = "/tmp/tofu-drawio-mon-${self.id}/deploy.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "rc=0; sudo -n bash /tmp/tofu-drawio-mon-${self.id}/deploy.sh || rc=$?; rm -rf /tmp/tofu-drawio-mon-${self.id}; exit $rc",
    ]
  }
}
