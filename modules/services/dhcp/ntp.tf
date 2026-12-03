locals {
  # Servers the VyOS image ships with: removed unless listed, so only ours are polled
  # (the defaults aren't reachable from the mgmt VRF; dhcp01/02 ran unsynchronised).
  vyos_default_ntp_servers = ["0.pool.ntp.org", "1.pool.ntp.org", "time1.vyos.net", "time2.vyos.net", "time3.vyos.net"]

  ntp_commands = var.ntp == null ? [] : concat(
    [for server in var.ntp.servers : "set service ntp server '${server}'"],
    [for server in setsubtract(local.vyos_default_ntp_servers, var.ntp.servers) : "delete service ntp server '${server}'"],
    var.ntp.vrf == null ? [] : ["set service ntp vrf '${var.ntp.vrf}'"],
  )
}
