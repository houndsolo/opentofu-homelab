#!/bin/bash
# Managed by ansible/pbs-ceph-backup.yml: edit the repo copy (ansible/files/pbs-ceph-backup.sh), not this file.
#
# Nightly copy of Ceph data that no vzdump covers into this PBS's datastore (namespace from config.env):
#   1. RGW buckets: rclone sync each bucket to a local mirror, then one PBS snapshot host/rgw (one .pxar per bucket).
#   2. CephFS dirs: back up the newest snap_schedule snapshot (<dir>/.snap/scheduled-*) of each dir as host/cephfs.
# Read-only on the Ceph side (client.pbs-backup has r caps, RGW user pbs-backup only Get/List via bucket policies).
# Exit 1 if any bucket or dir failed or a snapshot is older than MAX_SNAP_AGE_H; the rest is still backed up.
set -uo pipefail

CONF=/etc/pbs-ceph-backup
# shellcheck source=/dev/null
. "$CONF/config.env" # BUCKETS DIRS ENDPOINTS NS MIRROR CEPHFS_ROOT MAX_SNAP_AGE_H
# shellcheck source=/dev/null
. "$CONF/pbs.env" # PBS_REPOSITORY PBS_PASSWORD PBS_FINGERPRINT (token lylat-ceph@pbs!client)
export PBS_REPOSITORY PBS_PASSWORD PBS_FINGERPRINT

rc=0
fail() { echo "FAILED: $*" >&2; rc=1; }

pbs_backup() { # <backup-id> <archive specs...>
  local id=$1; shift
  proxmox-backup-client backup "$@" --ns "$NS" --backup-type host --backup-id "$id" \
    --change-detection-mode metadata --skip-lost-and-found true || fail "PBS backup host/$id"
}

# --- 1. RGW buckets -> mirror -> PBS -------------------------------------------------------------------------
archives=()
for b in $BUCKETS; do
  ok=0
  for ep in $ENDPOINTS; do # first RGW that answers
    echo "mirror $b from $ep"
    # errors + a one-line stats summary every 10 min and at the end (no per-file lines)
    if rclone --config "$CONF/rclone.conf" sync "rgw:$b" "$MIRROR/$b" --s3-endpoint "$ep" \
         --fast-list --use-server-modtime --transfers 8 --checkers 16 --contimeout 10s --retries 2 \
         --stats-one-line --stats 10m --stats-log-level NOTICE; then
      ok=1; break
    fi
  done
  if [ "$ok" = 1 ]; then archives+=("$b.pxar:$MIRROR/$b"); else fail "mirror of bucket $b (all endpoints)"; fi
done
[ ${#archives[@]} -gt 0 ] && pbs_backup rgw "${archives[@]}"

# --- 2. CephFS dirs (newest scheduled snapshot) -> PBS ---------------------------------------------------------
archives=()
now=$(date +%s)
for d in $DIRS; do
  snapdir="$CEPHFS_ROOT/$d/.snap"
  # Parent-dir snapshots show up as _<name>_<inode>; only this dir's own schedule counts.
  snap=$(ls -1 "$snapdir" 2>/dev/null | grep -E '^scheduled-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{2}_[0-9]{2}_[0-9]{2}' | sort | tail -1)
  if [ -z "$snap" ]; then fail "no scheduled snapshot in $snapdir"; continue; fi
  ts=$(sed -E 's/^scheduled-([0-9-]{10})-([0-9]{2})_([0-9]{2})_([0-9]{2}).*/\1 \2:\3:\4 UTC/' <<<"$snap")
  age_h=$(( (now - $(date -d "$ts" +%s)) / 3600 ))
  echo "$d: $snap (${age_h} h old)"
  [ "$age_h" -le "$MAX_SNAP_AGE_H" ] || fail "$d newest snapshot $snap is ${age_h} h old (backing it up anyway)"
  archives+=("$d.pxar:$snapdir/$snap")
done
[ ${#archives[@]} -gt 0 ] && pbs_backup cephfs "${archives[@]}"

[ "$rc" = 0 ] && echo "all done" || echo "finished with failures" >&2
exit "$rc"
