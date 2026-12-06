mock_provider "vyoscmd" {}

variables {
  ha_prefix = "10.6.67.0/24"
  ha = {
    role         = "primary"
    address_slot = 1
    peer_slot    = 2
    peer_name    = "dhcp02"
  }
  name          = "dhcp01"
  management_ip = "10.20.67.1"
  interface_macs = {
    eth1 = "02:00:00:67:01:02"
    eth2 = "02:00:00:67:01:06"
  }
}

run "bind_only_data_interfaces" {
  command = plan
  assert {
    condition = (
      alltrue([for command in vyoscmd_commands.this.commands : !strcontains(command, " hw-id ")]) &&
      alltrue([for command in vyoscmd_commands.this.commands : !strcontains(command, "ethernet eth0 ")]) &&
      vyoscmd_commands.this.endpoint == "https://10.20.67.1"
    )
    error_message = "No hw-id bindings (VyOS names NICs by slot); never change the OOB management interface."
  }
}

run "ha_name_is_peer_hostname" {
  command = plan
  assert {
    condition = (
      contains(vyoscmd_commands.this.commands, "set service dhcp-server high-availability name 'dhcp02'") &&
      alltrue([for command in vyoscmd_commands.this.commands : !strcontains(command, "vyos-DHCP-")])
    )
    error_message = "Kea HA peer name must be the peer's real host-name, or both servers fall into partner-down."
  }
}

run "configure_data_addresses" {
  command = plan
  variables {
    interface_addresses = { eth1 = "10.2.67.1/16", eth2 = "10.6.67.1/16" }
  }
  assert {
    condition = (
      contains(vyoscmd_commands.this.commands, "set interfaces ethernet eth1 address '10.2.67.1/16'") &&
      contains(vyoscmd_commands.this.commands, "set interfaces ethernet eth2 address '10.6.67.1/16'") &&
      alltrue([for command in vyoscmd_commands.this.commands : !strcontains(command, "ethernet eth0 ")])
    )
    error_message = "Set the derived VLAN addresses while leaving management untouched."
  }
}

run "scope_options_override_defaults" {
  command = plan
  variables {
    vnis = [{
      roles     = ["proxmox"]
      vni       = 6200
      vrf       = "test"
      vrf_table = 6200
      vlan_id   = 62
      l2 = {
        "2" = {
          vni             = 9002
          vlan_id         = 2
          anycast_gw_ip   = "10.2.0.5"
          anycast_gw_cidr = 16
          anycast_mac     = "bc:24:11:00:62:00"
          dhcp = {
            scope = {
              ranges        = { "0" = { start = "10.2.5.1", stop = "10.2.5.99" } }
              authoritative = false
              lease_seconds = 3600
              domain_name   = "lab.example"
              domain_search = []
              name_servers  = ["9.9.9.9"]
            }
          }
        }
      }
    }]
  }
  assert {
    condition = (
      contains(output.commands, "set service dhcp-server shared-network-name l2vni9002 subnet 10.2.0.0/16 lease '3600'") &&
      contains(output.commands, "set service dhcp-server shared-network-name l2vni9002 subnet 10.2.0.0/16 option name-server '9.9.9.9'") &&
      !contains(output.commands, "set service dhcp-server shared-network-name l2vni9002 authoritative") &&
      !strcontains(join("\n", output.commands), "option domain-search")
    )
    error_message = "Respect explicit scope overrides, including false authoritative and an empty search list."
  }
}

run "no_exporters_by_default" {
  command = plan
  assert {
    condition     = alltrue([for command in vyoscmd_commands.this.commands : !strcontains(command, "service monitoring")])
    error_message = "Leave the Prometheus exporters unmanaged unless prometheus_exporters is set."
  }
}

run "exporters_on_management_vrf" {
  command = plan
  variables {
    prometheus_exporters = { vrf = "mgmt" }
  }
  assert {
    condition = (
      contains(vyoscmd_commands.this.commands, "set service monitoring prometheus node-exporter listen-address '10.20.67.1'") &&
      contains(vyoscmd_commands.this.commands, "set service monitoring prometheus frr-exporter listen-address '10.20.67.1'") &&
      contains(vyoscmd_commands.this.commands, "set service monitoring prometheus node-exporter vrf 'mgmt'") &&
      contains(vyoscmd_commands.this.commands, "set service monitoring prometheus frr-exporter vrf 'mgmt'")
    )
    error_message = "Bind node/frr exporters to the management address inside the management VRF."
  }
}

run "no_syslog_by_default" {
  command = plan
  assert {
    condition     = alltrue([for command in vyoscmd_commands.this.commands : !strcontains(command, "system syslog")])
    error_message = "Leave remote syslog unmanaged unless syslog is set."
  }
}

run "syslog_tcp_on_management_vrf" {
  command = plan
  variables {
    syslog = { hosts = ["10.20.11.40", "10.20.11.41"], vrf = "mgmt" }
  }
  assert {
    condition = (
      contains(vyoscmd_commands.this.commands, "set system syslog remote 10.20.11.40 facility all level 'info'") &&
      contains(vyoscmd_commands.this.commands, "set system syslog remote 10.20.11.40 port '514'") &&
      contains(vyoscmd_commands.this.commands, "set system syslog remote 10.20.11.40 protocol 'tcp'") &&
      contains(vyoscmd_commands.this.commands, "set system syslog remote 10.20.11.40 format include-timezone") &&
      contains(vyoscmd_commands.this.commands, "set system syslog remote 10.20.11.40 format octet-counted") &&
      contains(vyoscmd_commands.this.commands, "set system syslog remote 10.20.11.40 vrf 'mgmt'") &&
      contains(vyoscmd_commands.this.commands, "set system syslog remote 10.20.11.41 format octet-counted") &&
      contains(vyoscmd_commands.this.commands, "set system syslog remote 10.20.11.41 vrf 'mgmt'")
    )
    error_message = "Send RFC 5424 syslog over TCP with octet-counted framing from the management VRF, to every host."
  }
}

run "syslog_udp_has_no_tcp_framing" {
  command = plan
  variables {
    syslog = { hosts = ["10.5.11.40"], protocol = "udp" }
  }
  assert {
    condition = (
      contains(vyoscmd_commands.this.commands, "set system syslog remote 10.5.11.40 protocol 'udp'") &&
      alltrue([for command in vyoscmd_commands.this.commands : !strcontains(command, "octet-counted") && !strcontains(command, "syslog remote 10.5.11.40 vrf")])
    )
    error_message = "UDP syslog has no octet-counted framing, and no VRF unless one is set."
  }
}

run "reject_unknown_syslog_protocol" {
  command = plan
  variables {
    syslog = { hosts = ["10.20.11.40"], protocol = "tls" }
  }
  expect_failures = [var.syslog]
}

run "ntp_replaces_vyos_defaults" {
  command = plan
  variables {
    ntp = { servers = ["10.20.10.255"], vrf = "mgmt" }
  }
  assert {
    condition = (
      contains(vyoscmd_commands.this.commands, "set service ntp server '10.20.10.255'") &&
      contains(vyoscmd_commands.this.commands, "delete service ntp server 'time1.vyos.net'") &&
      contains(vyoscmd_commands.this.commands, "set service ntp vrf 'mgmt'")
    )
    error_message = "Poll only the configured servers, in the mgmt VRF."
  }
}

run "static_mapping_in_its_scope" {
  command = plan
  variables {
    vnis = [{
      roles     = ["proxmox"]
      vni       = 6200
      vrf       = "test"
      vrf_table = 6200
      vlan_id   = 62
      l2 = {
        "10" = {
          vni             = 9010
          vlan_id         = 10
          anycast_gw_ip   = "10.10.0.1"
          anycast_gw_cidr = 16
          anycast_mac     = "bc:24:11:00:62:10"
          dhcp            = { scope = { ranges = { "0" = { start = "10.10.5.1", stop = "10.10.5.99" } } } }
        }
      }
    }]
    static_mappings = { arwing = { mac = "9c:29:76:f2:a5:e4", ip = "10.10.10.10" } }
  }
  assert {
    condition = (
      contains(output.commands, "set service dhcp-server shared-network-name l2vni9010 subnet 10.10.0.0/16 static-mapping arwing ip-address '10.10.10.10'") &&
      contains(output.commands, "set service dhcp-server shared-network-name l2vni9010 subnet 10.10.0.0/16 static-mapping arwing mac '9c:29:76:f2:a5:e4'")
    )
    error_message = "Put a static mapping into the scope whose subnet holds its address."
  }
}

run "reject_static_mapping_outside_scopes" {
  command = plan
  variables {
    vnis = [{
      roles     = ["proxmox"]
      vni       = 6200
      vrf       = "test"
      vrf_table = 6200
      vlan_id   = 62
      l2 = {
        "10" = {
          vni             = 9010
          vlan_id         = 10
          anycast_gw_ip   = "10.10.0.1"
          anycast_gw_cidr = 16
          anycast_mac     = "bc:24:11:00:62:10"
          dhcp            = { scope = { ranges = { "0" = { start = "10.10.5.1", stop = "10.10.5.99" } } } }
        }
      }
    }]
    static_mappings = { stray = { mac = "02:00:00:00:00:01", ip = "10.99.0.5" } }
  }
  expect_failures = [vyoscmd_commands.this]
}

run "reject_static_mapping_in_dynamic_range" {
  command = plan
  variables {
    vnis = [{
      roles     = ["proxmox"]
      vni       = 6200
      vrf       = "test"
      vrf_table = 6200
      vlan_id   = 62
      l2 = {
        "10" = {
          vni             = 9010
          vlan_id         = 10
          anycast_gw_ip   = "10.10.0.1"
          anycast_gw_cidr = 16
          anycast_mac     = "bc:24:11:00:62:10"
          dhcp            = { scope = { ranges = { "0" = { start = "10.10.5.1", stop = "10.10.5.99" } } } }
        }
      }
    }]
    static_mappings = { clash = { mac = "02:00:00:00:00:02", ip = "10.10.5.50" } }
  }
  expect_failures = [vyoscmd_commands.this]
}
