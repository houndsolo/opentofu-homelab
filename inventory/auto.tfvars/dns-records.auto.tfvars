# Hand-made records for lylat.space: only what the inventory doesn't know. services-config generates
# the rest (roots/services-config/dns-records.tf):
#   <vm>         every service/workload VM's service address (the NIC with the default gateway)
#   <vm>.mgmt    every VM's management address (also <node>.mgmt, leaf-<id>.mgmt, spine-<id>.mgmt)
#   <vip>        every keepalived VIP in vips.auto.tfvars, all named <service>-vip (grafana-vip, logs-vip,
#                loki-vip, wlc-telemetry-vip, monitoring-vip, mimir-vip, proxy-vip, dns-vip)
#   <web UI>     CNAME to proxy-vip.lylat.space for every reverse proxy host and alias (services-config
#                var.proxy.hosts: grafana, bao, the arr apps)
#   <node>, leaf-<id>, spine-<id>, and the DNS servers' own records
# A name here that is also generated fails the dns_hosts_not_generated check.
dns_hosts = {
  # greatfox = { A = "10.20.7.20", AAAA = "fd69:20::20" }
  # www      = { CNAME = "greatfox.lylat.space." }
  # "@"      = { MX = "10 mail.lylat.space.", TXT = "example text" }
  # "_dns._udp" = { SRV = "0 5 53 dns01.lylat.space." }
  haygi       = { A = "10.12.0.10" }
  v100        = { A = "10.12.0.10" }
  ai-v100     = { A = "10.12.0.10" }
  rx3080      = { A = "10.12.0.11" }
  ai-rx3080   = { A = "10.12.0.11" }
  rx6800xt    = { A = "10.12.0.12" }
  ai-6800xt   = { A = "10.12.0.12" }
  ai-rx6800xt = { A = "10.12.0.12" }
  fw-wan      = { A = "10.20.10.255" }
  torrent     = { A = "10.8.7.7" }
  automation0 = { A = "10.20.250.255" }
  nixos       = { A = "10.20.250.255" }
  arch        = { A = "10.9.9.69" }

  # Talos Kubernetes cluster lylat-k8s (roots/talos). The nodes' own k8s-cp0N / k8s-w0N(.mgmt) records are generated.
  # k8s-api: the Talos layer-2 VIP on the control planes' mgmt NIC (talos.endpoint_vip, not a keepalived VIP).
  # gateway: the cluster's HTTPS entry (Cilium Gateway + cert-manager wildcard, manifests/edge). hello, hubble and
  # homepage, drawio are HTTPRoutes on it (https, http redirects). whoami stays on its own LB IP (plain http, shows the
  # client IP; behind the Gateway it would see Envoy).
  k8s-api  = { A = "10.20.100.10" }
  gateway  = { A = "10.101.0.20" }
  postgres = { A = "10.101.0.40" } # CNPG pg-lb (roots/talos/manifests/db): Grafana on graf01/02 (monitoring-config)
  hello    = { CNAME = "gateway.lylat.space." }
  hubble   = { CNAME = "gateway.lylat.space." }
  homepage = { CNAME = "gateway.lylat.space." } # the page is roots/talos/manifests/homepage/site/index.html
  whoami   = { A = "10.101.0.12" }
  drawio   = { CNAME = "gateway.lylat.space." } # roots/talos/manifests/drawio
  n8n      = { CNAME = "gateway.lylat.space." } # roots/talos/manifests/n8n
  searxng  = { CNAME = "gateway.lylat.space." } # roots/talos/manifests/searxng
  cfgbk    = { CNAME = "gateway.lylat.space." } # roots/talos/manifests/cfgbk
  # Moved off the VMs 2026-11-29: HTTPRoutes on the Gateway (manifests/edge values routes).
  dark-triage = { CNAME = "gateway.lylat.space." }
  triage      = { CNAME = "gateway.lylat.space." }
  nextcloud   = { CNAME = "gateway.lylat.space." }
  ntfy        = { CNAME = "gateway.lylat.space." }
  matrix      = { CNAME = "gateway.lylat.space." }
  git         = { CNAME = "gateway.lylat.space." }
  netbox      = { CNAME = "gateway.lylat.space." }

  # Cisco C9800-CL WLCs (hand-managed, not in the VM inventory). <wlc> = Vlan5 (10.5.x),
  # <wlc>.mgmt = GigabitEthernet1 out-of-band management.
  wlc01        = { A = "10.5.1.1" }
  "wlc01.mgmt" = { A = "10.20.1.1" }
  wlc02        = { A = "10.5.1.2" }
  "wlc02.mgmt" = { A = "10.20.1.2" }

  # Proxmox Backup Server (bare metal, hand-managed): web UI https://pbs.lylat.space through the proxy
  # (services-config proxy.tf, 10.5.8.1:8007 on VLAN 5); ssh/API by address or pbs.mgmt = eth0 untagged VLAN 20.
  "pbs.mgmt" = { A = "10.20.8.1" }

  # Backend UIs on the monitoring network (vmbr100): Prometheus :9090,
  # Alertmanager :9093. The unsuffixed names stay on mon01.
  prometheus         = { A = "10.5.11.30" }
  alertmanager       = { A = "10.5.11.30" }
  prometheus-mon02   = { A = "10.5.11.31" }
  alertmanager-mon02 = { A = "10.5.11.31" }
}

# Use this list for multiple records with the same owner/type or custom TTLs.
dns_records = [
  # { name = "app", type = "A", data = "10.8.10.1", ttl = 60 },
  # { name = "app", type = "A", data = "10.8.10.2", ttl = 60 },
  # { name = "@", type = "TXT", data = "another text value" },
]
