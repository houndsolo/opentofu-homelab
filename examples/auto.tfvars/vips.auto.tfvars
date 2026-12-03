# keepalived VIPs, keyed by DNS name (<service>-vip). services-config publishes the A/PTR records;
# the services' own VIP settings are checked against this list.
vips = {
  dns-vip = {
    address     = "10.8.53.53/16"           # IPv4 with prefix length, unique
    vrid        = 53                        # 1..255; also the VMAC's last byte, so one VRID belongs to one role
    role        = "dns"                     # the role of the VMs holding it
    description = "DNS resolver (dns01/02)" # optional
  }
  proxy-vip = {
    address     = "10.2.11.107/16"
    vrid        = 107
    role        = "proxy"
    description = "nginx reverse proxy (proxy01/02)"
  }
}
