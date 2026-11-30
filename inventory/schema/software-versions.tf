variable "containers" {
  description = <<-EOT
    Every container image the roots deploy: key => { image, version }. version is a tag ("v1.21.3") or a digest
    ("sha256:..."). Change a version and plan the roots that link this file (services-config, monitoring-config):
    every VM running that container gets the new image.
  EOT
  type = map(object({
    image   = string
    version = string
    digest  = optional(string) # sha256:..., pins the exact image when the tag moves: image:version@digest
  }))

  validation {
    condition = alltrue([
      for c in values(var.containers) :
      can(regex("^[a-z0-9][a-z0-9._/-]*$", c.image)) && !strcontains(c.image, ":") &&
      can(regex("^([A-Za-z0-9_][A-Za-z0-9._-]{0,127}|sha256:[0-9a-f]{64})$", c.version)) &&
      (c.digest == null || can(regex("^sha256:[0-9a-f]{64}$", coalesce(c.digest, "x"))))
    ])
    error_message = "containers: image is a repository without a tag (e.g. docker.io/grafana/alloy), version a tag or sha256:<digest>, digest sha256:<64 hex>."
  }
}

locals {
  # key => full reference ("repo:tag", "repo:tag@sha256:..." or "repo@sha256:...") as the templates use it.
  container_images = {
    for k, c in var.containers :
    k => "${c.image}${startswith(c.version, "sha256:") ? "@" : ":"}${c.version}${c.digest == null ? "" : "@${c.digest}"}"
  }
}
