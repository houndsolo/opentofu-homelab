# talos-addons

Everything that runs on the lylat-k8s cluster built by [talos](../talos/README.md). A separate root because the
kubernetes/helm providers need the cluster's API server at plan time ([why](../talos/README.md#why-two-roots)).
Manifests, Helm values and the two local charts are under `roots/talos/manifests/`; chart versions are
`versions` in `variables.tf`. State is encrypted (`state-encryption.tf`).

| What | How | Source (`roots/talos/manifests/`) | Needs |
| --- | --- | --- | --- |
| LoadBalancer pool `10.101.0.0/16` + BGP to the leaves | `kubernetes_manifest` | `cilium/{lb-ipam,bgp}.yaml` | |
| Apps: hello + whoami-local, homepage, drawio, searxng, valkey, n8n, dark-triage, netbox, forgejo, matrix (+ ntfy), nextcloud | `kubernetes_manifest`; ConfigMaps and Secrets built in `main.tf` | `<app>/<app>.yaml`, `<app>/files/`, `homepage/site/` | n8n and the moved apps: the database |
| ceph-csi RBD (StorageClass `ceph-rbd`, default) + snapshot-controller | `helm_release` | `ceph-csi/values-rbd.yaml`, `snapshot-controller/` | `k8s_ceph_key` |
| ceph-csi CephFS: the moved apps' static volumes; StorageClass `cephfs` optional | `helm_release` | `ceph-csi/values-cephfs.yaml` | `<app>_cephfs_key`; `k8s_cephfs_key` |
| HTTPS: cert-manager (wildcard `*.lylat.space`, DNS-01) + Cilium Gateway `lylat` on `10.101.0.20`, one HTTPRoute per site | `helm_release`, local chart | `cert-manager/`, `edge/` | `cloudflare` |
| PostgreSQL: CloudNativePG, Barman Cloud plugin, cluster `pg` | `helm_release`, local chart | `db/` | `app_db_passwords` + `cnpg_s3` |
| Monitoring sources for mon01/02 (`monitoring.tf`): node-exporter, kube-state-metrics (`10.101.0.30`), Alloy, a read-only scrape token | `helm_release` + RBAC | `monitoring/` | |
| metrics-server | `helm_release` | `metrics-server/` | |
| Examples: RBD PVC + Deployment, RGW/S3 rclone CronJob | `kubernetes_manifest` | `ceph-csi/example-pvc.yaml`, `rgw-example/` | `storage_example` + `k8s_ceph_key`; `k8s_s3` |

An optional part whose input is unset (null) is skipped.

```sh
tofu -chdir=roots/talos output -raw kubeconfig > ~/.kube/lylat-k8s && chmod 600 ~/.kube/lylat-k8s
tofu -chdir=roots/talos-addons init
tofu -chdir=roots/talos-addons plan     # needs the cluster up; CRDs come from the Cilium operator
tofu -chdir=roots/talos-addons apply
curl http://10.101.0.10/               # hello, from the LAN
```

## Inputs and secrets

Git-ignored files linked from `inventory/auto.tfvars.secret/`:

| Variable | What |
| --- | --- |
| `k8s_ceph_key`, `k8s_s3`, `k8s_cephfs_key` | `k8s.secret.auto.tfvars`: `client.k8s` (RBD pool `lylat-k8s`), RGW user `k8s-apps`, optional `client.k8s-cephfs` |
| `cloudflare` | `cloudflare.secret.auto.tfvars`, the same token as [certs](../certs/README.md) |
| `app_db_passwords` | `app-db.secret.auto.tfvars`: role => password, one Secret per role for CNPG |
| `cnpg_s3` | `cnpg.secret.auto.tfvars`: RGW user `cnpg-backup` for the database backups |
| `netbox_cephfs_key`, `forgejo_cephfs_key`, `nextcloud_cephfs_key` | the apps' own Ceph clients, limited to their CephFS path |
| `k8s_app_secrets` | `k8s-apps.secret.auto.tfvars.json`: NetBox and Forgejo keys carried over from the VMs (changing them logs everyone out) |
| `state_passphrase` | `state.secret.auto.tfvars` |

Generated here and kept in state: the Valkey password, n8n's secrets (owner login: `tofu -chdir=roots/talos-addons
output -raw n8n_owner_password`) and SearXNG's `secret_key`. The root also writes
`inventory/auto.tfvars.secret/k8s-metrics.secret.auto.tfvars.json` (scrape token + cluster CA) for monitoring-config.

`apps.auto.tfvars` (`apps_live`) lists the moved apps that run; any other moved app keeps replicas 0 and its
CronJobs suspended.

## Checks and tests

- `manifests_match_inventory`: the YAML's pool and ASNs equal `talos.cilium` in `talos.auto.tfvars`.
- `pg_roles_have_passwords`, `storage_example_needs_rbd`.
- `tofu -chdir=roots/talos-addons test` (mocked providers).
- Live smoke tests: `bash roots/talos-addons/smoke/batch1.sh [hubble|lb|resize|snapshot|all]`.

A new manifest file goes into `local.docs` in `main.tf`, into `roots/talos/manifests/kustomization.yaml` and into
the asserts in `tests/addons.tftest.hcl`.
