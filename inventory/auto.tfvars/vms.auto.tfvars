vms = {
  dns01 = {
    owner              = "services-vms"
    role               = "dns"
    ha                 = { group = "dns" } # Proxmox HA; never on a node with another dns VM
    node               = "venom"
    vm_id              = 5301
    image              = "debian13"
    management_address = "10.20.53.1/16"
    # No OOB default gateway is configured here.
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 8
        ipv4_address = "10.8.53.1/16"
        ipv4_gateway = "10.8.0.1"
      },
      {
        # lylat-dns (VNI 5301): BIND + the VIP 10.53.53.53; VLAN 8 above stays the default route (same VRF).
        bridge       = "vmbr4000"
        vlan_id      = 1301
        ipv4_address = "10.53.53.51/16"
        ipv6_address = "fd69:5301::53:51/64"
      },
      {
        # HA L2VNI 5053 (l2vnis.ha_dns): keepalived adverts for the DNS VIPs 10.8.53.53 and 10.53.53.53.
        bridge       = "vmbr4000"
        vlan_id      = 1053
        ipv4_address = "10.50.53.51/24"
        ipv6_address = "fd69:5053::51/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.53.51/16"
        ipv6_address = "fd69:5501::53:51/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "dns"]
      cpu_cores    = 2
      memory_mb    = 3072
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  dns02 = {
    owner              = "services-vms"
    role               = "dns"
    ha                 = { group = "dns" } # Proxmox HA; never on a node with another dns VM
    node               = "eldarad"
    vm_id              = 5302
    image              = "debian13"
    management_address = "10.20.53.2/16"
    # No OOB default gateway is configured here.
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 8
        ipv4_address = "10.8.53.2/16"
        ipv4_gateway = "10.8.0.1"
      },
      {
        # lylat-dns (VNI 5301): BIND + the VIP 10.53.53.53; VLAN 8 above stays the default route (same VRF).
        bridge       = "vmbr4000"
        vlan_id      = 1301
        ipv4_address = "10.53.53.52/16"
        ipv6_address = "fd69:5301::53:52/64"
      },
      {
        # HA L2VNI 5053 (l2vnis.ha_dns): keepalived adverts for the DNS VIPs 10.8.53.53 and 10.53.53.53.
        bridge       = "vmbr4000"
        vlan_id      = 1053
        ipv4_address = "10.50.53.52/24"
        ipv6_address = "fd69:5053::52/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.53.52/16"
        ipv6_address = "fd69:5501::53:52/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "dns"]
      cpu_cores    = 2
      memory_mb    = 3072
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  dhcp01 = {
    owner              = "services-vms"
    role               = "dhcp"
    ha                 = { group = "dhcp" } # Proxmox HA; never on a node with another dhcp VM
    node               = "venom"
    vm_id              = 6701
    image              = "vyos"
    management_address = "10.20.67.1/16"
    config = {
      tags      = ["opentofu", "vyos", "dhcp"]
      cpu_cores = 2
      memory_mb = 2048
    }
  }
  dhcp02 = {
    owner              = "services-vms"
    role               = "dhcp"
    ha                 = { group = "dhcp" } # Proxmox HA; never on a node with another dhcp VM
    node               = "eldarad"
    vm_id              = 6702
    image              = "vyos"
    management_address = "10.20.67.2/16"
    config = {
      tags      = ["opentofu", "vyos", "dhcp"]
      cpu_cores = 2
      memory_mb = 2048
    }
  }
  mon01 = {
    owner              = "services-vms"
    role               = "monitoring"
    ha                 = { group = "monitoring" } # Proxmox HA; never on a node with another monitoring VM
    node               = "zoness"
    vm_id              = 1130
    image              = "debian13"
    management_address = "10.20.11.30/16"
    # No OOB default gateway is configured here.
    network_devices = [
      {
        # lylat-obs (VNI 5401): Prometheus/Alertmanager, Mimir, Loki query side and their VIPs; Grafana (lylat-app) queries it.
        # Flat 10.54.0.0/16, default route via the anycast gateway 10.54.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1401
        ipv4_address = "10.54.16.30/16"
        ipv4_gateway = "10.54.0.1"
        ipv6_address = "fd69:5401::16:30/64"
      },
      {
        bridge       = "vmbr100"
        ipv4_address = "10.5.11.30/16"
      },
      {
        # HA L2VNI 5016 (l2vnis.ha_monitor): keepalived (VIPs 10.5.11.102, 10.54.16.102) and Alertmanager gossip.
        bridge       = "vmbr4000"
        vlan_id      = 1016
        ipv4_address = "10.50.16.30/24"
        ipv6_address = "fd69:5016::30/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.16.30/16"
        ipv6_address = "fd69:5501::16:30/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "monitoring"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 200 # Prometheus TSDB (+ the retired Postgres and InfluxDB data dirs until they're removed).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  triage01 = {
    # dark-triage helpdesk (github.com/houndsolo/vc-ticketing-system), HA pair with triage02:
    # Podman Quadlet + keepalived (VIP 10.52.13.105) deployed by services-config (ticketing.tf),
    # data in Postgres (Patroni). Same last octet everywhere (.43), like the monitoring VMs.
    owner              = "services-vms"
    role               = "ticketing"
    ha                 = { group = "ticketing", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "fichina"
    vm_id              = 1143
    image              = "debian13"
    management_address = "10.20.11.43/16"
    network_devices = [
      {
        # lylat-app (VNI 5201): Grafana/NetBox/dark-triage and its VIP; reaches Postgres/Valkey (lylat-data) and obs over the zone imports.
        # Flat 10.52.0.0/16, default route via the anycast gateway 10.52.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.13.43/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::13:43/64"
      },
      {
        # HA L2VNI ha_triage: keepalived adverts for the VIP 10.52.13.105.
        bridge       = "vmbr4000"
        vlan_id      = 1013
        ipv4_address = "10.50.13.43/24"
        ipv6_address = "fd69:5013::43/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.13.43/16"
        ipv6_address = "fd69:5501::13:43/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "ticketing"]
      cpu_cores    = 2
      memory_mb    = 2048
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  triage02 = {
    # dark-triage helpdesk (github.com/houndsolo/vc-ticketing-system), HA pair with triage01:
    # Podman Quadlet + keepalived (VIP 10.52.13.105) deployed by services-config (ticketing.tf),
    # data in Postgres (Patroni). Same last octet everywhere (.44), like the monitoring VMs.
    owner              = "services-vms"
    role               = "ticketing"
    ha                 = { group = "ticketing", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "titania"
    vm_id              = 1144
    image              = "debian13"
    management_address = "10.20.11.44/16"
    network_devices = [
      {
        # lylat-app (VNI 5201): Grafana/NetBox/dark-triage and its VIP; reaches Postgres/Valkey (lylat-data) and obs over the zone imports.
        # Flat 10.52.0.0/16, default route via the anycast gateway 10.52.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.13.44/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::13:44/64"
      },
      {
        # HA L2VNI ha_triage: keepalived adverts for the VIP 10.52.13.105.
        bridge       = "vmbr4000"
        vlan_id      = 1013
        ipv4_address = "10.50.13.44/24"
        ipv6_address = "fd69:5013::44/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.13.44/16"
        ipv6_address = "fd69:5501::13:44/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "ticketing"]
      cpu_cores    = 2
      memory_mb    = 2048
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  netbox01 = {
    # NetBox (IPAM/DCIM), HA pair with netbox02: netbox + netbox-worker as Podman Quadlets and keepalived
    # (VIP 10.52.12.106, netbox.lylat.space) deployed by services-config (netbox.tf). Data in Postgres
    # (Patroni, database "netbox"), cache and task queue in Valkey via Sentinel (valkey01-03).
    owner              = "services-vms"
    role               = "netbox"
    ha                 = { group = "netbox", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "macbeth"
    vm_id              = 1145
    image              = "debian13"
    management_address = "10.20.11.45/16"
    network_devices = [
      {
        # lylat-app (VNI 5201): Grafana/NetBox/dark-triage and its VIP; reaches Postgres/Valkey (lylat-data) and obs over the zone imports.
        # Flat 10.52.0.0/16, default route via the anycast gateway 10.52.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.12.45/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::12:45/64"
      },
      {
        # Ceph public network: CephFS (/netbox) mounted at /var/lib/netbox, NetBox's media,
        # scripts and reports shared by both nodes.
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.45/16"
      },
      {
        # HA L2VNI ha_netbox: keepalived adverts for the VIP 10.52.12.106.
        bridge       = "vmbr4000"
        vlan_id      = 1012
        ipv4_address = "10.50.12.45/24"
        ipv6_address = "fd69:5012::45/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.12.45/16"
        ipv6_address = "fd69:5501::12:45/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "netbox"]
      cpu_cores    = 2
      memory_mb    = 4096
      disk_size_gb = 20
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  netbox02 = {
    # NetBox (IPAM/DCIM), HA pair with netbox01: netbox + netbox-worker as Podman Quadlets and keepalived
    # (VIP 10.52.12.106, netbox.lylat.space) deployed by services-config (netbox.tf). Data in Postgres
    # (Patroni, database "netbox"), cache and task queue in Valkey via Sentinel (valkey01-03).
    owner              = "services-vms"
    role               = "netbox"
    ha                 = { group = "netbox", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "venom"
    vm_id              = 1146
    image              = "debian13"
    management_address = "10.20.11.46/16"
    network_devices = [
      {
        # lylat-app (VNI 5201): Grafana/NetBox/dark-triage and its VIP; reaches Postgres/Valkey (lylat-data) and obs over the zone imports.
        # Flat 10.52.0.0/16, default route via the anycast gateway 10.52.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.12.46/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::12:46/64"
      },
      {
        # Ceph public network: CephFS (/netbox) mounted at /var/lib/netbox, NetBox's media,
        # scripts and reports shared by both nodes.
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.46/16"
      },
      {
        # HA L2VNI ha_netbox: keepalived adverts for the VIP 10.52.12.106.
        bridge       = "vmbr4000"
        vlan_id      = 1012
        ipv4_address = "10.50.12.46/24"
        ipv6_address = "fd69:5012::46/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.12.46/16"
        ipv6_address = "fd69:5501::12:46/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "netbox"]
      cpu_cores    = 2
      memory_mb    = 4096
      disk_size_gb = 20
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  nc01 = {
    # Nextcloud app node, active/active trio nc01-03 behind the proxy pair (no VIP): Quadlet pod nginx +
    # nextcloud:fpm + HAProxy (PHP sessions to the Valkey primary), deployed by services-config (nextcloud.tf).
    # Data in Postgres (Patroni, database "nextcloud"), files/config/apps on CephFS /nextcloud.
    owner              = "services-vms"
    role               = "nextcloud"
    ha                 = { group = "nextcloud", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "titania"
    vm_id              = 1152
    image              = "debian13"
    management_address = "10.20.11.52/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.19.52/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::19:52/64"
      },
      {
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.52/16"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.19.52/16"
        ipv6_address = "fd69:5501::19:52/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "nextcloud"]
      cpu_cores    = 4
      memory_mb    = 6144
      disk_size_gb = 32
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  nc02 = {
    # Nextcloud app node, active/active trio nc01-03 behind the proxy pair (no VIP): Quadlet pod nginx +
    # nextcloud:fpm + HAProxy (PHP sessions to the Valkey primary), deployed by services-config (nextcloud.tf).
    # Data in Postgres (Patroni, database "nextcloud"), files/config/apps on CephFS /nextcloud.
    owner              = "services-vms"
    role               = "nextcloud"
    ha                 = { group = "nextcloud", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "fichina"
    vm_id              = 1153
    image              = "debian13"
    management_address = "10.20.11.53/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.19.53/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::19:53/64"
      },
      {
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.53/16"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.19.53/16"
        ipv6_address = "fd69:5501::19:53/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "nextcloud"]
      cpu_cores    = 4
      memory_mb    = 6144
      disk_size_gb = 32
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  nc03 = {
    # Nextcloud app node, active/active trio nc01-03 behind the proxy pair (no VIP): Quadlet pod nginx +
    # nextcloud:fpm + HAProxy (PHP sessions to the Valkey primary), deployed by services-config (nextcloud.tf).
    # Data in Postgres (Patroni, database "nextcloud"), files/config/apps on CephFS /nextcloud.
    owner              = "services-vms"
    role               = "nextcloud"
    ha                 = { group = "nextcloud", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "macbeth"
    vm_id              = 1154
    image              = "debian13"
    management_address = "10.20.11.54/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.19.54/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::19:54/64"
      },
      {
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.54/16"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.19.54/16"
        ipv6_address = "fd69:5501::19:54/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "nextcloud"]
      cpu_cores    = 4
      memory_mb    = 6144
      disk_size_gb = 32
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  rad01 = {
    # FreeRADIUS 3.2 server, pair rad01/rad02 (no VIP: every RADIUS client lists both servers and fails over
    # itself). Podman Quadlet deployed by services-config (radius.tf); users/accounting in Postgres (Patroni,
    # database "radius").
    owner              = "services-vms"
    role               = "radius"
    ha                 = { group = "radius" } # Proxmox HA; never on a node with the other radius VM
    node               = "fichina"
    vm_id              = 1155
    image              = "debian13"
    management_address = "10.20.11.55/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.20.55/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::20:55/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.20.55/16"
        ipv6_address = "fd69:5501::20:55/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "radius"]
      cpu_cores    = 2
      memory_mb    = 2048
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  rad02 = {
    # FreeRADIUS 3.2 server, pair rad01/rad02 (no VIP: every RADIUS client lists both servers). See rad01.
    owner              = "services-vms"
    role               = "radius"
    ha                 = { group = "radius" } # Proxmox HA; never on a node with the other radius VM
    node               = "fortuna"
    vm_id              = 1156
    image              = "debian13"
    management_address = "10.20.11.56/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.20.56/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::20:56/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.20.56/16"
        ipv6_address = "fd69:5501::20:56/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "radius"]
      cpu_cores    = 2
      memory_mb    = 2048
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  git01 = {
    # Forgejo primary, active/passive pair git01/git02 behind the proxy pair (no VIP; git02 is the nginx backup):
    # Postgres (Patroni, database "forgejo"), Valkey (sessions, cache, queues), repositories and data on
    # CephFS /forgejo. Podman Quadlet deployed by services-config (forgejo.tf).
    owner              = "services-vms"
    role               = "forgejo"
    ha                 = { group = "forgejo", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "fichina"
    vm_id              = 1157
    image              = "debian13"
    management_address = "10.20.11.57/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.21.57/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::21:57/64"
      },
      {
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.57/16"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.21.57/16"
        ipv6_address = "fd69:5501::21:57/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "forgejo"]
      cpu_cores    = 2
      memory_mb    = 4096
      disk_size_gb = 20
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  git02 = {
    # Forgejo hot standby for git01 (the proxy's backup server, cron tasks off). See git01.
    owner              = "services-vms"
    role               = "forgejo"
    ha                 = { group = "forgejo", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "fortuna"
    vm_id              = 1158
    image              = "debian13"
    management_address = "10.20.11.58/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.21.58/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::21:58/64"
      },
      {
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.58/16"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.21.58/16"
        ipv6_address = "fd69:5501::21:58/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "forgejo"]
      cpu_cores    = 2
      memory_mb    = 4096
      disk_size_gb = 20
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  bao01 = {
    # OpenBao (secrets store) node, 3-node integrated-Raft cluster bao01-03 behind the proxy pair
    # (https://bao.lylat.space). Data on this VM's own disk (no Patroni/Valkey/CephFS dependency), static-key
    # auto-unseal. Quadlet deployed by services-config (openbao.tf); bao01 self-initializes the cluster.
    owner              = "services-vms"
    role               = "bao"
    ha                 = { group = "bao" } # Proxmox HA; never on a node with another bao VM (Raft quorum)
    node               = "fichina"
    vm_id              = 1160
    image              = "debian13"
    management_address = "10.20.11.60/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.21.60/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::21:60/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.21.60/16"
        ipv6_address = "fd69:5501::21:60/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "openbao"]
      cpu_cores    = 1
      memory_mb    = 1024
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  bao02 = {
    # OpenBao node, joins bao01's Raft cluster. See bao01.
    owner              = "services-vms"
    role               = "bao"
    ha                 = { group = "bao" } # Proxmox HA; never on a node with another bao VM (Raft quorum)
    node               = "titania"
    vm_id              = 1161
    image              = "debian13"
    management_address = "10.20.11.61/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.21.61/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::21:61/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.21.61/16"
        ipv6_address = "fd69:5501::21:61/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "openbao"]
      cpu_cores    = 1
      memory_mb    = 1024
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  bao03 = {
    # OpenBao node, joins bao01's Raft cluster. See bao01.
    owner              = "services-vms"
    role               = "bao"
    ha                 = { group = "bao" } # Proxmox HA; never on a node with another bao VM (Raft quorum)
    node               = "venom"
    vm_id              = 1162
    image              = "debian13"
    management_address = "10.20.11.62/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.21.62/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::21:62/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.21.62/16"
        ipv6_address = "fd69:5501::21:62/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "openbao"]
      cpu_cores    = 1
      memory_mb    = 1024
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  arr01 = {
    # Media automation ("arr stack"), single VM: Prowlarr, Sonarr, Radarr, Bazarr, Jellyfin and Seerr in one
    # Podman pod (services-config arr.tf). Media and downloads on CephFS /media (mounted at /data; the torrent
    # client on CT 877, 10.8.7.7, writes to the same share), app configs on the local disk.
    # https://<app>.lylat.space via the proxy pair (VLAN 2). VM ID and addresses chosen by the owner to sit
    # beside CT 877 (torrent).
    owner              = "services-vms"
    role               = "arr"
    ha                 = { group = "arr" } # Proxmox HA restarts it elsewhere if titania dies (single VM, no spread rule)
    node               = "titania"
    vm_id              = 878
    image              = "debian13"
    management_address = "10.20.7.8/16"
    network_devices = [
      {
        # Main address on VLAN 2 (lylat-edge), the proxies' own VLAN: nginx reaches the app ports directly.
        bridge       = "vmbr4000"
        vlan_id      = 2
        ipv4_address = "10.2.7.8/16"
        ipv4_gateway = "10.2.0.1"
      },
      {
        # VLAN 8, beside CT 877 (torrent, 10.8.7.7): Sonarr/Radarr -> qBittorrent on the same subnet (the CT's
        # WireGuard tunnel only answers 10.8/16 and 10.27/16).
        bridge       = "vmbr4000"
        vlan_id      = 8
        ipv4_address = "10.8.7.8/16"
      },
      {
        # Ceph public: the CephFS /media mount.
        bridge       = "vmbr27"
        ipv4_address = "10.27.7.8/16"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.7.8/16"
        ipv6_address = "fd69:5501::7:8/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "arr"]
      cpu_cores    = 8 # Jellyfin transcodes on the CPU (no GPU in this VM)
      memory_mb    = 16384
      disk_size_gb = 100 # app databases, Jellyfin metadata and transcode cache
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  drawio01 = {
    # draw.io web editor (services-config drawio.tf): the jgraph/drawio image as a Podman Quadlet container,
    # stateless (diagrams live in the browser or the user's files). https://drawio.lylat.space via the proxy pair.
    # Stopped 2026-11-29: draw.io runs on lylat-k8s now (roots/talos/manifests/drawio). Kept as the rollback until
    # it is retired; start it again with state = "started" (and put the proxy.tf host + DNS back).
    owner              = "services-vms"
    role               = "drawio"
    ha                 = { group = "drawio", state = "stopped" }
    node               = "fichina"
    vm_id              = 1163
    image              = "debian13"
    management_address = "10.20.11.63/16"
    network_devices = [
      {
        # lylat-app (VNI 5201), app id 22: the proxies reach :8080 here. Default route via the anycast gateway.
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.22.63/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::22:63/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.22.63/16"
        ipv6_address = "fd69:5501::22:63/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "drawio"]
      cpu_cores    = 2
      memory_mb    = 2048 # Tomcat/JVM serving static files
      disk_size_gb = 10   # OS + the ~1 GB image; no data
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  matrix01 = {
    # Matrix homeserver (services-config matrix.tf): continuwuity as a Podman Quadlet container, database on this
    # disk (RocksDB), plus ntfy (UnifiedPush for the phones). Internal only, no federation;
    # https://matrix.lylat.space and https://ntfy.lylat.space via the proxy pair.
    owner              = "services-vms"
    role               = "matrix"
    ha                 = { group = "matrix", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "fichina"
    vm_id              = 1164
    image              = "debian13"
    management_address = "10.20.11.64/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.23.64/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::23:64/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.23.64/16"
        ipv6_address = "fd69:5501::23:64/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "matrix"]
      cpu_cores    = 2
      memory_mb    = 2048 # continuwuity idles at ~100-300 MB for a few users; RocksDB cache
      disk_size_gb = 30   # OS + image + database and media uploads (grows with attachments; Proxmox can grow it)
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  hermes01 = {
    # Hermes Agent (services-config hermes.tf): the Matrix gateway (@hermes, profile qwen = @qwen), its sessions,
    # skills, memories and cron, plus herdr for the agent panes. Off a0-nix for isolation: the tofu repo, state and
    # device credentials stay there; Hermes reaches them over ssh (key made on this VM). No web UI, no proxy host.
    owner              = "services-vms"
    role               = "hermes"
    ha                 = { group = "hermes" } # Proxmox HA restarts it elsewhere if fortuna dies (single VM, no spread rule)
    node               = "fortuna"
    vm_id              = 1165
    image              = "debian13"
    management_address = "10.20.11.65/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.24.65/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::24:65/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.24.65/16"
        ipv6_address = "fd69:5501::24:65/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "hermes"]
      cpu_cores    = 4    # gateway + a few CLI sessions in herdr panes + Chromium for the browser tool
      memory_mb    = 8192 # a0-nix today: Hermes processes ~1.7 GB RSS with 8 sessions, Chromium adds ~0.5-1 GB per browser
      disk_size_gb = 40   # OS, Chromium, uv Python + venv (~2 GB), HERMES_HOME (~0.5 GB, state.db grows ~75 MB/week), caches
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  valkey01 = {
    # Valkey + Sentinel for NetBox (cache and task queue), trio valkey01-03: valkey01 starts as the
    # primary, the others replicate; the three Sentinels (quorum 2) promote a replica if the primary
    # dies. Deployed by services-config (valkey.tf). No VIP: NetBox asks the Sentinels for the primary.
    owner              = "services-vms"
    role               = "valkey"
    ha                 = { group = "valkey", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "fichina"
    vm_id              = 1147
    image              = "debian13"
    management_address = "10.20.11.47/16"
    network_devices = [
      {
        # lylat-data (VNI 5601): Postgres (VIP 10.56.14.104) / Valkey + Sentinel for the apps in lylat-app.
        # Flat 10.56.0.0/16, default route via the anycast gateway 10.56.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1601
        ipv4_address = "10.56.15.47/16"
        ipv4_gateway = "10.56.0.1"
        ipv6_address = "fd69:5601::15:47/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.15.47/16"
        ipv6_address = "fd69:5501::15:47/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "valkey"]
      cpu_cores    = 2
      memory_mb    = 2048
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  valkey02 = {
    # Valkey + Sentinel for NetBox (cache and task queue), trio valkey01-03: valkey01 starts as the
    # primary, the others replicate; the three Sentinels (quorum 2) promote a replica if the primary
    # dies. Deployed by services-config (valkey.tf). No VIP: NetBox asks the Sentinels for the primary.
    owner              = "services-vms"
    role               = "valkey"
    ha                 = { group = "valkey", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "titania"
    vm_id              = 1148
    image              = "debian13"
    management_address = "10.20.11.48/16"
    network_devices = [
      {
        # lylat-data (VNI 5601): Postgres (VIP 10.56.14.104) / Valkey + Sentinel for the apps in lylat-app.
        # Flat 10.56.0.0/16, default route via the anycast gateway 10.56.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1601
        ipv4_address = "10.56.15.48/16"
        ipv4_gateway = "10.56.0.1"
        ipv6_address = "fd69:5601::15:48/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.15.48/16"
        ipv6_address = "fd69:5501::15:48/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "valkey"]
      cpu_cores    = 2
      memory_mb    = 2048
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  valkey03 = {
    # Valkey + Sentinel for NetBox (cache and task queue), trio valkey01-03: valkey01 starts as the
    # primary, the others replicate; the three Sentinels (quorum 2) promote a replica if the primary
    # dies. Deployed by services-config (valkey.tf). No VIP: NetBox asks the Sentinels for the primary.
    owner              = "services-vms"
    role               = "valkey"
    ha                 = { group = "valkey", state = "stopped" } # stopped 2026-11-29: moved to lylat-k8s, deleted after verification
    node               = "fortuna"
    vm_id              = 1149
    image              = "debian13"
    management_address = "10.20.11.49/16"
    network_devices = [
      {
        # lylat-data (VNI 5601): Postgres (VIP 10.56.14.104) / Valkey + Sentinel for the apps in lylat-app.
        # Flat 10.56.0.0/16, default route via the anycast gateway 10.56.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1601
        ipv4_address = "10.56.15.49/16"
        ipv4_gateway = "10.56.0.1"
        ipv6_address = "fd69:5601::15:49/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.15.49/16"
        ipv6_address = "fd69:5501::15:49/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "valkey"]
      cpu_cores    = 2
      memory_mb    = 2048
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  proxy01 = {
    # nginx reverse proxy, HA pair with proxy02: HTTPS front end for the web UIs (https://<name>.lylat.space,
    # Let's Encrypt wildcard from roots/certs via Cloudflare DNS-01), keepalived VIP 10.2.11.107.
    # Same last octet everywhere (.50), like the other service VMs.
    owner              = "services-vms"
    role               = "proxy"
    ha                 = { group = "proxy" } # Proxmox HA; never on a node with another proxy VM
    node               = "macbeth"
    vm_id              = 1150
    image              = "debian13"
    management_address = "10.20.11.50/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 2
        ipv4_address = "10.2.11.50/16"
        ipv4_gateway = "10.2.0.1"
      },
      {
        # lylat-app (VNI 5201): upstream leg to the Grafana/NetBox/dark-triage VIPs in 10.52.0.0/16, on-link.
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.10.50/16"
        ipv6_address = "fd69:5201::10:50/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1010
        ipv4_address = "10.50.10.50/24"
        ipv6_address = "fd69:5010::50/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.10.50/16"
        ipv6_address = "fd69:5501::10:50/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "proxy"]
      cpu_cores    = 2
      memory_mb    = 2048
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  proxy02 = {
    # nginx reverse proxy, HA pair with proxy01: HTTPS front end for the web UIs (https://<name>.lylat.space,
    # Let's Encrypt wildcard from roots/certs via Cloudflare DNS-01), keepalived VIP 10.2.11.107.
    # Same last octet everywhere (.51), like the other service VMs.
    owner              = "services-vms"
    role               = "proxy"
    ha                 = { group = "proxy" } # Proxmox HA; never on a node with another proxy VM
    node               = "fichina"
    vm_id              = 1151
    image              = "debian13"
    management_address = "10.20.11.51/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 2
        ipv4_address = "10.2.11.51/16"
        ipv4_gateway = "10.2.0.1"
      },
      {
        # lylat-app (VNI 5201): upstream leg to the Grafana/NetBox/dark-triage VIPs in 10.52.0.0/16, on-link.
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.10.51/16"
        ipv6_address = "fd69:5201::10:51/64"
      },
      {
        bridge       = "vmbr4000"
        vlan_id      = 1010
        ipv4_address = "10.50.10.51/24"
        ipv6_address = "fd69:5010::51/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.10.51/16"
        ipv6_address = "fd69:5501::10:51/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "proxy"]
      cpu_cores    = 2
      memory_mb    = 2048
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  mon02 = {
    # Prometheus/Alertmanager replica of mon01.
    owner              = "services-vms"
    role               = "monitoring"
    ha                 = { group = "monitoring" } # Proxmox HA; never on a node with another monitoring VM
    node               = "macbeth"
    vm_id              = 1131
    image              = "debian13"
    management_address = "10.20.11.31/16"
    # No OOB default gateway is configured here. Same NIC order as mon01.
    network_devices = [
      {
        # lylat-obs (VNI 5401): Prometheus/Alertmanager, Mimir, Loki query side and their VIPs; Grafana (lylat-app) queries it.
        # Flat 10.54.0.0/16, default route via the anycast gateway 10.54.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1401
        ipv4_address = "10.54.16.31/16"
        ipv4_gateway = "10.54.0.1"
        ipv6_address = "fd69:5401::16:31/64"
      },
      {
        bridge       = "vmbr100"
        ipv4_address = "10.5.11.31/16"
      },
      {
        # HA L2VNI 5016 (l2vnis.ha_monitor): keepalived (VIPs 10.5.11.102, 10.54.16.102) and Alertmanager gossip.
        bridge       = "vmbr4000"
        vlan_id      = 1016
        ipv4_address = "10.50.16.31/24"
        ipv6_address = "fd69:5016::31/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.16.31/16"
        ipv6_address = "fd69:5501::16:31/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "monitoring"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 200 # Prometheus TSDB (+ the retired InfluxDB's data until it's removed).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  graf01 = {
    owner              = "services-vms"
    role               = "grafana"
    ha                 = { group = "grafana" } # Proxmox HA; never on a node with another grafana VM
    node               = "venom"
    vm_id              = 1132
    image              = "debian13"
    management_address = "10.20.11.32/16"
    # No OOB default gateway is configured here.
    network_devices = [
      {
        # lylat-app (VNI 5201): Grafana/NetBox/dark-triage and its VIP; reaches Postgres/Valkey (lylat-data) and obs over the zone imports.
        # Flat 10.52.0.0/16, default route via the anycast gateway 10.52.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.11.32/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::11:32/64"
      },
      {
        # HA L2VNI 5011 (l2vnis.ha_grafana): keepalived (VIP 10.52.11.100) and alerting HA (9094).
        bridge       = "vmbr4000"
        vlan_id      = 1011
        ipv4_address = "10.50.11.32/24"
        ipv6_address = "fd69:5011::32/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.11.32/16"
        ipv6_address = "fd69:5501::11:32/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "monitoring"]
      cpu_cores    = 2
      memory_mb    = 4096
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  graf02 = {
    owner              = "services-vms"
    role               = "grafana"
    ha                 = { group = "grafana" } # Proxmox HA; never on a node with another grafana VM
    node               = "eldarad"
    vm_id              = 1133
    image              = "debian13"
    management_address = "10.20.11.33/16"
    # No OOB default gateway is configured here.
    network_devices = [
      {
        # lylat-app (VNI 5201): Grafana/NetBox/dark-triage and its VIP; reaches Postgres/Valkey (lylat-data) and obs over the zone imports.
        # Flat 10.52.0.0/16, default route via the anycast gateway 10.52.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1201
        ipv4_address = "10.52.11.33/16"
        ipv4_gateway = "10.52.0.1"
        ipv6_address = "fd69:5201::11:33/64"
      },
      {
        # HA L2VNI 5011 (l2vnis.ha_grafana): keepalived (VIP 10.52.11.100) and alerting HA (9094).
        bridge       = "vmbr4000"
        vlan_id      = 1011
        ipv4_address = "10.50.11.33/24"
        ipv6_address = "fd69:5011::33/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.11.33/16"
        ipv6_address = "fd69:5501::11:33/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "monitoring"]
      cpu_cores    = 2
      memory_mb    = 4096
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  loki01 = {
    owner              = "services-vms"
    role               = "logging"
    ha                 = { group = "logging" } # Proxmox HA; never on a node with another logging VM
    node               = "zoness"
    vm_id              = 1134
    image              = "debian13"
    management_address = "10.20.11.34/16"
    network_devices = [
      {
        # lylat-obs (VNI 5401): Prometheus/Alertmanager, Mimir, Loki query side and their VIPs; Grafana (lylat-app) queries it.
        # Flat 10.54.0.0/16, default route via the anycast gateway 10.54.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1401
        ipv4_address = "10.54.18.34/16"
        ipv4_gateway = "10.54.0.1"
        ipv6_address = "fd69:5401::18:34/64"
      },
      {
        # Monitoring network: syslog and log pushes from devices and PVE nodes.
        bridge       = "vmbr100"
        ipv4_address = "10.5.11.34/16"
      },
      {
        # Ceph public network: the local RGW (S3 for Loki) talks to the mons and OSDs.
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.34/16"
      },
      {
        # HA L2VNI 5018 (l2vnis.ha_logging): Loki memberlist/gRPC and keepalived adverts.
        bridge       = "vmbr4000"
        vlan_id      = 1018
        ipv4_address = "10.50.18.34/24"
        ipv6_address = "fd69:5018::34/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.18.34/16"
        ipv6_address = "fd69:5501::18:34/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "logging"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 60 # Loki WAL and caches; chunks live in Ceph (RGW).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  loki02 = {
    owner              = "services-vms"
    role               = "logging"
    ha                 = { group = "logging" } # Proxmox HA; never on a node with another logging VM
    node               = "titania"
    vm_id              = 1135
    image              = "debian13"
    management_address = "10.20.11.35/16"
    network_devices = [
      {
        # lylat-obs (VNI 5401): Prometheus/Alertmanager, Mimir, Loki query side and their VIPs; Grafana (lylat-app) queries it.
        # Flat 10.54.0.0/16, default route via the anycast gateway 10.54.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1401
        ipv4_address = "10.54.18.35/16"
        ipv4_gateway = "10.54.0.1"
        ipv6_address = "fd69:5401::18:35/64"
      },
      {
        # Monitoring network: syslog and log pushes from devices and PVE nodes.
        bridge       = "vmbr100"
        ipv4_address = "10.5.11.35/16"
      },
      {
        # Ceph public network: the local RGW (S3 for Loki) talks to the mons and OSDs.
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.35/16"
      },
      {
        # HA L2VNI 5018 (l2vnis.ha_logging): Loki memberlist/gRPC and keepalived adverts.
        bridge       = "vmbr4000"
        vlan_id      = 1018
        ipv4_address = "10.50.18.35/24"
        ipv6_address = "fd69:5018::35/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.18.35/16"
        ipv6_address = "fd69:5501::18:35/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "logging"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 60 # Loki WAL and caches; chunks live in Ceph (RGW).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  loki03 = {
    owner              = "services-vms"
    role               = "logging"
    ha                 = { group = "logging" } # Proxmox HA; never on a node with another logging VM
    node               = "fortuna"
    vm_id              = 1136
    image              = "debian13"
    management_address = "10.20.11.36/16"
    network_devices = [
      {
        # lylat-obs (VNI 5401): Prometheus/Alertmanager, Mimir, Loki query side and their VIPs; Grafana (lylat-app) queries it.
        # Flat 10.54.0.0/16, default route via the anycast gateway 10.54.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1401
        ipv4_address = "10.54.18.36/16"
        ipv4_gateway = "10.54.0.1"
        ipv6_address = "fd69:5401::18:36/64"
      },
      {
        # Monitoring network: syslog and log pushes from devices and PVE nodes.
        bridge       = "vmbr100"
        ipv4_address = "10.5.11.36/16"
      },
      {
        # Ceph public network: the local RGW (S3 for Loki) talks to the mons and OSDs.
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.36/16"
      },
      {
        # HA L2VNI 5018 (l2vnis.ha_logging): Loki memberlist/gRPC and keepalived adverts.
        bridge       = "vmbr4000"
        vlan_id      = 1018
        ipv4_address = "10.50.18.36/24"
        ipv6_address = "fd69:5018::36/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.18.36/16"
        ipv6_address = "fd69:5501::18:36/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "logging"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 60 # Loki WAL and caches; chunks live in Ceph (RGW).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }

  mim01 = {
    owner              = "services-vms"
    role               = "metrics"
    ha                 = { group = "metrics" } # Proxmox HA; never on a node with another metrics VM
    node               = "fichina"
    vm_id              = 1137
    image              = "debian13"
    management_address = "10.20.11.37/16"
    network_devices = [
      {
        # lylat-obs (VNI 5401): Prometheus/Alertmanager, Mimir, Loki query side and their VIPs; Grafana (lylat-app) queries it.
        # Flat 10.54.0.0/16, default route via the anycast gateway 10.54.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1401
        ipv4_address = "10.54.17.37/16"
        ipv4_gateway = "10.54.0.1"
        ipv6_address = "fd69:5401::17:37/64"
      },
      {
        # Ceph public network: haproxy to the RGWs (S3 for Mimir blocks).
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.37/16"
      },
      {
        # HA L2VNI 5017 (l2vnis.ha_mimir): Mimir memberlist/gRPC and keepalived adverts.
        bridge       = "vmbr4000"
        vlan_id      = 1017
        ipv4_address = "10.50.17.37/24"
        ipv6_address = "fd69:5017::37/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.17.37/16"
        ipv6_address = "fd69:5501::17:37/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "metrics"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 60 # Mimir WAL, recent blocks and index headers; blocks live in Ceph (RGW).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  mim02 = {
    owner              = "services-vms"
    role               = "metrics"
    ha                 = { group = "metrics" } # Proxmox HA; never on a node with another metrics VM
    node               = "venom"
    vm_id              = 1138
    image              = "debian13"
    management_address = "10.20.11.38/16"
    network_devices = [
      {
        # lylat-obs (VNI 5401): Prometheus/Alertmanager, Mimir, Loki query side and their VIPs; Grafana (lylat-app) queries it.
        # Flat 10.54.0.0/16, default route via the anycast gateway 10.54.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1401
        ipv4_address = "10.54.17.38/16"
        ipv4_gateway = "10.54.0.1"
        ipv6_address = "fd69:5401::17:38/64"
      },
      {
        # Ceph public network: haproxy to the RGWs (S3 for Mimir blocks).
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.38/16"
      },
      {
        # HA L2VNI 5017 (l2vnis.ha_mimir): Mimir memberlist/gRPC and keepalived adverts.
        bridge       = "vmbr4000"
        vlan_id      = 1017
        ipv4_address = "10.50.17.38/24"
        ipv6_address = "fd69:5017::38/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.17.38/16"
        ipv6_address = "fd69:5501::17:38/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "metrics"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 60 # Mimir WAL, recent blocks and index headers; blocks live in Ceph (RGW).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  mim03 = {
    owner              = "services-vms"
    role               = "metrics"
    ha                 = { group = "metrics" } # Proxmox HA; never on a node with another metrics VM
    node               = "eldarad"
    vm_id              = 1139
    image              = "debian13"
    management_address = "10.20.11.39/16"
    network_devices = [
      {
        # lylat-obs (VNI 5401): Prometheus/Alertmanager, Mimir, Loki query side and their VIPs; Grafana (lylat-app) queries it.
        # Flat 10.54.0.0/16, default route via the anycast gateway 10.54.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1401
        ipv4_address = "10.54.17.39/16"
        ipv4_gateway = "10.54.0.1"
        ipv6_address = "fd69:5401::17:39/64"
      },
      {
        # Ceph public network: haproxy to the RGWs (S3 for Mimir blocks).
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.39/16"
      },
      {
        # HA L2VNI 5017 (l2vnis.ha_mimir): Mimir memberlist/gRPC and keepalived adverts.
        bridge       = "vmbr4000"
        vlan_id      = 1017
        ipv4_address = "10.50.17.39/24"
        ipv6_address = "fd69:5017::39/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.17.39/16"
        ipv6_address = "fd69:5501::17:39/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "metrics"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 60 # Mimir WAL, recent blocks and index headers; blocks live in Ceph (RGW).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }

  pg01 = {
    # Patroni member (Postgres 18 + etcd + pgBackRest): the HA database of Grafana, NetBox and dark-triage.
    owner              = "services-vms"
    role               = "postgres"
    ha                 = { group = "postgres" } # Proxmox HA; never on a node with another postgres VM
    node               = "titania"
    vm_id              = 1140
    image              = "debian13"
    management_address = "10.20.11.40/16"
    network_devices = [
      {
        # lylat-data (VNI 5601): Postgres (VIP 10.56.14.104) / Valkey + Sentinel for the apps in lylat-app.
        # Flat 10.56.0.0/16, default route via the anycast gateway 10.56.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1601
        ipv4_address = "10.56.14.40/16"
        ipv4_gateway = "10.56.0.1"
        ipv6_address = "fd69:5601::14:40/64"
      },
      {
        # Ceph public network: haproxy to the RGWs (pgBackRest WAL archive and base backups in S3).
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.40/16"
      },
      {
        # HA L2VNI 5014 (l2vnis.ha_postgres): streaming replication, etcd, Patroni REST, keepalived adverts.
        bridge       = "vmbr4000"
        vlan_id      = 1014
        ipv4_address = "10.50.14.40/24"
        ipv6_address = "fd69:5014::40/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.14.40/16"
        ipv6_address = "fd69:5501::14:40/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "postgres"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 40 # Postgres data dir (POSIX filesystem); backups and WAL archive live in Ceph (RGW).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  pg02 = {
    # Patroni member (Postgres 18 + etcd + pgBackRest): the HA database of Grafana, NetBox and dark-triage.
    owner              = "services-vms"
    role               = "postgres"
    ha                 = { group = "postgres" } # Proxmox HA; never on a node with another postgres VM
    node               = "fortuna"
    vm_id              = 1141
    image              = "debian13"
    management_address = "10.20.11.41/16"
    network_devices = [
      {
        # lylat-data (VNI 5601): Postgres (VIP 10.56.14.104) / Valkey + Sentinel for the apps in lylat-app.
        # Flat 10.56.0.0/16, default route via the anycast gateway 10.56.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1601
        ipv4_address = "10.56.14.41/16"
        ipv4_gateway = "10.56.0.1"
        ipv6_address = "fd69:5601::14:41/64"
      },
      {
        # Ceph public network: haproxy to the RGWs (pgBackRest WAL archive and base backups in S3).
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.41/16"
      },
      {
        # HA L2VNI 5014 (l2vnis.ha_postgres): streaming replication, etcd, Patroni REST, keepalived adverts.
        bridge       = "vmbr4000"
        vlan_id      = 1014
        ipv4_address = "10.50.14.41/24"
        ipv6_address = "fd69:5014::41/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.14.41/16"
        ipv6_address = "fd69:5501::14:41/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "postgres"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 40 # Postgres data dir (POSIX filesystem); backups and WAL archive live in Ceph (RGW).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  pg03 = {
    # Patroni member (Postgres 18 + etcd + pgBackRest): the HA database of Grafana, NetBox and dark-triage.
    owner              = "services-vms"
    role               = "postgres"
    ha                 = { group = "postgres" } # Proxmox HA; never on a node with another postgres VM
    node               = "venom"
    vm_id              = 1142
    image              = "debian13"
    management_address = "10.20.11.42/16"
    network_devices = [
      {
        # lylat-data (VNI 5601): Postgres (VIP 10.56.14.104) / Valkey + Sentinel for the apps in lylat-app.
        # Flat 10.56.0.0/16, default route via the anycast gateway 10.56.0.1 (zone design, Obsidian zone-design.md).
        bridge       = "vmbr4000"
        vlan_id      = 1601
        ipv4_address = "10.56.14.42/16"
        ipv4_gateway = "10.56.0.1"
        ipv6_address = "fd69:5601::14:42/64"
      },
      {
        # Ceph public network: haproxy to the RGWs (pgBackRest WAL archive and base backups in S3).
        bridge       = "vmbr27"
        ipv4_address = "10.27.11.42/16"
      },
      {
        # HA L2VNI 5014 (l2vnis.ha_postgres): streaming replication, etcd, Patroni REST, keepalived adverts.
        bridge       = "vmbr4000"
        vlan_id      = 1014
        ipv4_address = "10.50.14.42/24"
        ipv6_address = "fd69:5014::42/64"
      },
      {
        # lylat-telemetry (VNI 5501): scrapes and log pushes. Flat 10.55.0.0/16, gateway 10.55.0.1 (no default
        # route here, none needed: everything in the zone is on-link). Zone design: Obsidian zone-design.md.
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.14.42/16"
        ipv6_address = "fd69:5501::14:42/64"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "postgres"]
      cpu_cores    = 4
      memory_mb    = 8192
      disk_size_gb = 40 # Postgres data dir (POSIX filesystem); backups and WAL archive live in Ceph (RGW).
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }

  ebgptest11 = {
    # Test host behind leaf-11 (VLAN 33, hay-k8s L2VNI 9033) used to verify the eBGP fabric, no HA. Remove with commit 15eac25.
    owner              = "workloads"
    node               = "fichina"
    vm_id              = 9011
    image              = "debian13"
    management_address = "10.20.11.211/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 33
        ipv4_address = "10.33.99.11/16"
        ipv4_gateway = "10.33.0.1"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "ebgp-test"]
      cpu_cores    = 1
      memory_mb    = 1024
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }
  ebgptest15 = {
    # Test host behind leaf-15 (VLAN 33, hay-k8s L2VNI 9033) used to verify the eBGP fabric, no HA. Remove with commit 15eac25.
    owner              = "workloads"
    node               = "fortuna"
    vm_id              = 9015
    image              = "debian13"
    management_address = "10.20.11.215/16"
    network_devices = [
      {
        bridge       = "vmbr4000"
        vlan_id      = 33
        ipv4_address = "10.33.99.15/16"
        ipv4_gateway = "10.33.0.1"
      },
    ]
    config = {
      tags         = ["opentofu", "debian", "ebgp-test"]
      cpu_cores    = 1
      memory_mb    = 1024
      disk_size_gb = 10
      ssh_username = "mechanic"
      ssh_pubkeys  = ["desktop"]
    }
  }

  # Talos Kubernetes cluster lylat-k8s (roots/talos; design roots/talos/README.md). Block 10.100.0.0/13, "100" everywhere:
  # VM id 100<h>, mgmt 10.20.100.<h>, node segment 10.100.100.<h> (lylat-k8s VLAN 100), Ceph public 10.27.100.<h>
  # (workers), telemetry 10.55.100.<h>. Talos has no ssh/cloud-init user: cloud-init only hands it the NIC addresses (nocloud platform).
  # NIC order = eth0.. (net.ifnames=0 in the schematic): the Talos config patches name eth0 (VIP) and rely on it.
  k8s-cp01 = {
    owner              = "talos"
    role               = "controlplane"
    ha                 = { group = "k8s-cp" } # Proxmox HA restarts it elsewhere; never two of the group on one node
    node               = "fichina"
    vm_id              = 10011
    image              = "talos"           # roots/talos adds this vm_images entry (the Image Factory qcow2 it downloads)
    management_address = "10.20.100.11/16" # eth0: Talos API (50000), Kubernetes API + VIP 10.20.100.10; no gateway
    network_devices = [
      {
        # eth1, lylat-k8s (VNI 9100): kubelet/etcd node IP, pod traffic (Cilium native routing), BGP to the leaf, default route.
        bridge       = "vmbr4000"
        vlan_id      = 100
        ipv4_address = "10.100.100.11/16"
        ipv4_gateway = "10.100.0.1"
      },
      {
        # eth2, lylat-telemetry (VNI 5501): node-exporter scrapes, Alloy log pushes. No gateway (on-link).
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.100.11/16"
      },
    ]
    config = {
      cpu_type     = "x86-64-v3" # same CPU model across the cluster (workers need v3 for cephcsi)
      tags         = ["opentofu", "talos", "k8s-cp"]
      cpu_cores    = 4    # etcd + apiserver + Cilium; Talos recommends 4 cores for a control plane
      memory_mb    = 4096 # small cluster: ~2-2.5 GiB used; Talos minimum 2 GiB, recommended 4 GiB
      disk_size_gb = 20   # Talos ~1 GB; EPHEMERAL (etcd, images, logs) grows into the rest
    }
  }
  k8s-cp02 = {
    owner              = "talos"
    role               = "controlplane"
    ha                 = { group = "k8s-cp" } # Proxmox HA restarts it elsewhere; never two of the group on one node
    node               = "titania"
    vm_id              = 10012
    image              = "talos"           # roots/talos adds this vm_images entry (the Image Factory qcow2 it downloads)
    management_address = "10.20.100.12/16" # eth0: Talos API (50000), Kubernetes API + VIP 10.20.100.10; no gateway
    network_devices = [
      {
        # eth1, lylat-k8s (VNI 9100): kubelet/etcd node IP, pod traffic (Cilium native routing), BGP to the leaf, default route.
        bridge       = "vmbr4000"
        vlan_id      = 100
        ipv4_address = "10.100.100.12/16"
        ipv4_gateway = "10.100.0.1"
      },
      {
        # eth2, lylat-telemetry (VNI 5501): node-exporter scrapes, Alloy log pushes. No gateway (on-link).
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.100.12/16"
      },
    ]
    config = {
      cpu_type     = "x86-64-v3" # same CPU model across the cluster (workers need v3 for cephcsi)
      tags         = ["opentofu", "talos", "k8s-cp"]
      cpu_cores    = 4    # etcd + apiserver + Cilium; Talos recommends 4 cores for a control plane
      memory_mb    = 4096 # small cluster: ~2-2.5 GiB used; Talos minimum 2 GiB, recommended 4 GiB
      disk_size_gb = 20   # Talos ~1 GB; EPHEMERAL (etcd, images, logs) grows into the rest
    }
  }
  k8s-cp03 = {
    owner              = "talos"
    role               = "controlplane"
    ha                 = { group = "k8s-cp" } # Proxmox HA restarts it elsewhere; never two of the group on one node
    node               = "zoness"
    vm_id              = 10013
    image              = "talos"           # roots/talos adds this vm_images entry (the Image Factory qcow2 it downloads)
    management_address = "10.20.100.13/16" # eth0: Talos API (50000), Kubernetes API + VIP 10.20.100.10; no gateway
    network_devices = [
      {
        # eth1, lylat-k8s (VNI 9100): kubelet/etcd node IP, pod traffic (Cilium native routing), BGP to the leaf, default route.
        bridge       = "vmbr4000"
        vlan_id      = 100
        ipv4_address = "10.100.100.13/16"
        ipv4_gateway = "10.100.0.1"
      },
      {
        # eth2, lylat-telemetry (VNI 5501): node-exporter scrapes, Alloy log pushes. No gateway (on-link).
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.100.13/16"
      },
    ]
    config = {
      cpu_type     = "x86-64-v3" # same CPU model across the cluster (workers need v3 for cephcsi)
      tags         = ["opentofu", "talos", "k8s-cp"]
      cpu_cores    = 4    # etcd + apiserver + Cilium; Talos recommends 4 cores for a control plane
      memory_mb    = 4096 # small cluster: ~2-2.5 GiB used; Talos minimum 2 GiB, recommended 4 GiB
      disk_size_gb = 20   # Talos ~1 GB; EPHEMERAL (etcd, images, logs) grows into the rest
    }
  }
  k8s-w01 = {
    owner              = "talos"
    role               = "worker"
    ha                 = { group = "k8s-worker" } # Proxmox HA restarts it elsewhere; never two of the group on one node
    node               = "macbeth"
    vm_id              = 10021
    image              = "talos"           # roots/talos adds this vm_images entry (the Image Factory qcow2 it downloads)
    management_address = "10.20.100.21/16" # eth0: Talos API (50000); no gateway
    network_devices = [
      {
        # eth1, lylat-k8s (VNI 9100): kubelet/etcd node IP, pod traffic (Cilium native routing), BGP to the leaf, default route.
        bridge       = "vmbr4000"
        vlan_id      = 100
        ipv4_address = "10.100.100.21/16"
        ipv4_gateway = "10.100.0.1"
      },
      {
        # eth2, Ceph public: ceph-csi (kernel rbd/ceph clients on the node) to the mons/OSDs.
        bridge       = "vmbr27"
        ipv4_address = "10.27.100.21/16"
      },
      {
        # eth3, lylat-telemetry (VNI 5501): node-exporter scrapes, Alloy log pushes. No gateway (on-link).
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.100.21/16"
      },
    ]
    config = {
      cpu_type     = "x86-64-v3" # cephcsi v3.18 images need x86-64-v3 (glibc check); every PVE host is Zen 2+
      tags         = ["opentofu", "talos", "k8s-worker"]
      cpu_cores    = 4
      memory_mb    = 16384 # workloads (web apps + CNPG moved in 2026-11-29); 3 x 16 GiB fits the free RAM on any 6 of the 7 hosts
      disk_size_gb = 50    # container images + emptyDir; PVCs live in Ceph (ceph-csi), not here
    }
  }
  k8s-w02 = {
    owner              = "talos"
    role               = "worker"
    ha                 = { group = "k8s-worker" } # Proxmox HA restarts it elsewhere; never two of the group on one node
    node               = "eldarad"
    vm_id              = 10022
    image              = "talos"           # roots/talos adds this vm_images entry (the Image Factory qcow2 it downloads)
    management_address = "10.20.100.22/16" # eth0: Talos API (50000); no gateway
    network_devices = [
      {
        # eth1, lylat-k8s (VNI 9100): kubelet/etcd node IP, pod traffic (Cilium native routing), BGP to the leaf, default route.
        bridge       = "vmbr4000"
        vlan_id      = 100
        ipv4_address = "10.100.100.22/16"
        ipv4_gateway = "10.100.0.1"
      },
      {
        # eth2, Ceph public: ceph-csi (kernel rbd/ceph clients on the node) to the mons/OSDs.
        bridge       = "vmbr27"
        ipv4_address = "10.27.100.22/16"
      },
      {
        # eth3, lylat-telemetry (VNI 5501): node-exporter scrapes, Alloy log pushes. No gateway (on-link).
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.100.22/16"
      },
    ]
    config = {
      cpu_type     = "x86-64-v3" # cephcsi v3.18 images need x86-64-v3 (glibc check); every PVE host is Zen 2+
      tags         = ["opentofu", "talos", "k8s-worker"]
      cpu_cores    = 4
      memory_mb    = 16384 # workloads (web apps + CNPG moved in 2026-11-29); 3 x 16 GiB fits the free RAM on any 6 of the 7 hosts
      disk_size_gb = 50    # container images + emptyDir; PVCs live in Ceph (ceph-csi), not here
    }
  }
  k8s-w03 = {
    owner              = "talos"
    role               = "worker"
    ha                 = { group = "k8s-worker" } # Proxmox HA restarts it elsewhere; never two of the group on one node
    node               = "fortuna"
    vm_id              = 10023
    image              = "talos"           # roots/talos adds this vm_images entry (the Image Factory qcow2 it downloads)
    management_address = "10.20.100.23/16" # eth0: Talos API (50000); no gateway
    network_devices = [
      {
        # eth1, lylat-k8s (VNI 9100): kubelet/etcd node IP, pod traffic (Cilium native routing), BGP to the leaf, default route.
        bridge       = "vmbr4000"
        vlan_id      = 100
        ipv4_address = "10.100.100.23/16"
        ipv4_gateway = "10.100.0.1"
      },
      {
        # eth2, Ceph public: ceph-csi (kernel rbd/ceph clients on the node) to the mons/OSDs.
        bridge       = "vmbr27"
        ipv4_address = "10.27.100.23/16"
      },
      {
        # eth3, lylat-telemetry (VNI 5501): node-exporter scrapes, Alloy log pushes. No gateway (on-link).
        bridge       = "vmbr4000"
        vlan_id      = 1501
        ipv4_address = "10.55.100.23/16"
      },
    ]
    config = {
      cpu_type     = "x86-64-v3" # cephcsi v3.18 images need x86-64-v3 (glibc check); every PVE host is Zen 2+
      tags         = ["opentofu", "talos", "k8s-worker"]
      cpu_cores    = 4
      memory_mb    = 16384 # workloads (web apps + CNPG moved in 2026-11-29); 3 x 16 GiB fits the free RAM on any 6 of the 7 hosts
      disk_size_gb = 50    # container images + emptyDir; PVCs live in Ceph (ceph-csi), not here
    }
  }
}
