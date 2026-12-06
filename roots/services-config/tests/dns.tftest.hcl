mock_provider "vyoscmd" {}
mock_provider "dns" {}
mock_provider "random" {
  mock_resource "random_bytes" {
    defaults = { base64 = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" }
  }
}

variables {
  ssh_private_key_path = "/dev/null"
  dns_tsig_secret      = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
}

run "default_records" {
  command = plan
  assert {
    condition = (
      dns_a_record_set.records["greatfox|A"].addresses == toset(["10.20.7.20"]) &&
      dns_a_record_set.records["leaf-17|A"].addresses == toset(["10.20.10.17"]) &&
      dns_a_record_set.records["fichina|A"].zone == "lylat.space."
    )
    error_message = "Generate management and leaf A records as DNS-provider resources."
  }
  assert {
    condition = (
      output.dns_addresses == { dns01 = "10.8.53.1", dns02 = "10.8.53.2" } &&
      length(terraform_data.bind9) == 2 &&
      !strcontains(local.zone_data, "greatfox")
    )
    error_message = "Bootstrap both VMs, but keep user records out of the seed zone."
  }
}

run "custom_records" {
  command = plan
  variables {
    dns_hosts = {
      greatfox    = { AAAA = "fd69:20::20" } # next to greatfox's generated A
      www         = { CNAME = "greatfox.lylat.space." }
      "@"         = { MX = "10 mail.lylat.space.", TXT = "hello world" }
      sub         = { NS = "dns01.lylat.space." }
      pointer     = { PTR = "greatfox.lylat.space." }
      "_dns._udp" = { SRV = "0 5 53 dns01.lylat.space." }
    }
    dns_records = [
      { name = "app", type = "A", data = "10.8.10.1", ttl = 60 },
      { name = "app", type = "A", data = "10.8.10.2", ttl = 60 },
    ]
  }
  assert {
    condition = (
      dns_aaaa_record_set.records["greatfox|AAAA"].addresses == toset(["fd69:20::20"]) &&
      dns_a_record_set.records["greatfox|A"].addresses == toset(["10.20.7.20"]) &&
      dns_cname_record.records["www|CNAME"].cname == "greatfox.lylat.space." &&
      dns_txt_record_set.records["@|TXT"].txt == toset(["hello world"]) &&
      dns_txt_record_set.records["@|TXT"].name == null &&
      dns_ns_record_set.records["sub|NS"].nameservers == toset(["dns01.lylat.space."]) &&
      dns_ptr_record.records["pointer|PTR"].ptr == "greatfox.lylat.space." &&
      one(dns_mx_record_set.records["@|MX"].mx).preference == 10 &&
      one(dns_srv_record_set.records["_dns._udp|SRV"].srv).port == 53 &&
      dns_a_record_set.records["app|A"].addresses == toset(["10.8.10.1", "10.8.10.2"]) &&
      dns_a_record_set.records["app|A"].ttl == 60
    )
    error_message = "Map all eight supported types, repeated values and apex names into native resources."
  }
}

# Names generated from the inventory (vms.auto.tfvars, vips.auto.tfvars): <vm> on the service NIC,
# <vm>.mgmt on the management address, <vip> on each VIP, and the PTRs.
run "inventory_records" {
  command = plan
  assert {
    condition = (
      dns_a_record_set.records["bao01|A"].addresses == toset(["10.52.21.60"]) &&
      dns_a_record_set.records["bao01.mgmt|A"].addresses == toset(["10.20.11.60"]) &&
      dns_a_record_set.records["grafana-vip|A"].addresses == toset(["10.52.11.100"]) &&
      dns_a_record_set.records["fichina.mgmt|A"].addresses == toset(["10.20.7.11"]) &&
      dns_a_record_set.records["leaf-11.mgmt|A"].addresses == toset(["10.20.10.11"])
    )
    error_message = "VMs get <vm> (service NIC) and <vm>.mgmt; VIPs and mgmt aliases for hosts/leaves are generated."
  }
  assert {
    condition = (
      dns_a_record_set.records["dhcp01|A"].addresses == toset(["10.20.67.1"]) &&
      !contains(keys(dns_a_record_set.records), "dns01|A") &&
      dns_a_record_set.records["dns01.mgmt|A"].addresses == toset(["10.20.53.1"])
    )
    error_message = "A VM without a gateway NIC (dhcp01) gets <vm> on its management address; the DNS VMs' <vm> records stay in the seed zone."
  }
  assert {
    condition = (
      dns_ptr_record.reverse["10.20.11.60"].ptr == "bao01.mgmt.lylat.space." &&
      dns_ptr_record.reverse["10.52.21.60"].ptr == "bao01.lylat.space." &&
      dns_ptr_record.reverse["10.52.11.100"].ptr == "grafana-vip.lylat.space." &&
      dns_ptr_record.reverse["10.20.7.11"].ptr == "fichina.lylat.space."
    )
    error_message = "PTRs: management addresses -> <vm>.mgmt (hosts keep the short name), service NICs -> <vm>, VIPs -> <vip>."
  }
}

run "reject_generated_override" {
  command = plan
  variables { dns_hosts = { bao01 = { A = "10.20.11.60" } } }
  expect_failures = [check.dns_hosts_not_generated]
}

run "reject_vip_drift" {
  command = plan
  variables { proxy = { vip = "10.2.11.108/16" } }
  expect_failures = [check.vips_match_services_config]
}

run "reject_shared_vrid_between_roles" {
  command = plan
  variables {
    vips = {
      a = { address = "10.2.11.200/16", vrid = 200, role = "proxy" }
      b = { address = "10.2.11.201/16", vrid = 200, role = "dns" }
    }
  }
  expect_failures = [var.vips]
}

run "reject_mixed_rrset_ttls" {
  command = plan
  variables {
    dns_records = [
      { name = "app", type = "A", data = "10.8.10.1", ttl = 60 },
      { name = "app", type = "A", data = "10.8.10.2", ttl = 300 },
    ]
  }
  expect_failures = [var.dns_records]
}

run "reject_bootstrap_override" {
  command = plan
  variables { dns_hosts = { dns01 = { A = "10.8.99.1" } } }
  expect_failures = [var.dns_hosts]
}

run "reject_unsupported_type" {
  command = plan
  variables { dns_hosts = { "@" = { CAA = "0 issue letsencrypt.org" } } }
  expect_failures = [var.dns_hosts]
}

run "reject_dns_vm_without_service_address" {
  command = plan
  variables {
    vms = {
      dns01 = { owner = "services-vms", role = "dns", node = "venom", vm_id = 5301, network_devices = [{ bridge = "vmbr4000" }] }
    }
  }
  expect_failures = [var.vms]
}

run "generate_tsig_by_default" {
  command = plan
  variables { dns_tsig_secret = null }
  assert {
    condition     = length(random_bytes.dns_tsig) == 1 && random_bytes.dns_tsig[0].length == 32
    error_message = "Generate a persistent 32-byte TSIG secret when none is supplied."
  }
}

run "dhcp_pair_identity" {
  command = plan
  assert {
    condition = (
      local.dhcp_ha.dhcp01.role == "primary" &&
      local.dhcp_ha.dhcp01.address_slot == 1 &&
      local.dhcp_ha.dhcp01.peer_name == "dhcp02" &&
      local.dhcp_ha.dhcp02.role == "secondary" &&
      local.dhcp_ha.dhcp02.address_slot == 2 &&
      local.dhcp_ha.dhcp02.peer_name == "dhcp01"
    )
    error_message = "Order DHCP identities by VM ID and pair local/remote endpoints correctly."
  }
}

run "dhcp_pools_match_example" {
  command = plan
  assert {
    condition = alltrue(flatten([
      for name in ["dhcp01", "dhcp02"] : [
        for command in split("\n", trimspace(file("${path.module}/tests/fixtures/dhcp-pools.set"))) :
        contains(module.dhcp[name].commands, command)
      ]
    ]))
    error_message = "Both DHCP peers must generate every pool/listen command from the supplied example."
  }
  assert {
    condition = alltrue([
      for name in ["dhcp01", "dhcp02"] :
      !contains(module.dhcp[name].commands, "set service dhcp-server listen-interface 'eth0'") &&
      !strcontains(join("\n", module.dhcp[name].commands), "shared-network-name l2vni9011")
    ])
    error_message = "Exclude management and L2VNIs without DHCP enabled."
  }
}

run "preserve_ha_peer_configuration" {
  command = plan
  assert {
    condition = (
      contains(module.dhcp["dhcp01"].commands, "set service dhcp-server high-availability mode 'active-passive'") &&
      contains(module.dhcp["dhcp01"].commands, "set service dhcp-server high-availability source-address '10.50.9.1'") &&
      contains(module.dhcp["dhcp01"].commands, "set service dhcp-server high-availability remote '10.50.9.2'") &&
      contains(module.dhcp["dhcp01"].commands, "set service dhcp-server high-availability status 'primary'") &&
      contains(module.dhcp["dhcp02"].commands, "set service dhcp-server high-availability source-address '10.50.9.2'") &&
      contains(module.dhcp["dhcp02"].commands, "set service dhcp-server high-availability remote '10.50.9.1'") &&
      contains(module.dhcp["dhcp02"].commands, "set service dhcp-server high-availability status 'secondary'") &&
      contains(module.dhcp["dhcp01"].commands, "set service dhcp-server high-availability name 'dhcp02'") &&
      contains(module.dhcp["dhcp02"].commands, "set service dhcp-server high-availability name 'dhcp01'")
    )
    error_message = "Keep the supplied active-passive HA roles, opposite source/remote addresses and real peer names on both peers."
  }
  assert {
    condition = (
      module.dhcp_macs.ha_interfaces.dhcp01 == "eth${length(module.dhcp_macs.data_network_devices.dhcp01) + 1}" &&
      alltrue([for command in module.dhcp["dhcp01"].commands : !strcontains(command, " hw-id ")]) &&
      contains(module.dhcp["dhcp01"].commands, "set interfaces ethernet ${module.dhcp_macs.ha_interfaces.dhcp01} address '10.50.9.1/24'") &&
      contains(module.dhcp["dhcp02"].commands, "set interfaces ethernet ${module.dhcp_macs.ha_interfaces.dhcp02} address '10.50.9.2/24'") &&
      !contains(module.dhcp["dhcp01"].commands, "set service dhcp-server listen-interface '${module.dhcp_macs.ha_interfaces.dhcp01}'")
    )
    error_message = "Kea HA runs on the last NIC (ha_dhcp L2VNI, MAC ..:ff, /24 hosts .1/.2), and Kea doesn't listen for clients there."
  }
}

run "dns_vrrp" {
  command = plan
  assert {
    condition = (
      output.dns_vip == "10.8.53.53" &&
      length(terraform_data.dns_keepalived) == 2 &&
      local.dns_nics.dns01 == { service = "eth1", zone = { interface = "eth2", address = "10.53.53.51" }, ha = { interface = "eth3", address = "10.50.53.51" } } &&
      contains([for f in local.dns_keepalived_files.dns01 : f.content if f.path == "/etc/keepalived/chk_bind.sh" && f.mode == "0755"], templatefile("${path.module}/templates/dns-keepalived-check.sh.tftpl", { address = "10.8.53.1" })) &&
      # A config change reloads keepalived (keeps the VRRP state); the staged config is checked first.
      strcontains(nonsensitive(module.dns_keepalived["dns01"].script), "put '/etc/keepalived/keepalived.conf' '0600' '0:0' reload keepalived\n") &&
      strcontains(nonsensitive(module.dns_keepalived["dns01"].script), "keepalived -t -f \"$stage/etc/keepalived/keepalived.conf\"\n")
    )
    error_message = "keepalived on both DNS VMs: VIP on the service NIC, adverts on the ha_dns NIC, health check on the own address."
  }
}

run "dns_vrrp_disabled" {
  command = plan
  variables { dns_vrrp = null }
  assert {
    condition     = output.dns_vip == null && length(terraform_data.dns_keepalived) == 0
    error_message = "dns_vrrp = null deploys no keepalived and no VIP."
  }
}

run "alloy_journal_to_loki" {
  command = plan
  assert {
    condition = (
      length(terraform_data.dns_alloy) == 2 &&
      sort(keys(local.alloy_parts)) == sort(["arr01", "bao01", "bao02", "bao03", "dns01", "dns02", "hermes01", "proxy01", "proxy02"]) &&
      # Every Alloy VM pushes to Loki's telemetry VIP from its lylat-telemetry NIC (VLAN 1501, since 2026-11-14).
      local.alloy_parts.dns01.files[1].path == "/etc/alloy/config.alloy" &&
      local.alloy_parts.dns01.files[1].content == templatefile("${path.module}/templates/alloy.config.alloy.tftpl", {
        host = "dns01", max_age = "12h", loki_urls = ["http://10.55.18.101:3100"]
      }) &&
      local.alloy_parts.proxy02.files[1].content == templatefile("${path.module}/templates/alloy.config.alloy.tftpl", {
        host = "proxy02", max_age = "12h", loki_urls = ["http://10.55.18.101:3100"]
      }) &&
      local.alloy_parts.bao02.files[1].content == templatefile("${path.module}/templates/alloy.config.alloy.tftpl", {
        host = "bao02", max_age = "12h", loki_urls = ["http://10.55.18.101:3100"]
      }) &&
      # The HTTP listener (scraped by monitoring-config's alloy job) on the telemetry address.
      local.alloy_parts.dns01.files[0].content == templatefile("${path.module}/templates/alloy.container.tftpl", {
        image = local.container_images.alloy, listen = "10.55.53.51:12345"
      }) &&
      strcontains(local.alloy_parts.bao02.verify[0], "http://10.55.21.61:12345/-/ready") &&
      # The staged config is validated before anything is installed; a config change reloads Alloy.
      strcontains(nonsensitive(module.dns_alloy["dns01"].script), "validate /etc/alloy/config.alloy\n") &&
      strcontains(nonsensitive(module.dns_alloy["dns01"].script), "put '/etc/alloy/config.alloy' '0644' '0:0' reload alloy\n")
    )
    error_message = "Alloy on every service VM of this root: the telemetry VIP; listener on the telemetry address :12345."
  }
  assert {
    condition = (
      strcontains(templatefile("${path.module}/templates/alloy.config.alloy.tftpl", { host = "dns01", max_age = "12h", loki_urls = ["http://a:1", "http://b:2"] }), "url = \"http://a:1/loki/api/v1/push\"") &&
      strcontains(templatefile("${path.module}/templates/alloy.config.alloy.tftpl", { host = "dns01", max_age = "12h", loki_urls = ["http://a:1", "http://b:2"] }), "url = \"http://b:2/loki/api/v1/push\"") &&
      strcontains(templatefile("${path.module}/templates/alloy.config.alloy.tftpl", { host = "dns01", max_age = "12h", loki_urls = ["http://a:1"] }), "labels        = { host = \"dns01\", source = \"journal\" }")
    )
    error_message = "One loki.write endpoint per URL; the journal labelled like monitoring-config's VMs (host, source = journal)."
  }
  assert {
    # Level fixes (DT-011), in step with monitoring-config's journal stage: dark-triage's Werkzeug access lines by
    # HTTP status, its own "INFO/WARNING ..." lines, and BIND's "<category>: <severity>:" prefix.
    condition = (
      strcontains(templatefile("${path.module}/templates/alloy.config.alloy.tftpl", { host = "dns01", max_age = "12h", loki_urls = ["http://a:1"] }), "selector = \"{source=\\\"journal\\\", unit=\\\"dark-triage.service\\\"} |~ \\\"HTTP/[0-9.]+\\\\\\\" [1-5][0-9][0-9] \\\"\"") &&
      strcontains(templatefile("${path.module}/templates/alloy.config.alloy.tftpl", { host = "dns01", max_age = "12h", loki_urls = ["http://a:1"] }), "expression = `^(?P<line_level>DEBUG|INFO|WARNING|ERROR|CRITICAL) `") &&
      strcontains(templatefile("${path.module}/templates/alloy.config.alloy.tftpl", { host = "dns01", max_age = "12h", loki_urls = ["http://a:1"] }), "selector = \"{source=\\\"journal\\\", container=\\\"bind9\\\"} |~ \\\"^[a-z0-9-]+: (critical|error|warning|notice|info|debug)( [0-9]+)?: \\\"\"")
    )
    error_message = "The journal stage sets dark-triage's level from the HTTP status / its level word and BIND's from its severity prefix."
  }
}

# BIND logs through named.conf's stderr channel with severity and category (DT-011): -f, because -g ignores the
# logging statement. Changing the Quadlet Exec makes the deploy restart bind9 (not a SIGHUP reload).
run "bind_logging" {
  command = plan
  assert {
    condition = (
      strcontains(templatefile("${path.module}/templates/bind9.container.tftpl", { image = "x", stats_port = 8053 }), "\nExec=-f -c /etc/bind/named.conf\n") &&
      !strcontains(templatefile("${path.module}/templates/bind9.container.tftpl", { image = "x", stats_port = 8053 }), "Exec=-g") &&
      strcontains(templatefile("${path.module}/templates/named.conf.tftpl", {
        address         = "10.8.53.1", vip = null, extra_listen = [], allowed_clients = ["10.0.0.0/8"], transfer_clients = ["10.9.0.0/16"], primary = true,
        primary_address = "10.8.53.1", secondary_addresses = ["10.8.53.2"], stats_port = 8053
      }), "logging {\n    channel stderr_sev {\n        stderr;\n        severity info;\n        print-time no;\n        print-category yes;\n        print-severity yes;\n    };\n    category default { stderr_sev; };\n};\n")
    )
    error_message = "bind9 runs named -f with a stderr channel that prints category and severity."
  }
}

run "zone_transfer_clients" {
  command = plan
  assert {
    condition = (
      strcontains(one([for f in local.bind9_files.dns01 : f.content if f.path == "/etc/bind9-container/named.conf"]), "acl transfer_clients {\n    10.9.0.0/16;\n    10.2.0.0/16;\n    10.0.1.0/24;\n    10.8.6.69/32;\n};") &&
      strcontains(one([for f in local.bind9_files.dns02 : f.content if f.path == "/etc/bind9-container/named.conf"]), "allow-transfer { key \"tofu-lylat\"; transfer_clients; };")
    )
    error_message = "Both servers allow AXFR from dns_transfer_clients besides the TSIG key."
  }
}

run "alloy_disabled" {
  command = plan
  variables { alloy = null }
  assert {
    condition     = length(terraform_data.dns_alloy) == 0 && length(local.alloy_parts) == 0 && length(terraform_data.bind9) == 2
    error_message = "alloy = null installs no Alloy but still deploys BIND."
  }
}

run "reject_bad_alloy_url" {
  command = plan
  variables { alloy = { loki_url = "10.55.18.101:3100" } }
  expect_failures = [var.alloy]
}

run "dns_node_exporter" {
  command = plan
  assert {
    condition = (
      length(terraform_data.dns_node_exporter) == 2 &&
      local.dns_node_exporter_parts.dns01.files[0].content == templatefile("${path.module}/templates/node-exporter.container.tftpl", { image = local.container_images.node_exporter, listen = "10.55.53.51:9100" }) &&
      # Health in the unit: the landing page on the listen address, and systemd waits for it.
      strcontains(local.dns_node_exporter_parts.dns02.files[0].content, "\nHealthCmd=wget -q -O /dev/null http://10.55.53.52:9100/\n") &&
      strcontains(local.dns_node_exporter_parts.dns02.files[0].content, "\nNotify=healthy\n") &&
      # Every service VM's monitoring deployment gets the same exporter on :9100.
      strcontains(local.node_exporter_parts.bao01.files[0].content, "--web.listen-address=10.55.21.60:9100 ") &&
      # The collectors of monitoring-config's VMs, and the D-Bus socket the systemd one needs.
      strcontains(templatefile("${path.module}/templates/node-exporter.container.tftpl", { image = "i", listen = "10.55.53.51:9100" }), "\nExec=--path.rootfs=/host --web.listen-address=10.55.53.51:9100 --collector.netdev.address-info --collector.processes --collector.tcpstat --collector.interrupts --collector.systemd --collector.systemd.unit-include=.+[.](service|socket|timer)\n") &&
      strcontains(templatefile("${path.module}/templates/node-exporter.container.tftpl", { image = "i", listen = "10.55.53.51:9100" }), "\nVolume=/run/dbus/system_bus_socket:/var/run/dbus/system_bus_socket:ro\n")
    )
    error_message = "node_exporter on both DNS VMs, listening on their telemetry address :9100, with address-info (VIP holder) and the processes/tcpstat/interrupts/systemd collectors."
  }
}

run "dns_node_exporter_disabled" {
  command = plan
  variables { dns_node_exporter = null }
  assert {
    condition     = length(terraform_data.dns_node_exporter) == 0
    error_message = "dns_node_exporter = null installs nothing."
  }
}

run "dns_bind_exporter" {
  command = plan
  assert {
    condition = (
      length(terraform_data.dns_bind_exporter) == 2 &&
      local.dns_bind_exporter_parts.dns01.files[0].content == templatefile("${path.module}/templates/bind-exporter.container.tftpl", { image = local.container_images.bind_exporter, stats_port = 8053, listen = "10.55.53.51:9119" }) &&
      strcontains(templatefile("${path.module}/templates/bind-exporter.container.tftpl", { image = "i", stats_port = 8053, listen = "10.55.53.51:9119" }), "\nExec=--bind.stats-url=http://127.0.0.1:8053 --web.listen-address=10.55.53.51:9119 --bind.pid-file=\n") &&
      strcontains(local.dns_bind_exporter_parts.dns02.verify[0], "http://10.55.53.52:9119/metrics") &&
      # The statistics channel it reads, loopback only, and a named.conf change is a reload, not a restart.
      strcontains(one([for f in local.bind9_files.dns02 : f.content if f.path == "/etc/bind9-container/named.conf"]), "statistics-channels {\n    inet 127.0.0.1 port 8053 allow { 127.0.0.1; };\n};") &&
      strcontains(nonsensitive(module.bind9["dns01"].script), "put '/etc/bind9-container/named.conf' '0644' '0:0' reload bind9\n") &&
      strcontains(one([for f in local.bind9_files.dns01 : f.content if f.path == "/etc/containers/systemd/bind9.container"]), "\nExecReload=/usr/local/sbin/bind9-reload\n") &&
      strcontains(file("${path.module}/templates/bind9-reload.sh"), "podman kill --signal HUP bind9")
    )
    error_message = "bind_exporter on both DNS VMs on their telemetry address :9119, reading BIND's loopback statistics channel; named.conf changes reload BIND."
  }
}

run "dns_bind_exporter_disabled" {
  command = plan
  variables { dns_bind_exporter = null }
  assert {
    condition     = length(terraform_data.dns_bind_exporter) == 0
    error_message = "dns_bind_exporter = null installs nothing."
  }
}

# BIND's files: the key 0640 root:bind (gid 53), seed zones only on the primary and only once (the live zones
# take RFC 2136 updates), and the zones checked before anything is installed.
run "bind9_deploy" {
  command = plan
  assert {
    condition = (
      strcontains(nonsensitive(module.bind9["dns01"].script), "put '/etc/bind9-container/tsig.key' '0640' '0:53' reload bind9\n") &&
      strcontains(nonsensitive(module.bind9["dns01"].script), "put '/var/lib/bind9-container/primary/lylat.space.zone' '0640' '53:53' once \n") &&
      strcontains(nonsensitive(module.bind9["dns01"].script), "named-checkzone -v \"$stage/var/lib/bind9-container/primary:/zones:ro\"") &&
      !strcontains(nonsensitive(module.bind9["dns02"].script), "/var/lib/bind9-container/primary/lylat.space.zone") &&
      strcontains(nonsensitive(module.bind9["dns02"].script), "install -d -m '0750' -o '53' -g '53' '/var/lib/bind9-container/secondary'")
    )
    error_message = "BIND: key 0640 0:53, seed zones once on the primary only, zone dirs owned by bind (53)."
  }
}

# A VM with two gateway NICs: its generated <vm> record falls back to the management address. (Service files
# take one() of vm_gateway_addresses instead, so a service VM like that fails the plan.)
run "two_gateway_nics_record_falls_back_to_mgmt" {
  command = plan
  variables {
    vms = merge(var.vms, { twogw01 = merge(var.vms.bao01, {
      owner              = "workloads"
      role               = null
      ha                 = null
      vm_id              = 9901
      management_address = "10.20.99.1/16"
      network_devices = [
        { bridge = "vmbr4000", vlan_id = 1201, ipv4_address = "10.52.99.201/16", ipv4_gateway = "10.52.0.1" },
        { bridge = "vmbr4000", vlan_id = 1501, ipv4_address = "10.55.99.201/16", ipv4_gateway = "10.55.0.1" },
      ]
    }) })
  }
  assert {
    condition = (
      length(local.vm_gateway_addresses.twogw01) == 2 &&
      local.vm_service_address.twogw01 == null &&
      dns_a_record_set.records["twogw01|A"].addresses == toset(["10.20.99.1"])
    )
    error_message = "A VM with two gateway NICs gets its management address as <vm> record."
  }
}

run "static_dhcp_reservation" {
  command = plan
  variables {
    static_dhcp = { arwing = { mac = "9c:29:76:f2:a5:e4", ip = "10.10.10.10" } }
  }
  assert {
    condition = alltrue([
      for name in ["dhcp01", "dhcp02"] :
      contains(module.dhcp[name].commands, "set service dhcp-server shared-network-name l2vni9010 subnet 10.10.0.0/16 static-mapping arwing ip-address '10.10.10.10'")
    ]) && local.generated_dns_hosts["arwing"].A == "10.10.10.10"
    error_message = "A static_dhcp entry is reserved on both DHCP servers and gets its A record."
  }
}
