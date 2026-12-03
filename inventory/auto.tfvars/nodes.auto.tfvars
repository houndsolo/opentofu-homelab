nodes = {
  management_prefix = "10.20.7.0/24"
  cluster_api_node  = "fichina"
  proxmox = {
    fichina  = { id = 11, cpus = 8 }
    macbeth  = { id = 12, cpus = 12 }
    titania  = { id = 13, cpus = 8 }
    zoness   = { id = 14, cpus = 12 }
    fortuna  = { id = 15, cpus = 8 }
    eldarad  = { id = 16, cpus = 16 }
    venom    = { id = 17, cpus = 16 }
    greatfox = { id = 20, cpus = 16, standalone = true }
  }
}
