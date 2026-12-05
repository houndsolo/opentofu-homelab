# talos-addons

Add-ons on the running Talos cluster built by [talos](../talos/README.md). Separate root: the providers here need
the cluster's API server at plan time.

| What | How | Source |
| --- | --- | --- |
| LoadBalancer pool + BGP to the leaves | `kubernetes_manifest` | `../talos/manifests/cilium/{lb-ipam,bgp}.yaml` |
| ceph-csi RBD (StorageClass `ceph-rbd`, default) | `helm_release` ceph-csi-rbd 3.18.2 | `manifests/ceph-csi/values-rbd.yaml` + `k8s_ceph_key` |
| ceph-csi CephFS (`cephfs`, RWX), optional | `helm_release` ceph-csi-cephfs | `values-cephfs.yaml` + `k8s_cephfs_key` |
| Example PVC + Deployment | `kubernetes_manifest` | `manifests/ceph-csi/example-pvc.yaml` |
| S3 example (RGW Service/EndpointSlice, rclone CronJob) | `kubernetes_manifest`, `kubernetes_secret_v1` | `manifests/rgw-example/` + `k8s_s3` |
| Sample app on `10.101.0.10` | `kubernetes_manifest` | `manifests/hello/hello.yaml` |
| metrics-server | `helm_release` 3.14.0 | `manifests/metrics-server/values.yaml` |
| Elasticsearch `lylat-es` (ns `search`, 3 nodes, in-cluster only) for Forgejo search + cfgbk; ECK operator (ns `elastic-system`), exporter | `helm_release` eck-operator, local chart `search`, prometheus-elasticsearch-exporter; users/CA/client Secrets in `search.tf` | `manifests/search/`, `manifests/eck/` |

```sh
tofu -chdir=roots/talos output -raw kubeconfig > ~/.kube/lylat-k8s && chmod 600 ~/.kube/lylat-k8s
tofu -chdir=roots/talos-addons init
tofu -chdir=roots/talos-addons plan     # needs the cluster up; CRDs come from the Cilium operator
tofu -chdir=roots/talos-addons apply
curl http://10.101.0.10/               # from the LAN, once the leaves have the bgp_listen change
```

Secrets (git-ignored `k8s.secret.auto.tfvars`, linked from `inventory/auto.tfvars.secret/`; state encrypted):

```hcl
k8s_ceph_key = "AQ..."                                   # ceph auth get-key client.k8s
k8s_s3       = { access_key = "...", secret_key = "..." } # radosgw-admin user info --uid=k8s-apps
# k8s_cephfs_key = "AQ..."                               # client.k8s-cephfs, only for CephFS
```

Unset = that part is skipped. The `manifests_match_inventory` check keeps the YAML's pool and ASNs equal to
`talos.auto.tfvars`. Tests: `tofu -chdir=roots/talos-addons test` (mocked providers).
