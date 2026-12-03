# Proxmox VE host settings (roots/proxmox-settings). Any attribute left out is not managed.
proxmox_settings = {
  # Datacenter options: key "cluster" = the cluster (through nodes.cluster_api_node), or the
  # standalone host's name for its own datacenter.cfg. Full attribute list: inventory/schema/proxmox-settings.tf.
  datacenter = {
    cluster = {
      keyboard       = "en-us"
      language       = "en"
      mac_prefix     = "BC:24:11"
      next_id        = { lower = 100, upper = 999999999 }
      migration_type = "secure"       # secure | insecure
      migration_cidr = "10.22.0.0/16" # network used for live migration

      ha_shutdown_policy = "migrate" # freeze | failover | migrate | conditional
      crs_ha             = "static"  # static | basic | dynamic
    }
    greatfox = {
      keyboard = "en-us"
    }
  }

  # Every host, cluster nodes and the standalone one (Proxmox keeps these per node).
  dns = {
    domain  = "lylat.space"
    servers = ["10.8.53.53", "1.1.1.1"] # 1 to 3, in order
  }
  time_zone = "America/New_York"

  # Per-host overrides of dns / time_zone.
  nodes = {
    greatfox = { time_zone = "UTC" }
  }
}
