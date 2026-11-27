# Image Factory schematic and the nocloud qcow2 the VMs boot.
#
# - One schematic for every node: official extensions (talos.extensions) + extra kernel args. Its id is part of the
#   installer image (talos_machine.image), so changing the schematic upgrades every node in place.
# - nocloud platform: Proxmox's cloud-init drive (the VM module's ip_config) gives Talos its addresses and hostname
#   in maintenance mode, before any machine config, so tofu can reach port 50000 on the management address.
#   Talos ignores Proxmox's "#cloud-config" user-data (nocloud.go: "Talos does not support it").
# - The file name is constant (talos.image_file_name): a new boot image (boot_image_version or schematic) replaces
#   the file, but the VMs' disk import_from string stays the same, so existing VMs never plan a disk change. They
#   don't need the file after creation (the disk is imported once). Same trick as proxmox-download-files' Debian image.
data "talos_image_factory_extensions_versions" "this" {
  talos_version = var.talos.talos_version
  filters = {
    names = var.talos.extensions
  }
}

resource "talos_image_factory_schematic" "this" {
  schematic = yamlencode({
    customization = {
      extraKernelArgs = var.talos.extra_kernel_args
      systemExtensions = {
        officialExtensions = data.talos_image_factory_extensions_versions.this.extensions_info[*].name
      }
    }
  })
}

locals {
  boot_image_version = coalesce(var.talos.boot_image_version, var.talos.talos_version)
  boot_image_id      = "${var.talos.image_datastore}:import/${var.talos.image_file_name}"
}

# Installer for the running version (OS upgrades) and the disk image for new VMs (may be an older version).
data "talos_image_factory_urls" "installer" {
  talos_version = var.talos.talos_version
  schematic_id  = talos_image_factory_schematic.this.id
  platform      = "nocloud"
}

data "talos_image_factory_urls" "boot" {
  talos_version     = local.boot_image_version
  schematic_id      = talos_image_factory_schematic.this.id
  platform          = "nocloud"
  disk_image_format = "qcow2"
}

resource "proxmox_download_file" "talos" {
  # cephfs is shared: one download (through the first control plane's node) serves every node.
  node_name    = local.control_plane[local.first_control_plane].node
  datastore_id = var.talos.image_datastore
  content_type = "import"
  file_name    = var.talos.image_file_name
  url          = data.talos_image_factory_urls.boot.urls.disk_image
  overwrite    = true # url change (new version/schematic) = download again under the same name

  lifecycle {
    # node_name forces replacement in the provider and is only the node the download goes through.
    ignore_changes = [node_name]
  }
}
