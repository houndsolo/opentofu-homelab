# Every secret variable the roots read, with placeholder values. Tracked by git: never put real
# values here. Real values live in inventory/auto.tfvars.secret/<name>.secret.auto.tfvars (git-ignored,
# mode 600), one file per section below, each linked into the roots named in its header
# (inventory/README.md#secrets). This file is also the format of the single central file that
# tooling/with-secrets reads. Optional variables are marked; leaving them out (null) turns that
# feature off.

# proxmox.secret.auto.tfvars -> every Proxmox root, monitoring-config, talos.
# API tokens as USER@REALM!TOKENID=SECRET. Every Proxmox root needs both (one shared provider file).
pve_api_token      = "tofu@pve!infra=00000000-0000-0000-0000-000000000000" # the cluster
greatfox_api_token = "tofu@pve!infra=00000000-0000-0000-0000-000000000000" # the standalone host

# vyos.secret.auto.tfvars -> fabric-leaves, services-config. Optional: null = env VYOS_API_KEY.
vyos_api_key = "vyos-api-key-placeholder"

# routeros.secret.auto.tfvars -> fabric-spines.
routeros_password = "routeros-password-placeholder"
routeros_username = "admin" # optional, default "admin"

# state.secret.auto.tfvars -> certs, services-config, talos, talos-addons (encrypted state).
# At least 32 characters (openssl rand -base64 33). Without it that state can't be read: keep a copy.
state_passphrase = "placeholder-passphrase-at-least-32-characters-long"

# cloudflare.secret.auto.tfvars -> certs, talos-addons. Zone => account and an API token with
# Zone:DNS:Edit on that zone (Let's Encrypt DNS-01). Optional in talos-addons (null = no HTTPS).
cloudflare = {
  "lylat.space" = { # keys with a dot need quotes
    account_id = "00000000000000000000000000000000"
    api_token  = "cloudflare-api-token-placeholder"
  }
}

# monitoring.secret.auto.tfvars -> monitoring-config. All optional.
grafana_admin_password = "grafana-admin-placeholder" # null = generated (output grafana_admin_password)
pve_exporter_token = {                               # read-only PVE token; null = no pve-exporter
  user       = "prometheus@pve"
  token_name = "exporter"
  value      = "00000000-0000-0000-0000-000000000000"
}
snmp_v3_auths = { # name => credentials, referenced by snmp_targets
  switches = {
    username      = "snmp-user"
    password      = "snmp-auth-placeholder"
    priv_password = "snmp-priv-placeholder"
    # security_level = "authPriv", auth_protocol = "SHA", priv_protocol = "AES"
  }
}

# logging.secret.auto.tfvars / metrics.secret.auto.tfvars -> monitoring-config. Ceph RGW users for
# Loki and Mimir. Required when there are logging / metrics VMs.
loki_s3  = { bucket = "loki", access_key = "RGW-ACCESS-KEY", secret_key = "rgw-secret-key-placeholder" }
mimir_s3 = { bucket = "mimir", access_key = "RGW-ACCESS-KEY", secret_key = "rgw-secret-key-placeholder" }

# app-db.secret.auto.tfvars -> monitoring-config, talos-addons. Database role => password.
# monitoring-config reads "grafana"; talos-addons creates every role (null there = no CNPG cluster).
app_db_passwords = {
  grafana = "db-password-placeholder"
  netbox  = "db-password-placeholder"
}

# k8s-metrics.secret.auto.tfvars.json -> monitoring-config. Written by talos-addons (don't edit by
# hand): the scrape token and cluster CA for lylat-k8s. Optional: null = no Kubernetes scrape jobs.
k8s_metrics = {
  token = "kubernetes-token-placeholder"
  ca    = "-----BEGIN CERTIFICATE-----placeholder-----END CERTIFICATE-----"
}

# arr.secret.auto.tfvars -> services-config. Optional: null = the arr stack isn't deployed.
arr_cephfs_key = "AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==" # CephFS key of client.arr

# k8s.secret.auto.tfvars -> talos-addons. All optional (null = that add-on is left out).
k8s_ceph_key   = "AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==" # client.k8s, ceph-csi RBD
k8s_cephfs_key = "AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==" # client.k8s-cephfs, ceph-csi CephFS
k8s_s3         = { access_key = "RGW-ACCESS-KEY", secret_key = "rgw-secret-key-placeholder" }

# cnpg.secret.auto.tfvars -> talos-addons. RGW user for the Postgres backups; null = no CNPG cluster.
cnpg_s3 = { access_key = "RGW-ACCESS-KEY", secret_key = "rgw-secret-key-placeholder" }

# netbox / forgejo / nextcloud.secret.auto.tfvars -> talos-addons. CephFS keys of the apps' static
# volumes; null = no volume.
netbox_cephfs_key    = "AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="
forgejo_cephfs_key   = "AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="
nextcloud_cephfs_key = "AQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=="

# k8s-apps.secret.auto.tfvars.json -> talos-addons. The apps' own secrets; null = no app Secrets.
k8s_app_secrets = {
  netbox_secret_key         = "placeholder"
  netbox_token_pepper       = "placeholder"
  forgejo_secret_key        = "placeholder"
  forgejo_internal_token    = "placeholder"
  forgejo_lfs_jwt_secret    = "placeholder"
  forgejo_oauth2_jwt_secret = "placeholder"
}

# Not in a linked file, optional: services-config's TSIG key for DNS updates (base64 of 32 bytes,
# openssl rand -base64 32). null = generated once and kept in that root's state.
dns_tsig_secret = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
