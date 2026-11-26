# Matrix homeserver: continuwuity (Rust, embedded RocksDB) as a rootful Podman Quadlet container on every role
# "matrix" VM (matrix01). Internal only: federation is off, so it talks to no other homeserver; clients (Element X,
# FluffyChat on the phones over the VPN, Hermes' Matrix gateway on a0-nix) reach https://matrix.lylat.space
# through the proxy pair (proxy.tf). Server name matrix.lylat.space: user IDs are @<name>:matrix.lylat.space and
# can never change, so the name stays even if the VM is renamed. The database lives on the VM's disk
# (/var/lib/continuwuity), backed up with the VM by PBS.
# ntfy runs beside it as the UnifiedPush server for the phones (https://ntfy.lylat.space, internal only): the
# Android apps keep a connection to it over the VPN, so notifications never go through Google or ntfy.sh.
# Registration needs a token: the deploy generates one on the VM (/etc/continuwuity/registration_token, root 0600)
# the first time and never prints or stores it here; the account scripts read it over ssh.
variable "matrix" {
  description = "Matrix homeserver (continuwuity) on the role = \"matrix\" VMs (image from software-versions: containers.continuwuity). null = don't deploy."
  type = object({
    server_name   = optional(string, "matrix.lylat.space")         # permanent: the part after the colon in every user ID
    client_url    = optional(string, "https://matrix.lylat.space") # .well-known/matrix/client base URL (through the proxy)
    port          = optional(number, 8008)                         # published on the lylat-app address
    max_upload_mb = optional(number, 100)                          # max_request_size; keep proxy.tf max_body in step
    ntfy_port     = optional(number, 2586)                         # ntfy, published on the lylat-app address
    ntfy_base_url = optional(string, "https://ntfy.lylat.space")
  })
  default = {}
}

locals {
  matrix_vms = { for name, vm in var.vms : name => vm if vm.owner == "services-vms" && vm.role == "matrix" }

  # network_devices[i] is eth<i+1> (eth0 is management). The server listens on the NIC with the gateway
  # (lylat-app), the one the proxy forwards to.
  matrix_listen = {
    for name, vm in local.matrix_vms : name => one([
      for nic in vm.network_devices : split("/", nic.ipv4_address)[0] if nic.ipv4_address != null && nic.ipv4_gateway != null
    ])
  }

  matrix_files = {
    for name, vm in(var.matrix == null ? {} : local.matrix_vms) : name => [
      { path = "/etc/containers/systemd/continuwuity.container", units = ["continuwuity"], content = templatefile("${path.module}/templates/continuwuity.container.tftpl", {
        image  = local.container_images.continuwuity
        listen = local.matrix_listen[name]
        port   = var.matrix.port
      }) },
      { path = "/etc/continuwuity/continuwuity.toml", units = ["continuwuity"], restart = true, content = templatefile("${path.module}/templates/continuwuity.toml.tftpl", {
        server_name      = var.matrix.server_name
        client_url       = var.matrix.client_url
        max_request_size = var.matrix.max_upload_mb * 1048576
      }) },
      { path = "/etc/containers/systemd/ntfy.container", units = ["ntfy"], content = templatefile("${path.module}/templates/ntfy.container.tftpl", {
        image  = local.container_images.ntfy
        listen = local.matrix_listen[name]
        port   = var.matrix.ntfy_port
      }) },
      { path = "/etc/ntfy/server.yml", units = ["ntfy"], restart = true, content = templatefile("${path.module}/templates/ntfy.server.yml.tftpl", {
        base_url = var.matrix.ntfy_base_url
      }) },
    ]
  }
}

module "matrix" {
  source   = "../../modules/services/quadlet-deploy"
  for_each = local.matrix_files

  name   = "matrix"
  host   = each.key
  files  = each.value
  units  = ["continuwuity", "ntfy"]
  images = [local.container_images.continuwuity, local.container_images.ntfy]
  dirs   = [{ path = "/var/lib/continuwuity", mode = "0700" }, { path = "/var/lib/ntfy", mode = "0700" }]
  # One registration token per server, made on the VM the first time (never in the repo or the state).
  setup = [
    "install -d -m 0755 /etc/continuwuity",
    "[ -s /etc/continuwuity/registration_token ] || (umask 077; head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 40 > /etc/continuwuity/registration_token)",
  ]
  # The image is FROM scratch (no shell, no curl), so the health check runs from the host.
  verify = [
    "retry curl -fsS -o /dev/null --max-time 5 'http://${local.matrix_listen[each.key]}:${var.matrix.port}/_matrix/client/versions'",
    "retry curl -fsS -o /dev/null --max-time 5 'http://${local.matrix_listen[each.key]}:${var.matrix.ntfy_port}/v1/health'",
  ]
}

resource "terraform_data" "matrix" {
  for_each = local.matrix_files

  triggers_replace = [
    sha256(module.matrix[each.key].script),
    local.matrix_vms[each.key].management_address,
    local.matrix_vms[each.key].vm_id,
    local.matrix_vms[each.key].config.ssh_username,
  ]

  connection {
    type        = "ssh"
    host        = split("/", local.matrix_vms[each.key].management_address)[0]
    user        = local.matrix_vms[each.key].config.ssh_username
    private_key = file(pathexpand(var.ssh_private_key_path))
    timeout     = "5m"
  }

  provisioner "remote-exec" {
    inline = ["install -d -m 0700 /tmp/tofu-matrix-${self.id}"]
  }

  provisioner "file" {
    content     = module.matrix[each.key].script
    destination = "/tmp/tofu-matrix-${self.id}/deploy.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "rc=0; sudo -n bash /tmp/tofu-matrix-${self.id}/deploy.sh || rc=$?; rm -rf /tmp/tofu-matrix-${self.id}; exit $rc",
    ]
  }
}

output "matrix_url" {
  description = "Matrix: the server name, the public client URL and each VM's own address."
  value = merge(
    { server_name = var.matrix == null ? null : var.matrix.server_name, public = var.matrix == null ? null : var.matrix.client_url },
    { for name, ip in local.matrix_listen : name => "http://${ip}:${var.matrix == null ? 8008 : var.matrix.port}/" },
  )
}
