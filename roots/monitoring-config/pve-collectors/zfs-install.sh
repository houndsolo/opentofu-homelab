#!/bin/bash
# Run as root on a PVE node with a ZFS pool, from this folder's files:
#   scp zfs-pool-stats.py zfs-pool-stats.service zfs-pool-stats.timer zfs-install.sh root@<node>:/root/ &&
#   ssh root@<node> bash /root/zfs-install.sh
# Needs OpenZFS >= 2.3 (zpool/zfs -j) and Debian's prometheus-node-exporter (textfile dir
# /var/lib/prometheus/node-exporter).
set -euo pipefail
cd "$(dirname "$0")"
command -v zpool >/dev/null || { echo "zpool not found" >&2; exit 1; }
zpool status -j >/dev/null 2>&1 || { echo "zpool has no JSON output (needs OpenZFS >= 2.3)" >&2; exit 1; }
[ -d /var/lib/prometheus/node-exporter ] || { echo "no node_exporter textfile dir" >&2; exit 1; }
install -m 0755 zfs-pool-stats.py /usr/local/sbin/zfs-pool-stats
install -m 0644 zfs-pool-stats.service zfs-pool-stats.timer /etc/systemd/system/
systemctl daemon-reload
systemctl start zfs-pool-stats.service            # fails the install if a collection fails
systemctl enable --now zfs-pool-stats.timer
grep -c '^zfs_pool_state{' /var/lib/prometheus/node-exporter/zfs_pools.prom
rm -f zfs-pool-stats.py zfs-pool-stats.service zfs-pool-stats.timer zfs-install.sh
