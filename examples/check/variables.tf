# Declarations that don't live in inventory/schema/: the DNS record variables (services-config) and
# every secret variable (declared in the roots). Copies of the roots' types, so the examples are
# checked against them; keep them in step when a root's declaration changes.

variable "dns_hosts" { # roots/services-config/variables.tf
  type = map(map(string))
  validation {
    condition = alltrue(flatten([
      for owner, records in var.dns_hosts : [
        for type, data in records :
        can(regex("^(@|[A-Za-z0-9_*][A-Za-z0-9_.*-]*)$", owner)) &&
        contains(["A", "AAAA", "CNAME", "TXT", "MX", "NS", "PTR", "SRV"], type) &&
        !(owner == "@" && type == "NS") &&
        (type != "MX" || can(regex("^[0-9]+\\s+[^\\s]+\\.$", data))) &&
        (type != "SRV" || can(regex("^[0-9]+\\s+[0-9]+\\s+[0-9]+\\s+[^\\s]+\\.$", data)))
      ]
    ]))
    error_message = "dns_hosts: relative owners, supported uppercase types, MX/SRV field syntax."
  }
}
variable "dns_records" { # roots/services-config/variables.tf
  type = list(object({
    name = string
    type = string
    data = string
    ttl  = optional(number, 300)
  }))
  validation {
    condition = alltrue([
      for r in var.dns_records : contains(["A", "AAAA", "CNAME", "TXT", "MX", "NS", "PTR", "SRV"], r.type) && !(r.name == "@" && r.type == "NS")
    ])
    error_message = "dns_records: supported types; apex NS is bootstrap-owned."
  }
}

# inventory/provider-config/
variable "pve_api_token" { type = string }
variable "greatfox_api_token" { type = string }
variable "vyos_api_key" { type = string }
variable "routeros_username" { type = string }
variable "routeros_password" { type = string }

# inventory/schema/state-encryption.tf (not linked here: it switches on state encryption)
variable "state_passphrase" {
  type = string
  validation {
    condition     = length(var.state_passphrase) >= 32
    error_message = "state_passphrase must be at least 32 characters."
  }
}

# roots/certs, roots/talos-addons
variable "cloudflare" {
  type = map(object({
    account_id = string
    api_token  = string
  }))
}

# roots/monitoring-config
variable "grafana_admin_password" { type = string }
variable "pve_exporter_token" {
  type = object({
    user       = string
    token_name = string
    value      = string
  })
}
variable "snmp_v3_auths" {
  type = map(object({
    username       = string
    security_level = optional(string, "authPriv")
    auth_protocol  = optional(string, "SHA")
    password       = string
    priv_protocol  = optional(string, "AES")
    priv_password  = string
  }))
}
variable "loki_s3" {
  type = object({
    bucket     = string
    access_key = string
    secret_key = string
  })
}
variable "mimir_s3" {
  type = object({
    bucket     = string
    access_key = string
    secret_key = string
  })
}
variable "app_db_passwords" { type = map(string) }
variable "k8s_metrics" { type = object({ token = string, ca = string }) }

# roots/services-config
variable "arr_cephfs_key" { type = string }
variable "dns_tsig_secret" {
  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9+/]{43}=$", var.dns_tsig_secret))
    error_message = "dns_tsig_secret is a base64-encoded 32-byte key."
  }
}

# roots/talos-addons
variable "k8s_ceph_key" { type = string }
variable "k8s_cephfs_key" { type = string }
variable "k8s_s3" {
  type = object({
    access_key = string
    secret_key = string
  })
}
variable "cnpg_s3" {
  type = object({
    access_key = string
    secret_key = string
  })
}
variable "netbox_cephfs_key" { type = string }
variable "forgejo_cephfs_key" { type = string }
variable "nextcloud_cephfs_key" { type = string }
variable "k8s_app_secrets" { type = map(string) }
