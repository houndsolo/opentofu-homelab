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
  description = "Key of client.k8s (RBD pool haypool). null = no ceph-csi-rbd."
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
