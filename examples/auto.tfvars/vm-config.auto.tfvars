# Defaults for every VM. A VM's settings merge, later wins: these (falling back to the defaults in
# inventory/schema/vm-config.tf), then its vm_images entry, then its own config = { ... }.
vm_config = {
  datastore_id = "ceph_rbd"                                         # required: VM disk storage
  import_image = "cephfs:import/debian-13-genericcloud-amd64.qcow2" # required
  started      = true
  # A few of the optional ones (schema default in brackets):
  # cpu_cores = 4, memory_mb = 4096, disk_size_gb = 10, management_bridge = "vmbr0",
  # agent_enabled = true, cpu_type = "x86-64-v2-AES", dns_servers = null (the host's resolv.conf)
}

# Named images. A VM picks one with image = "<name>". The files must already exist on Proxmox:
# roots/proxmox-download-files fetches the Debian image; the VyOS image and its cloud-init snippet
# (enables the HTTPS API) are uploaded by hand.
vm_images = {
  debian13 = {
    import_image = "cephfs:import/debian-13-genericcloud-amd64.qcow2"
    tags         = ["opentofu", "debian"]
  }
  vyos = {
    import_image      = "cephfs:import/vyos-1.5-rolling-202611140411-generic-amd64.qcow2"
    user_data_file_id = "cephfs:snippets/vyos_api.yml" # replaces the cloud-init user data (no ssh_pubkeys)
    tags              = ["opentofu", "vyos"]
  }
}
