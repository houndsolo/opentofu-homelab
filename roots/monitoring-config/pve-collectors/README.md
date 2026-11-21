# PVE-node collectors (installed by hand, not by OpenTofu)

OpenTofu doesn't manage files on the Proxmox nodes (same as [log-senders](../log-senders/README.md)), so these are
copied and installed with a script. Prometheus reads their output through the node's own node_exporter (Debian
`prometheus-node-exporter`, job `node`, role `proxmox`), textfile directory `/var/lib/prometheus/node-exporter/`.

## rgw-bucket-stats: per-bucket Ceph RGW usage

[`rgw-bucket-stats.py`](rgw-bucket-stats.py) runs `radosgw-admin bucket stats` (plus `user info` per bucket owner,
for user quotas) every 5 minutes ([`rgw-bucket-stats.timer`](rgw-bucket-stats.timer)) and writes
`ceph_rgw_buckets.prom` atomically:

| Metric | Labels | |
|---|---|---|
| `ceph_rgw_bucket_size_bytes` | bucket, owner | logical size (all usage categories) |
| `ceph_rgw_bucket_size_actual_bytes` | bucket, owner | allocated size, what quotas count (before replication) |
| `ceph_rgw_bucket_objects` | bucket, owner | objects |
| `ceph_rgw_bucket_shards` | bucket, owner | bucket index shards |
| `ceph_rgw_bucket_quota_max_size_bytes` / `_max_objects` | bucket, owner | only when the bucket quota is enabled with that limit |
| `ceph_rgw_user_quota_max_size_bytes` / `_max_objects` | owner | only when the user quota is enabled with that limit |
| `ceph_rgw_bucket_stats_success`, `_last_run_timestamp_seconds`, `_last_success_timestamp_seconds`, `_duration_seconds` | | the collector itself |

A failed run writes only the collector metrics (success 0, previous success time), so no stale bucket values.
Installed on the three RGW nodes (macbeth, titania, venom) for redundancy; each reports the same buckets with its
own `host`, so the dashboard and alerts use `max by (bucket, owner)`. Any lylat cluster node would work (all have
`radosgw-admin` and the admin keyring in `/etc/pve/priv`). A run takes ~1.5 s.

Dashboard: **Storage -> Ceph RGW buckets** (`dashboards/rgw.py`). Alerts (module `rgw.tf`, thresholds in
`rgw_bucket_alerts`): `CephRGWBucketStatsStale` (no successful collection on any node for 30 min),
`CephRGWBucketFastGrowth` (10 GiB in 1 h), `CephRGWBucketGrowth24h` (100 GiB in 24 h), `CephRGWBucketNearQuota` /
`CephRGWUserNearQuota` (85 %), `CephRGWBucketQuotaFullSoon` (24 h trend reaches the size quota within 7 days).

Install or update (idempotent; runs one collection and fails if it fails):

```sh
cd roots/monitoring-config/pve-collectors
for ip in 10.20.7.12 10.20.7.13 10.20.7.17; do   # macbeth titania venom
  scp rgw-bucket-stats.py rgw-bucket-stats.service rgw-bucket-stats.timer rgw-install.sh root@$ip:/root/ &&
  ssh -n root@$ip bash /root/rgw-install.sh
done
```

Check: `ssh root@10.20.7.12 'systemctl list-timers rgw-bucket-stats.timer; cat /var/lib/prometheus/node-exporter/ceph_rgw_buckets.prom'`.
Remove: `systemctl disable --now rgw-bucket-stats.timer; rm /etc/systemd/system/rgw-bucket-stats.{service,timer} /usr/local/sbin/rgw-bucket-stats /var/lib/prometheus/node-exporter/ceph_rgw_buckets.prom`.

Tests (no Ceph needed): `python3 -I roots/monitoring-config/pve-collectors/test_rgw_bucket_stats.py`.

## zfs-pool-stats: ZFS pool and disk health

node_exporter's zfs collector only has ARC/kstat counters and a bare pool state.
[`zfs-pool-stats.py`](zfs-pool-stats.py) runs `zpool status -j` and `zpool get -j all`
every minute ([`zfs-pool-stats.timer`](zfs-pool-stats.timer)) and writes `zfs_pools.prom` atomically (needs OpenZFS
>= 2.3 for `-j`; PVE 9 ships 2.4). A run takes ~30 ms.

| Metric | Labels | |
|---|---|---|
| `zfs_pool_info` | pool, state, layout, status | value 1; `status` = first line of zpool status's message |
| `zfs_pool_state` / `zfs_vdev_state` | pool (, vdev) | 0 ONLINE, 1 DEGRADED, 2 FAULTED, 3 OFFLINE, 4 UNAVAIL, 5 REMOVED, 6 SUSPENDED, 9 other |
| `zfs_pool_size_bytes`, `_allocated_bytes`, `_free_bytes`, `_freeing_bytes`, `_leaked_bytes` | pool | raw (incl. parity) |
| `zfs_pool_capacity_ratio`, `_fragmentation_ratio`, `_dedup_ratio` | pool | CAP / FRAG as 0-1 |
| `zfs_pool_data_errors`, `zfs_pool_features_disabled` | pool | permanent errors; features `zpool upgrade` would enable |
| `zfs_pool_scan_info` (function, state), `_scan_active`, `_scan_paused`, `_scan_start/end_timestamp_seconds`, `_scan_to_examine/examined/issued/repaired_bytes`, `_scan_errors`, `_scan_progress_ratio`, `zfs_pool_last_scrub_end_timestamp_seconds` | pool | last or running scrub/resilver |
| `zfs_vdev_info` | pool, vdev, type, parent, class, state, device, disk, devid | value 1; `device` = kernel disk (`sdg`, `nvme0n1`) for `node_disk_*`/nvme.prom, `disk` = `/dev/<device>` for smartmon.prom |
| `zfs_vdev_read_errors`, `_write_errors`, `_checksum_errors`, `_slow_ios` | pool, vdev | since import / `zpool clear` |
| `zfs_vdev_size_bytes`, `_allocated_bytes` | pool, vdev | top-level vdevs |
| `zfs_pool_stats_success`, `_last_run_timestamp_seconds`, `_last_success_timestamp_seconds`, `_duration_seconds` | | the collector itself |

Pool-level only on purpose: dataset names, mountpoints and NFS export paths are private, so the collector
doesn't read `zfs list`/`exportfs`, and the `node` scrape job drops node_exporter's per-dataset series
(`node_zfs_zpool_dataset_*`, child-dataset `node_filesystem_*`; `modules/services/monitoring/main.tf`).

A failed run writes only the collector metrics (success 0, previous success time). Installed on the nodes with a
pool: macbeth (`sauria`, raidz1, NFS server) and titania (`pbkup`, 2-disk stripe). Dashboard:
**Storage -> ZFS pools** (`dashboards/zfs.py`). No alert rules yet.

Install or update (idempotent; runs one collection and fails if it fails):

```sh
cd roots/monitoring-config/pve-collectors
for ip in 10.20.7.12 10.20.7.13; do   # macbeth titania
  scp zfs-pool-stats.py zfs-pool-stats.service zfs-pool-stats.timer zfs-install.sh root@$ip:/root/ &&
  ssh -n root@$ip bash /root/zfs-install.sh
done
```

Check: `ssh root@10.20.7.12 'systemctl list-timers zfs-pool-stats.timer; cat /var/lib/prometheus/node-exporter/zfs_pools.prom'`.
Remove: `systemctl disable --now zfs-pool-stats.timer; rm /etc/systemd/system/zfs-pool-stats.{service,timer} /usr/local/sbin/zfs-pool-stats /var/lib/prometheus/node-exporter/zfs_pools.prom`.

Tests (no ZFS needed; fixtures in `testdata/zfs/` are real macbeth `zpool` output):
`python3 -I roots/monitoring-config/pve-collectors/test_zfs_pool_stats.py`.
