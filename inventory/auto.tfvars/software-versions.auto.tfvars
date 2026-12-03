# Every pinned software version the OpenTofu roots deploy: container images. Change a version
# here, plan the roots named in the section, apply. Schema: inventory/schema/software-versions.tf.
#
# Not covered here: dark-triage (lylat-k8s, roots/talos/manifests/dark-triage); Hermes Agent, uv and herdr
# on hermes01 (commit + sha256 pins in services-config var.hermes, hermes.tf); the PVE nodes' Alloy (a
# .deb pinned by ALLOY_VERSION + ALLOY_SHA256 in roots/monitoring-config/log-senders/pve-alloy-install.sh, run by
# hand: keep it in step with containers.alloy); the OpenTofu providers (inventory/versions/).

# Container images: key = { image, version[, digest] }. version is the tag; digest (sha256:...) pins the exact image
# when the tag moves (BIND's "9.20" is the only tag ISC publishes). Plan services-config and monitoring-config:
# every VM running that container gets the new image on apply.
containers = {
  # Prometheus stack (monitoring-config)
  prometheus        = { image = "docker.io/prom/prometheus", version = "v3.16.0" }
  alertmanager      = { image = "docker.io/prom/alertmanager", version = "v0.35.0" }
  blackbox_exporter = { image = "docker.io/prom/blackbox-exporter", version = "v0.29.1" }
  snmp_exporter     = { image = "docker.io/prom/snmp-exporter", version = "v0.31.0" }
  json_exporter     = { image = "docker.io/prometheuscommunity/json-exporter", version = "v0.8.0" } # SupportXMR API (xmr.tf)
  pve_exporter      = { image = "docker.io/prompve/prometheus-pve-exporter", version = "3.11.0" }
  telegraf          = { image = "docker.io/library/telegraf", version = "1.40.3" }

  # Grafana, metrics and logs (monitoring-config)
  grafana = { image = "docker.io/grafana/grafana", version = "13.3.1" }
  mimir   = { image = "docker.io/grafana/mimir", version = "3.2.5" } # classic architecture (no Kafka)
  loki    = { image = "docker.io/grafana/loki", version = "3.7.10" }
  haproxy = { image = "docker.io/library/haproxy", version = "3.2.26" } # LTS branch

  # On every VM (both roots)
  node_exporter = { image = "docker.io/prom/node-exporter", version = "v1.12.1" }
  alloy         = { image = "docker.io/grafana/alloy", version = "v1.22.0" } # PVE nodes: pve-alloy-install.sh (.deb)

  # Services (services-config)
  bind9 = { # BIND 9.20.30 (named -v); ISC moves the 9.20 tag, the digest pins this build
    image   = "docker.io/internetsystemsconsortium/bind9"
    version = "9.20"
    digest  = "sha256:66092edb53c081fa11b1fa8219e99065b0f497cb38f568ba789702a4c10e2590"
  }
  bind_exporter  = { image = "docker.io/prometheuscommunity/bind-exporter", version = "v0.8.0" }
  nginx          = { image = "docker.io/library/nginx", version = "1.30.6" } # nginx stable
  nginx_exporter = { image = "docker.io/nginx/nginx-prometheus-exporter", version = "1.5.3" }
  # netbox, nextcloud, forgejo, continuwuity, ntfy, drawio: lylat-k8s (roots/talos/manifests), tags copied there by hand.
  drawio       = { image = "docker.io/jgraph/drawio", version = "32.7.4" }
  netbox       = { image = "docker.io/netboxcommunity/netbox", version = "v4.7.5-5.1.2" }
  nextcloud    = { image = "docker.io/library/nextcloud", version = "35.0.3-fpm" }           # php-fpm variant (Debian trixie, PHP 8.5); one major at a time
  forgejo      = { image = "codeberg.org/forgejo/forgejo", version = "17.0.2-rootless" }     # rootless image (uid 1000)
  sonarr       = { image = "lscr.io/linuxserver/sonarr", version = "4.0.20.3014-ls5" }       # arr.tf (arr01)
  radarr       = { image = "lscr.io/linuxserver/radarr", version = "7.0.3.10918-ls328" }     # arr.tf
  prowlarr     = { image = "lscr.io/linuxserver/prowlarr", version = "2.7.0.5723-ls168" }    # arr.tf
  bazarr       = { image = "lscr.io/linuxserver/bazarr", version = "v1.6.2-ls372" }          # arr.tf
  jellyfin     = { image = "docker.io/jellyfin/jellyfin", version = "12.4.20261026-211555" } # arr.tf
  seerr        = { image = "docker.io/seerr/seerr", version = "v3.5.2" }                     # arr.tf (Jellyseerr's successor)
  flaresolverr = { image = "ghcr.io/flaresolverr/flaresolverr", version = "v3.5.2" }         # arr.tf (pod-internal Cloudflare solver for Prowlarr)
  openbao      = { image = "quay.io/openbao/openbao", version = "2.7.2" }                    # openbao.tf (bao01-03)
  continuwuity = { image = "ghcr.io/continuwuity/continuwuity", version = "v26.9.4" }        # Matrix homeserver
  ntfy         = { image = "docker.io/binwiederhier/ntfy", version = "v2.38.2" }             # UnifiedPush for the Matrix apps
}
