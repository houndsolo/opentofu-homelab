variable "kubeconfig_path" {
  description = "Cluster-admin kubeconfig: `tofu -chdir=roots/talos output -raw kubeconfig > ~/.kube/lylat-k8s` (chmod 600)."
  type        = string
  default     = "~/.kube/lylat-k8s"
}

variable "versions" {
  description = "Helm chart versions (checked 2026-11-27; snapshot_controller, cert_manager 2026-11-28)."
  type = object({
    ceph_csi       = optional(string, "3.18.2")
    metrics_server = optional(string, "3.14.0") # app v0.9.0
    # piraeus.io/helm-charts, app v8.7.1 (external-snapshotter); matches ceph-csi's csi-snapshotter v8.6.0 (v1 API)
    snapshot_controller = optional(string, "5.4.1")
    cert_manager        = optional(string, "v1.21.3") # charts.jetstack.io (2026-11-28)
    cnpg                = optional(string, "0.29.2")  # cloudnative-pg.github.io/charts, operator 1.30.2 (2026-11-29)
    barman_cloud        = optional(string, "0.9.0")   # plugin-barman-cloud, app v0.16.0 (2026-11-29)
    # prometheus-community.github.io/helm-charts (2026-11-30)
    node_exporter      = optional(string, "6.0.0")  # prometheus-node-exporter, app 1.13.1
    kube_state_metrics = optional(string, "9.1.0")  # app 2.20.0
    alloy              = optional(string, "1.16.0") # grafana.github.io/helm-charts, app v1.22.0 (as the VMs)
    # 2026-12-05: helm.elastic.co eck-operator (ECK 3.5.0; Elasticsearch itself: manifests/search values.yaml)
    eck_operator = optional(string, "3.5.0")
    es_exporter  = optional(string, "8.3.0") # prometheus-elasticsearch-exporter, app v1.11.0
  })
  default = {}
}

variable "storage_example" {
  description = "Apply manifests/ceph-csi/example-pvc.yaml (a 1 GiB RBD PVC + Deployment). Needs k8s_ceph_key."
  type        = bool
  default     = true
}

# k8s.secret.auto.tfvars (git-ignored, linked from inventory/auto.tfvars.secret/), like the other roots' Ceph keys.
variable "k8s_ceph_key" {
  description = "Key of client.k8s (RBD pool lylat-k8s). null = no ceph-csi-rbd."
  type        = string
  default     = null
  sensitive   = true
}

variable "k8s_cephfs_key" {
  description = "Key of client.k8s-cephfs (CephFS subvolume group csi). null = no ceph-csi-cephfs (the default)."
  type        = string
  default     = null
  sensitive   = true
}

variable "k8s_s3" {
  description = "RGW user for the S3 example (radosgw-admin user create --uid=k8s-apps). null = no S3 example."
  type = object({
    access_key = string
    secret_key = string
  })
  default   = null
  sensitive = true
}

check "storage_example_needs_rbd" {
  assert {
    condition     = !var.storage_example || local.rbd_enabled
    error_message = "storage_example needs ceph-csi-rbd (k8s_ceph_key), or its PVC stays Pending."
  }
}

# cloudflare.secret.auto.tfvars (git-ignored, linked from inventory/auto.tfvars.secret/): the same token as roots/certs.
variable "cloudflare" {
  description = "Cloudflare API access per zone; api_token needs Zone:DNS:Edit on lylat.space. null = no cert-manager / Gateway (no HTTPS)."
  type = map(object({
    account_id = string
    api_token  = string
  }))
  default   = null
  sensitive = true
}

variable "acme_issuer" {
  description = "ClusterIssuer for the sites' wildcard certificate: letsencrypt (production) or letsencrypt-staging."
  type        = string
  default     = "letsencrypt"
  validation {
    condition     = contains(["letsencrypt", "letsencrypt-staging"], var.acme_issuer)
    error_message = "acme_issuer is letsencrypt or letsencrypt-staging."
  }
}

# --- CloudNativePG (manifests/db) and the apps moved off the VMs (2026-11-29) ---------------------------------------
# app-db.secret.auto.tfvars (git-ignored, shared with services-config / monitoring-config): role => password.
variable "app_db_passwords" {
  description = "App database passwords by role (triage, triage_grafana, netbox, nextcloud, forgejo, ...). null = no CNPG cluster."
  type        = map(string)
  default     = null
  sensitive   = true
}

# cnpg.secret.auto.tfvars (git-ignored): RGW user cnpg-backup, for the Barman Cloud backups of the pg cluster.
variable "cnpg_s3" {
  description = "RGW S3 keys of user cnpg-backup. null = no CNPG cluster."
  type = object({
    access_key = string
    secret_key = string
  })
  default   = null
  sensitive = true
}

# The apps' own Ceph clients (caps limited to their CephFS path), from their services-config secret tfvars. Each set
# key mounts that path into the app's pods as a static ceph-csi-cephfs volume.
variable "netbox_cephfs_key" {
  description = "Key of client.netbox (CephFS /netbox). null = no static volume."
  type        = string
  default     = null
  sensitive   = true
}

variable "forgejo_cephfs_key" {
  description = "Key of client.forgejo (CephFS /forgejo). null = no static volume."
  type        = string
  default     = null
  sensitive   = true
}

variable "nextcloud_cephfs_key" {
  description = "Key of client.nextcloud (CephFS /nextcloud). null = no static volume."
  type        = string
  default     = null
  sensitive   = true
}

# apps.auto.tfvars (tracked): which moved apps run. Every other one keeps replicas 0 (and its CronJobs suspended), so
# it can't touch the shared CephFS paths or start on an empty database before its cutover.
variable "apps_live" {
  description = "Moved apps (namespace names) that run: dark-triage, netbox, forgejo, matrix, nextcloud."
  type        = set(string)
  default     = []
  validation {
    condition     = alltrue([for a in var.apps_live : contains(["dark-triage", "netbox", "forgejo", "matrix", "nextcloud"], a)])
    error_message = "apps_live entries are dark-triage, netbox, forgejo, matrix or nextcloud."
  }
}

# k8s-apps.secret.auto.tfvars.json (git-ignored): values that lived only in services-config's state (random_password /
# random_bytes), copied once so the apps keep them: NetBox SECRET_KEY + token pepper, Forgejo secret key, internal
# token and JWT secrets. Changing them logs everyone out / breaks API tokens / 2FA.
variable "k8s_app_secrets" {
  description = "netbox_secret_key, netbox_token_pepper, forgejo_secret_key, forgejo_internal_token, forgejo_lfs_jwt_secret, forgejo_oauth2_jwt_secret. null = no app Secrets."
  type        = map(string)
  default     = null
  sensitive   = true
}
