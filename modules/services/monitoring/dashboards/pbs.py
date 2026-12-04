"""Proxmox Backup Server dashboard (Storage/pbs.json), built by custom.py (imported there).

The bare-metal pbs (10.20.8.1, datastore "backup" on ZFS pool "backup"). Data:
- PBS REST API through json-exporter on mon01/02 (modules/services/monitoring/pbs.tf, job "pbs", token
  monitoring@pbs!prometheus, Audit only): pbs_group_* (per guest), pbs_snapshot_* (name = the vzdump notes, i.e.
  the guest name), pbs_datastore_*, pbs_gc_*, pbs_prune_job_*, pbs_verify_job_*, pbs_task_* (finished tasks; one
  series per task, label upid), pbs_node_*. Scraped every 1-5 min: read with last_over_time(...[10m]).
- node_exporter on pbs (ansible/pbs.yml; job node, host="pbs", role pbs) + zfs-pool-stats (pve-collectors):
  NICs (backups arrive on bond0.22, VLAN 22), disks, zfs_pool_*, the proxmox-backup-* units.
What vzdump does on the PVE side (job schedules) is in the vault's backup notes; the PVE-side Proxmox dashboards
show the nodes.
"""
from custom import (BLUE, MERGE, Board, bargauge, dashboard, gauge, mapping, organize, override, q, stat, steps,
                    table, timeseries)
from theme import ERROR, OK, WARN_HIGH
from zfs import STATE_MAP, STATE_STEPS, STORAGE_LINK

L = "[10m]"
DS = 'datastore="backup"'
NODE = 'job="node", host="pbs"'
AGE = steps((OK, None), (WARN_HIGH, 26 * 3600), (ERROR, 8 * 86400))   # daily jobs / weekly jobs
JOB_AGE = steps((OK, None), (WARN_HIGH, 2 * 86400), (ERROR, 8 * 86400))
UP_MAP = mapping(**{"0": ("DOWN", "red"), "1": ("OK", "green")})
UP_STEPS = steps((ERROR, None), (OK, 1))
STATE = mapping(**{"1": ("OK", "green"), "0": ("FAILED", "red")})
NO_NODE = "Needs node_exporter on pbs (ansible/pbs.yml)"


def last(metric, sel=""):
    return f"last_over_time({metric}{{{sel}}}{L})"


def job_state(metric):
    """1 = the job's last run was OK, 0 = anything else; no value before the first run."""
    ok = last(metric, DS + ', state="OK"')
    bad = last(metric, DS + ', state!~"OK|"')
    return f"(count({ok}) * 0 + 1) or (count({bad}) * 0)"


# Finished tasks of the last 24 h: one row per task (upid).
TASK_RECENT = f"(time() - {last('pbs_task_end_timestamp_seconds')} < 86400)"
TASK_DURATION = (f"({last('pbs_task_end_timestamp_seconds')} - on (upid) group_left "
                 f"{last('pbs_task_start_timestamp_seconds')}) and on (upid) {TASK_RECENT}")
FAILED = 'status!~"OK|WARNINGS.*"'


def pbs():
    b = Board()

    b.row("Overview")
    b.add(stat("PBS API", [q('max(up{job="pbs"})', instant=True)], mappings=UP_MAP, thresholds=UP_STEPS,
               desc="json-exporter on mon01/02 reaching pbs' API (https://10.20.8.1:8007). DOWN = pbs off or the "
                    "token gone (alert PbsApiDown)."), 3, 4)
    b.add(gauge("Datastore used", [q(f"max({last('pbs_datastore_used_bytes', DS)}) / max({last('pbs_datastore_total_bytes', DS)})", instant=True)],
                unit="percentunit", min_=0, max_=1, decimals=1,
                thresholds=steps((OK, None), (WARN_HIGH, 0.8), (ERROR, 0.9)),
                desc="Datastore 'backup' (ZFS pool 'backup', striped mirrors). Alert PbsDatastoreAlmostFull > 85 %."), 3, 4)
    b.add(stat("Used / size", [q(f"max({last('pbs_datastore_used_bytes', DS)})", "used", instant=True),
                               q(f"max({last('pbs_datastore_total_bytes', DS)})", "size", instant=True)],
               unit="bytes", decimals=1, thresholds=BLUE, color_mode="value", text_mode="value_and_name"), 4, 4)
    b.add(stat("Deduplication", [q(f"max({last('pbs_datastore_index_data_bytes', DS)}) / max({last('pbs_datastore_disk_bytes', DS)})", instant=True)],
               unit="x", decimals=1, thresholds=BLUE, color_mode="value",
               desc="What all snapshots reference / the unique chunks on disk, as counted by the last garbage "
                    "collection. Every daily snapshot is a full image, but only changed chunks are stored."), 3, 4)
    b.add(stat("Full in", [q(f"max({last('pbs_datastore_estimated_full_timestamp_seconds', DS)}) - time()", instant=True)],
               unit="dtdurations", thresholds=steps((ERROR, None), (WARN_HIGH, 30 * 86400), (OK, 90 * 86400)),
               color_mode="value", desc="PBS' own estimate from the datastore's growth."), 3, 4)
    b.add(stat("Guests backed up in 26 h",
               [q(f"count(time() - {last('pbs_group_last_backup_timestamp_seconds')} < 26 * 3600) or vector(0)", "fresh", instant=True),
                q(f"count({last('pbs_group_last_backup_timestamp_seconds')})", "guests", instant=True)],
               thresholds=BLUE, color_mode="value", text_mode="value_and_name",
               desc="Backup groups (one per guest) with a snapshot from the last 26 h, of all groups on the "
                    "datastore. Weekly-job guests only count on Sundays."), 4, 4)
    b.add(stat("Failed tasks (24 h)", [q(f"count({last('pbs_task_end_timestamp_seconds', FAILED)} and on (upid) {TASK_RECENT}) or vector(0)", instant=True)],
               thresholds=steps((OK, None), (ERROR, 1)), color_mode="background",
               desc="PBS tasks that ended with an error (backups, GC, prune, verify, sync); warnings don't count. "
                    "Alert PbsTaskFailed. vzdump failures that never reached PBS (storage unreachable) only show "
                    "on the PVE side."), 4, 4)

    b.add(stat("Pool", [q('max(zfs_pool_state{job="node", host="pbs"})', instant=True)], mappings=STATE_MAP,
               thresholds=STATE_STEPS, no_value="Needs zfs-pool-stats on pbs (pve-collectors)",
               desc="ZFS pool 'backup' health (zfs-pool-stats). Details: Storage/zfs-pools, host pbs."), 3, 4)
    b.add(stat("Garbage collection", [q(job_state("pbs_gc_last_run_end_timestamp_seconds"), instant=True)],
               mappings=STATE, thresholds=steps((ERROR, None), (OK, 1)), no_value="never ran",
               desc="Last GC run (daily 03:00): removes chunks no snapshot references any more. Alert PbsGcFailed."), 3, 4)
    b.add(stat("Last GC", [q(f"time() - max({last('pbs_gc_last_run_end_timestamp_seconds', DS)})", instant=True)],
               unit="dtdurations", thresholds=JOB_AGE, color_mode="value"), 3, 4)
    b.add(stat("Prune", [q(job_state("pbs_prune_job_last_run_end_timestamp_seconds"), instant=True)],
               mappings=STATE, thresholds=steps((ERROR, None), (OK, 1)), no_value="never ran",
               desc="Prune job prune-backup (daily): keep last 3, daily 7, weekly 4, monthly 6. Alert PbsPruneFailed."), 3, 4)
    b.add(stat("Verify", [q(job_state("pbs_verify_job_last_run_end_timestamp_seconds"), instant=True)],
               mappings=STATE, thresholds=steps((ERROR, None), (OK, 1)), no_value="not run yet",
               desc="Verify job verify-backup (Saturdays 04:00): reads every new snapshot's chunks back and checks "
                    "their checksums. Alert PbsVerifyFailed."), 4, 4)
    b.add(stat("Next verify", [q(f"max({last('pbs_verify_job_next_run_timestamp_seconds', DS)}) - time()", instant=True)],
               unit="dtdurations", thresholds=BLUE, color_mode="value"), 4, 4)
    b.add(stat("Uptime", [q(f"max({last('pbs_node_uptime_seconds')})", instant=True)], unit="dtdurations",
               thresholds=BLUE, color_mode="value"), 4, 4)

    b.row("Guests")
    b.add(table("Backups per guest", [
        q(f"max by (backup_type, backup_id) (time() - {last('pbs_group_last_backup_timestamp_seconds')})", table=True),
        q(f"max by (backup_type, backup_id) ({last('pbs_group_snapshots')})", table=True),
        q(f"max by (backup_type, backup_id, name) ({last('pbs_snapshot_size_bytes')})", table=True),
    ], sort="Last backup", desc_sort=True, transformations=[MERGE, organize(exclude=["Time"], rename={
        "backup_type": "Type", "backup_id": "ID", "name": "Name", "Value #A": "Last backup",
        "Value #B": "Snapshots", "Value #C": "Disk size"},
        order=["Name", "Type", "ID", "Last backup", "Snapshots", "Disk size"])],
        overrides=[override("Last backup", {"unit": "dtdurations", "thresholds": AGE,
                                            "custom.cellOptions": {"type": "color-background"}}),
                   override("Disk size", {"unit": "bytes", "decimals": 1})],
        desc="One row per backup group on the datastore. Last backup: age of the newest snapshot (orange > 26 h "
             "= a daily guest missed a night; weekly-job guests are normally 1-7 days; red > 8 days, alert "
             "PbsGuestBackupStale). Disk size: the guest's logical disk size as backed up (not what it takes on "
             "the datastore: chunks are deduplicated). Guests that were deleted keep their group until pruned."),
          14, 14)
    b.add(bargauge("Time since the last backup", [
        q(f"max by (name) (time() - {last('pbs_group_last_backup_timestamp_seconds')} * on (backup_type, backup_id) "
          f"group_left (name) (max by (backup_type, backup_id, name) ({last('pbs_snapshot_size_bytes')}) * 0 + 1))",
          "{{name}}", instant=True)],
        unit="dtdurations", min_=0, max_=8 * 86400, thresholds=AGE, bar_height=14,
        desc="Same ages as the table, by guest name."), 10, 14)

    b.row("Tasks")
    b.add(table("Finished tasks, last 24 h", [
        q(TASK_DURATION, table=True),
        q(f"{last('pbs_task_end_timestamp_seconds')} * 1000 and on (upid) {TASK_RECENT}", table=True),
    ], sort="Ended", desc_sort=True, transformations=[MERGE, organize(
        exclude=["Time", "upid", "host", "instance", "job", "pbs", "__name__"],
        rename={"type": "Type", "id": "What", "status": "Status", "Value #A": "Duration", "Value #B": "Ended"},
        order=["Ended", "Type", "What", "Status", "Duration"])],
        overrides=[override("Duration", {"unit": "dtdurations"}), override("Ended", {"unit": "dateTimeAsLocal"}),
                   override("Status", {"custom.cellOptions": {"type": "color-text"},
                                       "mappings": [{"type": "regex", "options": {"pattern": "^OK$", "result": {"color": OK, "index": 0}}},
                                                    {"type": "regex", "options": {"pattern": "^WARNINGS.*", "result": {"color": WARN_HIGH, "index": 1}}},
                                                    {"type": "regex", "options": {"pattern": ".*", "result": {"color": ERROR, "index": 2}}}]})],
        no_value="No finished tasks in the last 24 h",
        desc="PBS' own task list (newest 300): backup = one guest's vzdump upload (What = type/vmid), "
             "garbage_collection, prunejob, verificationjob, ... Running tasks appear once they end."), 14, 12)
    b.add(timeseries("Backup tasks finished",
                     [q(f"count by (type) ({last('pbs_task_end_timestamp_seconds')} > time() - 3600)", "{{type}}")],
                     draw="bars", fill=60, stack=True, calcs=("sum", "max"),
                     no_value="No tasks in range",
                     desc="Tasks that ended in the hour before each point (rolling)."), 10, 12)

    b.row("Datastore")
    b.add(timeseries("Datastore usage", [
        q(f"max({last('pbs_datastore_used_bytes', DS)})", "used"),
        q(f"max({last('pbs_datastore_total_bytes', DS)})", "size")],
        unit="bytes", fill=10, overrides=[override("size", {"custom.lineStyle": {"fill": "dash", "dash": [10, 10]}, "custom.fillOpacity": 0})]), 8, 8)
    b.add(timeseries("Referenced vs stored", [
        q(f"max({last('pbs_datastore_index_data_bytes', DS)})", "referenced by snapshots"),
        q(f"max({last('pbs_datastore_disk_bytes', DS)})", "unique chunks on disk")],
        unit="bytes", fill=10,
        desc="Updated by each garbage collection (daily): the gap is what deduplication saves."), 8, 8)
    b.add(timeseries("Garbage collection", [
        q(f"max({last('pbs_datastore_removed_bytes', DS)})", "removed"),
        q(f"max({last('pbs_datastore_pending_bytes', DS)})", "pending (removable next GC)"),
        q(f"max({last('pbs_gc_duration_seconds', DS)})", "duration")],
        unit="bytes", fill=0, overrides=[override("duration", {"unit": "s", "custom.axisPlacement": "right"})],
        desc="The last GC's result, as reported by PBS (steps once a day)."), 8, 8)

    b.row("Host")
    b.add(timeseries("Backup traffic in", [
        q(f'sum by (device) (rate(node_network_receive_bytes_total{{{NODE}, device=~"bond0\\\\..*|eth0\\\\..*|eth0"}}[$__rate_interval])) * 8', "{{device}}")],
        unit="bps", fill=10, no_value=NO_NODE,
        desc="bond0.22 (VLAN 22, 2x 10G to the switches) carries the vzdump uploads from the PVE nodes; eth0 is mgmt, "
             "eth0.5 the UI/API."), 8, 8)
    b.add(timeseries("Disk writes", [
        q(f'sum by (device) (rate(node_disk_written_bytes_total{{{NODE}, device=~"sd.*|nvme.*"}}[$__rate_interval]))', "{{device}}")],
        unit="Bps", fill=10, stack=True, no_value=NO_NODE,
        desc="Pool member disks (sd*) and the system NVMe."), 8, 8)
    b.add(timeseries("CPU and IO wait", [
        q(f"max({last('pbs_node_cpu')})", "cpu"), q(f"max({last('pbs_node_iowait')})", "io wait")],
        unit="percentunit", min_=0, fill=10,
        desc="From PBS' own node status (Ryzen 7 1700, 16 threads). Chunk compression and checksums are CPU-bound; "
             "io wait means the pool is the bottleneck."), 8, 8)
    b.add(timeseries("Memory", [
        q(f"max({last('pbs_node_memory_used_bytes')})", "used"),
        q(f"max({last('pbs_node_memory_total_bytes')})", "total"),
        q(f'max(node_zfs_arc_size{{{NODE}}})', "ZFS ARC")],
        unit="bytes", fill=0), 8, 7)
    b.add(table("PBS services", [
        q(f'max by (name) (node_systemd_unit_state{{{NODE}, name=~"proxmox-backup(-proxy)?\\\\.service", state="active"}})', table=True)],
        transformations=[organize(exclude=["Time"], rename={"name": "Unit", "Value": "Active"})],
        mappings=[{"type": "value", "options": {"1": {"text": "active", "color": OK, "index": 0},
                                                "0": {"text": "NOT active", "color": ERROR, "index": 1}}}],
        overrides=[override("Active", {"custom.cellOptions": {"type": "color-text"}})], no_value=NO_NODE,
        desc="proxmox-backup = the API daemon, proxmox-backup-proxy = the UI/API proxy the PVE nodes upload to."), 8, 7)
    b.add(timeseries("Root disk", [
        q(f"max({last('pbs_node_root_used_bytes')}) / max({last('pbs_node_root_total_bytes')})", "root used")],
        unit="percentunit", min_=0, max_=1, fill=10), 8, 7)

    return dashboard("pbs", "Proxmox Backup Server",
                     "Bare-metal pbs: per-guest backups, tasks, datastore and dedup, GC/prune/verify, host.",
                     b, tags=["storage", "pbs", "backup"], time_from="now-24h",
                     extra_links=[STORAGE_LINK])


DASHBOARDS = {"Storage/pbs.json": pbs}
