# Every container image the roots deploy, pinned in one place. key = { image, version[, digest] }:
# version is a tag (or sha256:<digest>), digest pins a tag that moves. Bump one, plan
# services-config and monitoring-config: every VM running it gets the new image on apply.
# The roots look images up by key, so keep the keys the code uses (the live file lists them all).
containers = {
  prometheus    = { image = "docker.io/prom/prometheus", version = "v3.16.0" }
  grafana       = { image = "docker.io/grafana/grafana", version = "13.3.1" }
  node_exporter = { image = "docker.io/prom/node-exporter", version = "v1.12.1" }
  nginx         = { image = "docker.io/library/nginx", version = "1.30.6" }
  bind9 = {
    image   = "docker.io/internetsystemsconsortium/bind9"
    version = "9.20"                                                                    # ISC moves this tag ...
    digest  = "sha256:66092edb53c081fa11b1fa8219e99065b0f497cb38f568ba789702a4c10e2590" # ... the digest pins one build
  }
}
