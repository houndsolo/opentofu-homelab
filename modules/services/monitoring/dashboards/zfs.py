"""ZFS pools dashboard (Prometheus), built by custom.py (imported there).

Pool/vdev health comes from roots/monitoring-config/pve-collectors/zfs-pool-stats.py (a 1-minute systemd
timer on the PVE nodes with a pool, writing `zpool status/get -j` into node_exporter's textfile collector,
job "node"): zfs_pool_*, zfs_vdev_*. Everything else is node_exporter's own: ARC (node_zfs_arc_*),
member-disk I/O (node_disk_*, joined to vdevs by the collector's `device` label), pool fill history
(node_filesystem_*, fstype zfs, pool root dataset only), NFS server (node_nfsd_*), and SMART/NVMe health
(smartmon.prom / nvme.prom, joined by `disk` / `device`).

Pool-level only on purpose: dataset names, mountpoints and NFS export paths are private to the owner. The
collector doesn't export them and the "node" scrape job drops node_exporter's per-dataset series
(node_zfs_zpool_dataset_*, child-dataset node_filesystem_*; modules/services/monitoring/main.tf). Don't
add dataset panels back.
"""
from custom import (BLUE, MERGE, Board, bargauge, cell, dashboard, mapping, organize, override, q, query_var,
                    stat, state_timeline, steps, table, timeseries)

SEL = 'job="node", host=~"$host", pool=~"$pool"'
NO_COLLECTOR = "No data: zfs-pool-stats isn't installed on this node (roots/monitoring-config/pve-collectors)"

STATE_MAP = mapping(**{"0": ("ONLINE", "green"), "1": ("DEGRADED", "orange"), "2": ("FAULTED", "red"),
                       "3": ("OFFLINE", "orange"), "4": ("UNAVAIL", "red"), "5": ("REMOVED", "red"),
                       "6": ("SUSPENDED", "red"), "9": ("UNKNOWN", "purple")})
STATE_STEPS = steps(("green", None), ("orange", 1), ("red", 2))
# ZFS slows down noticeably above ~80 % full (allocation gets harder) and badly above ~90 %.
CAP = steps(("green", None), ("yellow", 0.7), ("orange", 0.8), ("red", 0.9))
FRAG = steps(("green", None), ("yellow", 0.3), ("orange", 0.5), ("red", 0.7))
SCRUB_AGE = steps(("green", None), ("orange", 35 * 86400), ("red", 60 * 86400))  # PVE scrubs monthly
COLLECT_AGE = steps(("green", None), ("orange", 180), ("red", 600))
ANY_BAD = steps(("green", None), ("red", 1))
ANY_WARN = steps(("green", None), ("orange", 1))
TEMP = steps(("green", None), ("orange", 50), ("red", 60))

# One row per member disk (drops the state label, which changes, so ranges don't split a disk in two).
DISKS = f'max by (host, pool, vdev, parent, device, disk, devid) (zfs_vdev_info{{{SEL}, type=~"disk|file"}})'
DISK_KEYS = 'max by (host, pool, vdev, device, disk) (zfs_vdev_info{' + SEL + ', type=~"disk|file"})'


def per_pool(metric, extra=""):
    return f"max by (host, pool) ({metric}{{{SEL}{extra}}})"


def per_vdev(metric):
    return f'max by (host, pool, vdev) ({metric}{{{SEL}}} and on (host, pool, vdev) {DISK_KEYS})'


def smart(metric):
    """A smartmon (SATA/SAS) attribute per member disk, keyed like per_vdev."""
    return (f'max by (host, pool, vdev) ({metric}{{job="node", host=~"$host"}} '
            f'* on (host, disk) group_left (pool, vdev) {DISK_KEYS})')


def nvme(metric):
    """An nvme.prom value per member disk, keyed like per_vdev (nvme.prom labels the disk as device)."""
    return (f'max by (host, pool, vdev) ({metric}{{job="node", host=~"$host"}} '
            f'* on (host, device) group_left (pool, vdev) {DISK_KEYS})')


def disk_rate(metric):
    """rate() of a node_disk_* counter for the pool's member disks, labelled pool/vdev."""
    return (f'sum by (host, pool, device) (rate({metric}{{job="node", host=~"$host"}}[$__rate_interval]) '
            f'* on (host, device) group_left (pool, vdev) {DISK_KEYS})')


# Every dashboard in the Storage folder (Ceph, RGW, this one) gets the category tag (theme.categorize).
STORAGE_LINK = {"type": "dashboards", "tags": ["lylat-storage"], "asDropdown": True, "title": "Storage dashboards",
                "includeVars": False, "keepTime": True, "icon": "external link", "targetBlank": False,
                "tooltip": "", "url": ""}

FS_SEL = 'job="node", host=~"$host", fstype="zfs", device=~"$pool", device!~".*/.*"'


def pools(b):
    b.row("Health")
    b.add(stat("Pool state", [q(per_pool("zfs_pool_state"), "{{host}} · {{pool}}", instant=True)],
               mappings=STATE_MAP, thresholds=STATE_STEPS, text_mode="value_and_name", no_value=NO_COLLECTOR,
               desc="zpool status health per pool. DEGRADED = redundancy lost (a device failed or is missing): "
                    "replace it before another one fails."), 6, 5)
    b.add(stat("Capacity used", [q(per_pool("zfs_pool_capacity_ratio"), "{{pool}}", instant=True)],
               unit="percentunit", decimals=0, thresholds=CAP, text_mode="value_and_name",
               desc="zpool list CAP. ZFS write performance drops above ~80 % full and badly above ~90 % "
                    "(free-space allocation gets slow, fragmentation rises). Keep it under 80 %."), 4, 5)
    b.add(stat("Free", [q(per_pool("zfs_pool_free_bytes"), "{{pool}}", instant=True)], unit="bytes",
               thresholds=BLUE, text_mode="value_and_name",
               desc="zpool list FREE: raw, including parity. Usable space for files is the datasets' AVAIL "
                    "(below), which is smaller on raidz."), 3, 5)
    b.add(stat("Fragmentation", [q(per_pool("zfs_pool_fragmentation_ratio"), "{{pool}}", instant=True)],
               unit="percentunit", decimals=0, thresholds=FRAG, text_mode="value_and_name",
               desc="Free-space fragmentation (zpool list FRAG), not file fragmentation."), 3, 5)
    b.add(stat("Errors", [
        q(f"sum({per_pool('zfs_pool_data_errors')}) or vector(0)", "data errors", instant=True),
        q(f"sum({per_vdev('zfs_vdev_read_errors')} + {per_vdev('zfs_vdev_write_errors')} + "
          f"{per_vdev('zfs_vdev_checksum_errors')}) or vector(0)", "device R/W/CK", instant=True),
        q(f"sum({per_vdev('zfs_vdev_slow_ios')}) or vector(0)", "slow I/Os", instant=True)],
        decimals=0, thresholds=ANY_BAD, text_mode="value_and_name",
        overrides=[override("slow I/Os", {"thresholds": ANY_WARN})],
        desc="Permanent data errors (files listed by `zpool status -v`), the vdevs' READ/WRITE/CKSUM counters "
             "and slow I/Os. The device counters are since import or the last `zpool clear`."), 4, 5)
    b.add(stat("Disk SMART", [
        q(f"(count({smart('smartmon_device_smart_healthy')} == 0) or vector(0)) + "
          f"(count({nvme('nvme_critical_warning')} > 0) or vector(0))", "failing", instant=True),
        q(f"sum({smart('smartmon_current_pending_sector_raw_value')}) or vector(0)", "pending", instant=True),
        q(f"sum({smart('smartmon_offline_uncorrectable_raw_value')}) or vector(0)", "uncorrectable", instant=True),
        q(f"sum({smart('smartmon_reallocated_sector_ct_raw_value')}) or vector(0)", "reallocated", instant=True)],
        decimals=0, thresholds=ANY_WARN, text_mode="value_and_name",
        overrides=[override("failing", {"thresholds": ANY_BAD})],
        desc="Member disks only. failing = SMART overall-health FAILED or an NVMe critical warning. Pending / "
             "offline-uncorrectable sectors are unreadable sectors the disk hasn't remapped yet: a scrub "
             "rewrites them from parity. A growing count means the disk is dying."), 4, 5)

    b.add(stat("Last scrub", [q(f"time() - {per_pool('zfs_pool_last_scrub_end_timestamp_seconds')}", "{{pool}}",
                                instant=True)],
               unit="s", thresholds=SCRUB_AGE, text_mode="value_and_name", no_value="No completed scrub",
               desc="Time since the last completed scrub. Proxmox's zfsutils cron scrubs every pool on the "
                    "second Sunday of the month."), 6, 4)
    b.add(stat("Scrub / resilver", [
        q(f'{per_pool("zfs_pool_scan_progress_ratio")} and on (host, pool) {per_pool("zfs_pool_scan_active")} == 1',
          "{{pool}}", instant=True)],
        unit="percentunit", decimals=1, thresholds=BLUE, text_mode="value_and_name", no_value="None running",
        desc="Progress of a running scrub or resilver. A resilver on SMR disks can take days."), 5, 4)
    b.add(stat("Devices", [
        q(f'count({per_vdev("zfs_vdev_state")}) or vector(0)', "disks", instant=True),
        q(f'count({per_vdev("zfs_vdev_state")} > 0) or vector(0)', "not online", instant=True)],
        decimals=0, text_mode="value_and_name", thresholds=BLUE,
        overrides=[override("not online", {"thresholds": ANY_BAD})]), 4, 4)
    b.add(stat("Upgradable features", [q(per_pool("zfs_pool_features_disabled"), "{{pool}}", instant=True)],
               decimals=0, thresholds=BLUE, text_mode="value_and_name",
               desc="Pool features this OpenZFS supports but the pool hasn't enabled (`zpool upgrade <pool>`). "
                    "Harmless; after upgrading, older ZFS versions can't import the pool."), 5, 4)
    b.add(stat("Collected", [
        q('time() - max(zfs_pool_stats_last_success_timestamp_seconds{job="node", host=~"$host"})', "ago",
          instant=True),
        q('count(zfs_pool_stats_success{job="node", host=~"$host"} == 1) or vector(0)', "nodes ok", instant=True)],
        text_mode="value_and_name", thresholds=COLLECT_AGE, no_value=NO_COLLECTOR,
        overrides=[override("ago", {"unit": "s"}),
                   override("nodes ok", {"decimals": 0, "thresholds": steps(("red", None), ("green", 1))})],
        desc="Age of the newest successful zfs-pool-stats run (timer: every minute)."), 4, 4)

    b.add(table("Pools", [
        q(f'max by (host, pool, layout) (zfs_pool_info{{{SEL}}})', table=True),
        q(per_pool("zfs_pool_state"), table=True),
        q(per_pool("zfs_pool_size_bytes"), table=True),
        q(per_pool("zfs_pool_allocated_bytes"), table=True),
        q(per_pool("zfs_pool_free_bytes"), table=True),
        q(per_pool("zfs_pool_capacity_ratio"), table=True),
        q(per_pool("zfs_pool_fragmentation_ratio"), table=True),
        q(per_pool("zfs_pool_dedup_ratio"), table=True),
        q(f"{per_pool('zfs_pool_last_scrub_end_timestamp_seconds')} * 1000", table=True),
        q(per_pool("zfs_pool_scan_repaired_bytes"), table=True),
        q(per_pool("zfs_pool_data_errors"), table=True),
    ], desc="Raw sizes include parity (a 4-disk raidz1 shows 4 disks' worth; ~3 are usable).",
        transformations=[MERGE, organize(exclude=["Time", "Value #A"], rename={
            "host": "Node", "pool": "Pool", "layout": "Layout", "Value #B": "State", "Value #C": "Size",
            "Value #D": "Allocated", "Value #E": "Free", "Value #F": "Used", "Value #G": "Fragmentation",
            "Value #H": "Dedup", "Value #I": "Last scrub", "Value #J": "Repaired", "Value #K": "Data errors"},
            order=["Node", "Pool", "Layout", "State", "Size", "Allocated", "Free", "Used", "Fragmentation", "Dedup",
                   "Last scrub", "Repaired", "Data errors"])],
        overrides=[override(n, {"unit": "bytes"}) for n in ("Size", "Allocated", "Free", "Repaired")]
        + [override("State", {"mappings": STATE_MAP, "thresholds": STATE_STEPS}), cell("State", "color-background"),
           override("Used", {"unit": "percentunit", "min": 0, "max": 1, "thresholds": CAP}),
           cell("Used", "gauge", mode="basic"),
           override("Fragmentation", {"unit": "percentunit", "decimals": 0, "thresholds": FRAG}),
           cell("Fragmentation", "color-text"),
           override("Dedup", {"unit": "x", "decimals": 2}),
           override("Last scrub", {"unit": "dateTimeFromNow"}),
           override("Data errors", {"decimals": 0, "thresholds": ANY_BAD}), cell("Data errors", "color-text")],
        sort="Pool"), 24, 5)

    b.row("Devices")
    b.add(table("Member disks", [
        q(DISKS, table=True),
        q(per_vdev("zfs_vdev_state"), table=True),
        q(per_vdev("zfs_vdev_read_errors"), table=True),
        q(per_vdev("zfs_vdev_write_errors"), table=True),
        q(per_vdev("zfs_vdev_checksum_errors"), table=True),
        q(per_vdev("zfs_vdev_slow_ios"), table=True),
        q(f"{smart('smartmon_device_smart_healthy')} or ({nvme('nvme_critical_warning')} == bool 0)", table=True),
        q(smart("smartmon_current_pending_sector_raw_value"), table=True),
        q(smart("smartmon_offline_uncorrectable_raw_value"), table=True),
        q(smart("smartmon_reallocated_sector_ct_raw_value"), table=True),
        q(smart("smartmon_udma_crc_error_count_raw_value"), table=True),
        q(nvme("nvme_media_errors_total"), table=True),
        q(nvme("nvme_percentage_used_ratio"), table=True),
        q(f'{smart("smartmon_temperature_celsius_raw_value")} or {nvme("nvme_temperature_celsius")}', table=True),
        q(f'{smart("smartmon_power_on_hours_raw_value")} or {nvme("nvme_power_on_hours_total")}', table=True),
    ], desc="One row per disk in the pool. R/W/CK = ZFS's own error counters (since import or `zpool clear`); the "
            "SMART columns come from smartmon.prom (SATA) or nvme.prom (NVMe), joined on the disk the vdev "
            "resolves to. Pending / uncorrectable > 0 = unreadable sectors: run a scrub (ZFS rewrites them from "
            "parity), then watch whether the count grows. CRC errors = cable/backplane, not the disk.",
        transformations=[MERGE, organize(exclude=["Time", "Value #A", "disk"], rename={
            "host": "Node", "pool": "Pool", "vdev": "Vdev", "parent": "In", "device": "Disk", "devid": "Model / serial",
            "Value #B": "State", "Value #C": "Read err", "Value #D": "Write err", "Value #E": "Cksum err",
            "Value #F": "Slow I/O", "Value #G": "SMART", "Value #H": "Pending", "Value #I": "Uncorrectable",
            "Value #J": "Reallocated", "Value #K": "CRC err", "Value #L": "NVMe media err", "Value #M": "NVMe wear",
            "Value #N": "Temp", "Value #O": "Power-on"},
            order=["Node", "Pool", "In", "Disk", "Model / serial", "Vdev", "State", "Read err", "Write err",
                   "Cksum err", "Slow I/O", "SMART", "Pending", "Uncorrectable", "Reallocated", "CRC err",
                   "NVMe media err", "NVMe wear", "Temp", "Power-on"])],
        overrides=[override("State", {"mappings": STATE_MAP, "thresholds": STATE_STEPS}), cell("State", "color-background"),
                   override("SMART", {"mappings": mapping(**{"0": ("FAILED", "red"), "1": ("PASSED", "green")}),
                                      "thresholds": steps(("red", None), ("green", 1))}),
                   cell("SMART", "color-background"),
                   override("Temp", {"unit": "celsius", "thresholds": TEMP}), cell("Temp", "color-text"),
                   override("Power-on", {"unit": "h"}),
                   override("NVMe wear", {"unit": "percentunit", "decimals": 0}),
                   override("Vdev", {"custom.hidden": True})]
        + [override(n, {"decimals": 0, "thresholds": ANY_BAD}) for n in
           ("Read err", "Write err", "Cksum err", "NVMe media err")]
        + [override(n, {"decimals": 0, "thresholds": ANY_WARN}) for n in
           ("Slow I/O", "Pending", "Uncorrectable", "Reallocated", "CRC err")]
        + [cell(n, "color-text") for n in ("Read err", "Write err", "Cksum err", "Slow I/O", "Pending",
                                           "Uncorrectable", "Reallocated", "CRC err", "NVMe media err")],
        sort="Disk"), 24, 7)
    b.add(timeseries("ZFS device errors", [
        q(f"{per_vdev('zfs_vdev_read_errors')}", "{{vdev}} read"),
        q(f"{per_vdev('zfs_vdev_write_errors')}", "{{vdev}} write"),
        q(f"{per_vdev('zfs_vdev_checksum_errors')}", "{{vdev}} cksum")],
        decimals=0, fill=0, line=2, step=True, calcs=("max", "lastNotNull"), placement="right",
        desc="ZFS's READ/WRITE/CKSUM counters per disk (reset by `zpool clear` or re-import)."), 12, 8)
    b.add(timeseries("SMART pending / uncorrectable sectors", [
        q(smart("smartmon_current_pending_sector_raw_value"), "{{vdev}} pending"),
        q(smart("smartmon_offline_uncorrectable_raw_value"), "{{vdev}} uncorrectable"),
        q(smart("smartmon_reallocated_sector_ct_raw_value"), "{{vdev}} reallocated")],
        decimals=0, fill=0, line=2, step=True, calcs=("min", "max", "lastNotNull"), placement="right",
        desc="smartmon (every 15 min). Flat = stable bad spots; rising = the disk is failing, replace it."), 12, 8)
    b.add(timeseries("Disk temperature", [
        q(f'{smart("smartmon_temperature_celsius_raw_value")} or {nvme("nvme_temperature_celsius")}', "{{vdev}}")],
        unit="celsius", fill=0, calcs=("min", "max", "lastNotNull"), placement="right", thresholds=TEMP), 12, 7)
    b.add(timeseries("Disk busy", [q(disk_rate("node_disk_io_time_seconds_total"), "{{pool}} · {{device}}")],
                     unit="percentunit", min_=0, max_=1, fill=10, calcs=("mean", "max"), placement="right",
                     desc="Share of time each member disk had I/O in flight. Pinned near 100 % on all disks = the "
                          "pool is disk-bound (scrub, resilver, big copies). One disk much busier than its peers "
                          "= that disk is slow (SMR rewrites, failing)."), 12, 7)

    b.row("Capacity")
    b.add(timeseries("Pool fill", [q(per_pool("zfs_pool_capacity_ratio"), "{{host}} · {{pool}}"),
                                   q('vector(0.8)', "80 % (slowdown)")],
                     unit="percentunit", min_=0, max_=1, fill=10, line=2, calcs=("min", "max", "lastNotNull"),
                     placement="right",
                     overrides=[override("80 % (slowdown)", {"custom.lineStyle": {"fill": "dash", "dash": [10, 10]},
                                                             "custom.fillOpacity": 0,
                                                             "color": {"mode": "fixed", "fixedColor": "orange"}})]),
          10, 8)
    b.add(timeseries("Growth per day (7 d trend)", [
        q(f'max by (host, device) (deriv(node_filesystem_avail_bytes{{{FS_SEL}}}[7d])) * -86400', "{{device}}")],
        unit="bytes", fill=0, line=2, calcs=("mean", "lastNotNull"), placement="right",
        desc="Linear trend of the pool's available space over the last 7 days, bytes per day (positive = filling)."),
          8, 8)
    b.add(stat("Full in", [
        q(f'max by (host, device) (node_filesystem_avail_bytes{{{FS_SEL}}}) / '
          f'(max by (host, device) (deriv(node_filesystem_avail_bytes{{{FS_SEL}}}[7d])) * -1 > 0)',
          "{{device}}", instant=True)],
        unit="s", decimals=0, text_mode="value_and_name", no_value="Not filling (7 d trend)",
        thresholds=steps(("red", None), ("orange", 30 * 86400), ("green", 180 * 86400)),
        desc="Available space / the 7-day shrink rate. Only shown while the pool is filling."), 6, 8)

    b.row("I/O")
    b.add(timeseries("Pool throughput (member disks)", [
        q(f'sum by (host, pool) ({disk_rate("node_disk_read_bytes_total")})', "{{pool}} read"),
        q(f'-sum by (host, pool) ({disk_rate("node_disk_written_bytes_total")})', "{{pool}} write")],
        unit="Bps", fill=20, calcs=("mean", "max"), placement="right",
        desc="Sum over the pool's disks (writes below zero). Includes parity and scrub/resilver traffic."), 12, 8)
    b.add(timeseries("IOPS (member disks)", [
        q(f'sum by (host, pool) ({disk_rate("node_disk_reads_completed_total")})', "{{pool}} read"),
        q(f'-sum by (host, pool) ({disk_rate("node_disk_writes_completed_total")})', "{{pool}} write")],
        unit="iops", fill=20, calcs=("mean", "max"), placement="right"), 12, 8)
    b.add(timeseries("Disk latency (avg per I/O)", [
        q(f'{disk_rate("node_disk_read_time_seconds_total")} / ({disk_rate("node_disk_reads_completed_total")} > 0)',
          "{{device}} read"),
        q(f'{disk_rate("node_disk_write_time_seconds_total")} / ({disk_rate("node_disk_writes_completed_total")} > 0)',
          "{{device}} write")],
        unit="s", fill=0, calcs=("mean", "max"), placement="right", no_value="No disk I/O in range",
        desc="Average time per completed I/O on each member disk. SMR disks (ST8000DM004) show long write "
             "stalls under sustained writes, when their CMR cache fills."), 24, 8)

    b.row("ARC (RAM cache)")
    arc = 'job="node", host=~"$host"'
    b.add(timeseries("ARC size", [
        q(f'node_zfs_arc_size{{{arc}}}', "{{host}} size"),
        q(f'node_zfs_arc_c{{{arc}}}', "{{host}} target"),
        q(f'node_zfs_arc_c_max{{{arc}}}', "{{host}} max")],
        unit="bytes", fill=10, calcs=("min", "max", "lastNotNull"), placement="right",
        desc="The ARC is ZFS's read cache in RAM (zfs_arc_max caps it). It shrinks when the node needs the memory."),
          8, 8)
    b.add(timeseries("ARC hit ratio", [
        q(f'rate(node_zfs_arc_hits{{{arc}}}[$__rate_interval]) / (rate(node_zfs_arc_hits{{{arc}}}[$__rate_interval]) '
          f'+ rate(node_zfs_arc_misses{{{arc}}}[$__rate_interval]) > 0)', "{{host}}")],
        unit="percentunit", min_=0, max_=1, fill=0, line=2, calcs=("mean", "min", "lastNotNull"), placement="right",
        desc="Share of reads served from RAM. Streaming big media files is mostly misses (read once): a low ratio "
             "on a media pool is normal."), 8, 8)
    b.add(timeseries("ARC MRU / MFU", [
        q(f'node_zfs_arc_mru_size{{{arc}}}', "{{host}} MRU (recent)"),
        q(f'node_zfs_arc_mfu_size{{{arc}}}', "{{host}} MFU (frequent)")],
        unit="bytes", stack=True, fill=30, calcs=("lastNotNull",), placement="right"), 8, 8)

    b.row("NFS share")
    # Only nodes whose nfsd has served RPCs (node_exporter has nfsd series on every node with the module).
    nfs = 'job="node", host=~"$host"'
    b.add(stat("NFS server", [
        q(f'sum by (host) (node_nfsd_connections_total{{{nfs}}} and on (host) (node_nfsd_server_rpcs_total{{{nfs}}} > 0))',
          "{{host}} connections", instant=True),
        q(f'sum by (host) (rate(node_nfsd_server_rpcs_total{{{nfs}}}[5m]) and on (host) '
          f'(node_nfsd_server_rpcs_total{{{nfs}}} > 0))', "{{host}} RPC/s", instant=True),
        q(f'sum by (host) (increase(node_nfsd_rpc_errors_total{{{nfs}}}[1h]) and on (host) '
          f'(node_nfsd_server_rpcs_total{{{nfs}}} > 0))', "{{host}} RPC errors 1 h", instant=True)],
        text_mode="value_and_name", thresholds=BLUE, decimals=1,
        overrides=[override(".*errors.*", {"thresholds": ANY_WARN, "decimals": 0}, regex=True),
                   override(".*connections.*", {"decimals": 0}, regex=True)],
        desc="node_nfsd_connections_total is the number of TCP connections accepted since nfsd started."), 24, 5)
    b.add(timeseries("NFS operations", [
        q(f'topk(8, sum by (host, method) (rate(node_nfsd_requests_total{{{nfs}}}[$__rate_interval])) '
          f'and on (host) (node_nfsd_server_rpcs_total{{{nfs}}} > 0))', "{{host}} {{method}}")],
        unit="reqps", fill=10, stack=True, calcs=("mean", "max"), placement="right",
        desc="Top NFS (v3/v4) operations per second."), 12, 8)
    b.add(timeseries("NFS disk traffic", [
        q(f'rate(node_nfsd_disk_bytes_read_total{{{nfs}}}[$__rate_interval]) and on (host) '
          f'(node_nfsd_server_rpcs_total{{{nfs}}} > 0)', "{{host}} read"),
        q(f'-rate(node_nfsd_disk_bytes_written_total{{{nfs}}}[$__rate_interval]) and on (host) '
          f'(node_nfsd_server_rpcs_total{{{nfs}}} > 0)', "{{host}} write")],
        unit="Bps", fill=20, calcs=("mean", "max"), placement="right",
        desc="Bytes nfsd read from / wrote to the exported filesystems for clients (writes below zero). Reads "
             "served from the client's page cache never reach the server."), 12, 8)

    b.row("Scrubs", collapsed=True)
    b.add(state_timeline("Scrub / resilver running", [
        q(f'max by (host, pool, function) (zfs_pool_scan_info{{{SEL}}} * on (host, pool) group_left '
          f'zfs_pool_scan_active{{{SEL}}})', "{{pool}} {{function}}")],
        mappings=mapping(**{"0": ("idle", "transparent"), "1": ("running", "blue")}),
        thresholds=steps(("transparent", None), ("blue", 1))), 12, 6)
    b.add(timeseries("Scan progress", [q(per_pool("zfs_pool_scan_progress_ratio"), "{{pool}}")],
                     unit="percentunit", min_=0, max_=1, fill=10, calcs=("lastNotNull",), placement="right"), 12, 6)

    b.row("Collector", collapsed=True)
    b.add(state_timeline("Collection result per node", [
        q('zfs_pool_stats_success{job="node", host=~"$host"}', "{{host}}")],
        mappings=mapping(**{"0": ("FAILED", "red"), "1": ("OK", "green")}),
        thresholds=steps(("red", None), ("green", 1))), 12, 6)
    b.add(timeseries("Collection duration", [q('zfs_pool_stats_duration_seconds{job="node", host=~"$host"}',
                                               "{{host}}")], unit="s", fill=10, calcs=("mean", "max")), 12, 6)


def build():
    b = Board()
    pools(b)
    host_var = query_var("host", "Node", 'label_values(zfs_pool_state{job="node"}, host)')
    pool_var = query_var("pool", "Pool", 'label_values(zfs_pool_state{job="node", host=~"$host"}, pool)')
    return dashboard("zfs-pools", "ZFS pools",
                     "ZFS pool, disk and NFS-server health on the Proxmox nodes (zfs-pool-stats via "
                     "node_exporter's textfile collector, plus node_exporter's ARC, disk and nfsd metrics).",
                     b, tags=["storage", "zfs"], variables=[host_var, pool_var], time_from="now-24h",
                     extra_links=[STORAGE_LINK])


DASHBOARDS = {"Storage/zfs-pools.json": build}
