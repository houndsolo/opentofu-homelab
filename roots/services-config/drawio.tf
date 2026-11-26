# draw.io (diagrams.net) web editor: the official jgraph/drawio image (Tomcat) as a rootful Podman Quadlet
# container on every role "drawio" VM (drawio01). Stateless: diagrams are saved in the browser or to the user's
# own files, never on the server, so nothing here needs a backup. Published on the VM's lylat-app address
# (its NIC with the gateway) :8080 only; users reach https://drawio.lylat.space through the proxy pair (proxy.tf).
# Cloud storage integrations (Google Drive, OneDrive, GitLab) stay off: no OAuth client ids are set.
variable "drawio" {
  description = "draw.io web editor on the role = \"drawio\" VMs (image from software-versions: containers.drawio). null = don't deploy."
  type = object({
    port       = optional(number, 8080)                          # Tomcat's HTTP port, published on the lylat-app address
    server_url = optional(string, "https://drawio.lylat.space/") # DRAWIO_SERVER_URL: the public URL (trailing slash)
  })
  default = {}
}

locals {
  drawio_vms = { for name, vm in var.vms : name => vm if vm.owner == "services-vms" && vm.role == "drawio" }

  # network_devices[i] is eth<i+1> (eth0 is management). The app listens on the NIC with the gateway (lylat-app),
  # the one the proxy forwards to.
  drawio_listen = {
    for name, vm in local.drawio_vms : name => one([
      for nic in vm.network_devices : split("/", nic.ipv4_address)[0] if nic.ipv4_address != null && nic.ipv4_gateway != null
    ])
  }

  drawio_files = {
    for name, vm in(var.drawio == null ? {} : local.drawio_vms) : name => [
      { path = "/etc/containers/systemd/drawio.container", units = ["drawio"], content = templatefile("${path.module}/templates/drawio.container.tftpl", {
        image      = local.container_images.drawio
        listen     = local.drawio_listen[name]
        port       = var.drawio.port
        server_url = var.drawio.server_url
      }) },
    ]
  }
}

module "drawio" {
  source   = "../../modules/services/quadlet-deploy"
  for_each = local.drawio_files

  name   = "drawio"
  host   = each.key
  files  = each.value
  units  = ["drawio"]
  images = [local.container_images.drawio]
  verify = ["retry curl -fsS -o /dev/null --max-time 5 'http://${local.drawio_listen[each.key]}:${var.drawio.port}/'"]
}

resource "terraform_data" "drawio" {
  for_each = local.drawio_files

  triggers_replace = [
    sha256(module.drawio[each.key].script),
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
    inline = ["install -d -m 0700 /tmp/tofu-drawio-${self.id}"]
  }

  provisioner "file" {
    content     = module.drawio[each.key].script
    destination = "/tmp/tofu-drawio-${self.id}/deploy.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "rc=0; sudo -n bash /tmp/tofu-drawio-${self.id}/deploy.sh || rc=$?; rm -rf /tmp/tofu-drawio-${self.id}; exit $rc",
    ]
  }
}

output "drawio_url" {
  description = "draw.io: the public URL and each VM's own address."
  value = merge(
    { public = var.drawio == null ? null : var.drawio.server_url },
    { for name, ip in local.drawio_listen : name => "http://${ip}:${var.drawio == null ? 8080 : var.drawio.port}/" },
  )
}
