#!/usr/bin/python3 -I
"""ZFS pool and vdev health for node_exporter's textfile collector.

node_exporter's own zfs collector only has ARC/kstat counters and a pool state; this adds what
`zpool list/status` show: capacity, fragmentation, scrub/resilver progress and history, per-device
READ/WRITE/CKSUM errors, and the kernel disk behind each vdev (to join SMART and node_disk_* series).
Deliberately pool-level only: no dataset names, mountpoints or NFS export paths (the owner keeps those
private), so nothing below the pool name ever reaches Prometheus.
Writes /var/lib/prometheus/node-exporter/zfs_pools.prom atomically. Installed by zfs-install.sh
with a 1-minute systemd timer (README.md). Prometheus scrapes it with the node's node_exporter
(job "node", role "proxmox"), so every series also carries the node's host label.

    zfs-pool-stats.py [--out FILE] [--fixtures DIR]   (DIR: tests; status.json list.json devices.json)
Needs OpenZFS >= 2.3 (`-j` JSON output). Python standard library only (PVE's python3).
"""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time

OUT = "/var/lib/prometheus/node-exporter/zfs_pools.prom"
TIMEOUT = 60
# Numeric state for alerting/thresholds; the string is in the `state` label of the *_info series too.
STATES = {"ONLINE": 0, "DEGRADED": 1, "FAULTED": 2, "OFFLINE": 3, "UNAVAIL": 4, "REMOVED": 5, "SUSPENDED": 6}
UNKNOWN_STATE = 9

HELP = {
    "zfs_pool_info": "Pool facts (value 1): health, top-level layout, whether `zpool status` shows a status message.",
    "zfs_pool_state": "Pool health: 0 ONLINE, 1 DEGRADED, 2 FAULTED, 3 OFFLINE, 4 UNAVAIL, 5 REMOVED, 6 SUSPENDED, 9 other.",
    "zfs_pool_size_bytes": "Pool size (zpool list SIZE, raw, incl. parity).",
    "zfs_pool_allocated_bytes": "Allocated space (zpool list ALLOC, raw, incl. parity).",
    "zfs_pool_free_bytes": "Free space (zpool list FREE, raw, incl. parity).",
    "zfs_pool_capacity_ratio": "Allocated / size (zpool list CAP), 0-1.",
    "zfs_pool_fragmentation_ratio": "Free-space fragmentation (zpool list FRAG), 0-1.",
    "zfs_pool_dedup_ratio": "Deduplication ratio (zpool list DEDUP).",
    "zfs_pool_freeing_bytes": "Space still being freed asynchronously after destroys.",
    "zfs_pool_leaked_bytes": "Space leaked (should be 0).",
    "zfs_pool_data_errors": "Permanent data errors (zpool status 'errors:'; files listed by zpool status -v).",
    "zfs_pool_features_disabled": "Supported pool features not enabled yet (zpool upgrade would enable them).",
    "zfs_pool_scan_info": "Last or running scan (value 1): function SCRUB/RESILVER, state SCANNING/FINISHED/CANCELED.",
    "zfs_pool_scan_active": "1 while a scrub or resilver runs (paused counts as running).",
    "zfs_pool_scan_paused": "1 if the running scrub is paused.",
    "zfs_pool_scan_start_timestamp_seconds": "When the last or running scan started.",
    "zfs_pool_scan_end_timestamp_seconds": "When the last scan ended (absent while one runs).",
    "zfs_pool_scan_to_examine_bytes": "Bytes the scan has to examine.",
    "zfs_pool_scan_examined_bytes": "Bytes examined so far.",
    "zfs_pool_scan_issued_bytes": "Bytes issued (read) so far.",
    "zfs_pool_scan_repaired_bytes": "Bytes repaired by the scan.",
    "zfs_pool_scan_errors": "Errors the scan found.",
    "zfs_pool_scan_progress_ratio": "Issued / to examine of the running or last scan, 0-1.",
    "zfs_pool_last_scrub_end_timestamp_seconds": "When the last completed scrub finished.",
    "zfs_vdev_info": "Vdev facts (value 1): type, parent vdev, state, kernel disk (device, disk = /dev/<device> for SMART joins).",
    "zfs_vdev_state": "Vdev health: 0 ONLINE, 1 DEGRADED, 2 FAULTED, 3 OFFLINE, 4 UNAVAIL, 5 REMOVED, 9 other.",
    "zfs_vdev_read_errors": "READ errors since the pool was imported or `zpool clear`.",
    "zfs_vdev_write_errors": "WRITE errors since the pool was imported or `zpool clear`.",
    "zfs_vdev_checksum_errors": "CKSUM errors since the pool was imported or `zpool clear`.",
    "zfs_vdev_slow_ios": "Slow I/Os (zio took longer than zio_slow_io_ms) since import or `zpool clear`.",
    "zfs_vdev_size_bytes": "Top-level vdev size.",
    "zfs_vdev_allocated_bytes": "Top-level vdev allocated space.",
    "zfs_pool_stats_success": "1 if the last collection succeeded, 0 if not.",
    "zfs_pool_stats_last_run_timestamp_seconds": "When the collector last ran.",
    "zfs_pool_stats_last_success_timestamp_seconds": "When the collector last succeeded.",
    "zfs_pool_stats_duration_seconds": "How long the last collection took.",
}

POOL_PROPS = {"size": "zfs_pool_size_bytes", "allocated": "zfs_pool_allocated_bytes", "free": "zfs_pool_free_bytes",
              "freeing": "zfs_pool_freeing_bytes", "leaked": "zfs_pool_leaked_bytes"}

def esc(v):
    return str(v).replace("\\", "\\\\").replace("\n", "\\n").replace('"', '\\"')


def run(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=TIMEOUT, check=True).stdout


def val(props, key):
    v = (props.get(key) or {}).get("value")
    return None if v in (None, "-", "") else v


def num(v):
    try:
        return float(str(v).rstrip("x%"))
    except (TypeError, ValueError):
        return None


def kernel_disk(path):
    """/dev/disk/by-id/...-part1 -> 'sdg' (the whole disk behind a partition), '' if unknown."""
    if not path:
        return ""
    name = os.path.basename(os.path.realpath(path))
    sysdir = f"/sys/class/block/{name}"
    if os.path.exists(f"{sysdir}/partition"):
        name = os.path.basename(os.path.dirname(os.path.realpath(sysdir)))
    return name if os.path.exists(sysdir) else ""


def walk_vdevs(pool, vdev, parent, depth, devices, m):
    name, vtype = vdev.get("name", ""), vdev.get("vdev_type", "")
    state = vdev.get("state", "")
    labels = {"pool": pool, "vdev": name}
    dev = devices.get(vdev.get("path", ""), "") if vtype in ("disk", "file") else ""
    m["zfs_vdev_info"].append(({**labels, "type": vtype, "parent": parent, "class": vdev.get("class", ""),
                                "state": state, "device": dev, "disk": f"/dev/{dev}" if dev else "",
                                "devid": re.sub(r"-part\d+$", "", vdev.get("devid", ""))}, 1))
    m["zfs_vdev_state"].append((labels, STATES.get(state, UNKNOWN_STATE)))
    for key in ("read_errors", "write_errors", "checksum_errors", "slow_ios"):
        if key in vdev:
            m[f"zfs_vdev_{key}"].append((labels, int(vdev[key])))
    if depth == 1 and "total_space" in vdev:   # top-level vdevs (the root is the pool itself)
        m["zfs_vdev_size_bytes"].append((labels, int(vdev["total_space"])))
        m["zfs_vdev_allocated_bytes"].append((labels, int(vdev.get("alloc_space", 0))))
    for child in (vdev.get("vdevs") or {}).values():
        walk_vdevs(pool, child, name, depth + 1, devices, m)


def layout(root):
    tops = [v for v in (root.get("vdevs") or {}).values() if v.get("class", "normal") == "normal"]
    kinds = sorted({v.get("vdev_type", "") for v in tops})
    if kinds == ["disk"]:
        return f"stripe ({len(tops)} disks)" if len(tops) > 1 else "single disk"
    return " + ".join(f"{sum(v.get('vdev_type') == k for v in tops)}x {k}" for k in kinds)


def collect(status, plist, devices, now):
    m = {k: [] for k in HELP}
    for pool, p in sorted((status.get("pools") or {}).items()):
        lp = {"pool": pool}
        root = (p.get("vdevs") or {}).get(pool, {})
        health = p.get("state", "")
        m["zfs_pool_info"].append(({**lp, "state": health, "layout": layout(root),
                                    "status": (p.get("status") or "").strip().split("\n")[0]}, 1))
        m["zfs_pool_state"].append((lp, STATES.get(health, UNKNOWN_STATE)))
        m["zfs_pool_data_errors"].append((lp, int(p.get("error_count") or 0)))
        props = ((plist.get("pools") or {}).get(pool) or {}).get("properties") or {}
        for key, metric in POOL_PROPS.items():
            v = num(val(props, key))
            if v is not None:
                m[metric].append((lp, int(v)))
        for key, metric in (("capacity", "zfs_pool_capacity_ratio"), ("fragmentation", "zfs_pool_fragmentation_ratio")):
            v = num(val(props, key))
            if v is not None:
                m[metric].append((lp, v / 100))
        v = num(val(props, "dedupratio"))
        if v is not None:
            m["zfs_pool_dedup_ratio"].append((lp, v))
        m["zfs_pool_features_disabled"].append(
            (lp, sum(1 for k, x in props.items() if k.startswith("feature@") and (x or {}).get("value") == "disabled")))

        scan = p.get("scan_stats") or {}
        if scan.get("function"):
            fn, st = scan["function"], scan.get("state", "")
            active = st == "SCANNING"
            m["zfs_pool_scan_info"].append(({**lp, "function": fn, "state": st}, 1))
            m["zfs_pool_scan_active"].append((lp, 1 if active else 0))
            m["zfs_pool_scan_paused"].append((lp, 1 if active and int(scan.get("scrub_pause") or 0) else 0))
            if scan.get("start_time"):
                m["zfs_pool_scan_start_timestamp_seconds"].append((lp, int(scan["start_time"])))
            if not active and scan.get("end_time"):
                m["zfs_pool_scan_end_timestamp_seconds"].append((lp, int(scan["end_time"])))
            todo = int(scan.get("to_examine") or 0)
            issued = int(scan.get("issued") or 0)
            m["zfs_pool_scan_to_examine_bytes"].append((lp, todo))
            m["zfs_pool_scan_examined_bytes"].append((lp, int(scan.get("examined") or 0)))
            m["zfs_pool_scan_issued_bytes"].append((lp, issued))
            m["zfs_pool_scan_repaired_bytes"].append((lp, int(scan.get("processed") or 0)))
            m["zfs_pool_scan_errors"].append((lp, int(scan.get("errors") or 0)))
            m["zfs_pool_scan_progress_ratio"].append((lp, round(min(issued / todo, 1.0), 4) if todo else 1.0))
            if fn == "SCRUB" and st == "FINISHED" and scan.get("end_time"):
                m["zfs_pool_last_scrub_end_timestamp_seconds"].append((lp, int(scan["end_time"])))
        walk_vdevs(pool, root, "", 0, devices, m) if root else None

    return m


def render(m):
    lines = []
    for name, samples in m.items():
        if not samples:
            continue
        lines += [f"# HELP {name} {HELP[name]}", f"# TYPE {name} gauge"]
        for labels, value in samples:
            ls = ",".join(f'{k}="{esc(v)}"' for k, v in labels.items())
            series = f"{name}{{{ls}}}" if ls else name
            lines.append(f"{series} {value:g}" if isinstance(value, float) else f"{series} {value}")
    return "\n".join(lines) + "\n"


def previous_success(path):
    try:
        with open(path) as f:
            for line in f:
                if re.match(r"zfs_pool_stats_last_success_timestamp_seconds \S+$", line):
                    return float(line.split()[1])
    except (OSError, ValueError):
        pass
    return None


def write(path, text):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".zfs_pools.")
    with os.fdopen(fd, "w") as f:
        f.write(text)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def gather(fixtures):
    if fixtures:
        def rd(n, default=""):
            p = os.path.join(fixtures, n)
            return open(p).read() if os.path.exists(p) else default
        return (json.loads(rd("status.json", "{}")), json.loads(rd("list.json", "{}")),
                json.loads(rd("devices.json", "{}")))
    status = json.loads(run("zpool", "status", "-jp", "--json-int"))
    plist = json.loads(run("zpool", "get", "-jp", "--json-int", "all"))
    paths = set()

    def collect_paths(v):
        if v.get("path"):
            paths.add(v["path"])
        for c in (v.get("vdevs") or {}).values():
            collect_paths(c)
    for p in (status.get("pools") or {}).values():
        for v in (p.get("vdevs") or {}).values():
            collect_paths(v)
    devices = {p: kernel_disk(p) for p in paths}
    return status, plist, devices


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=OUT)
    ap.add_argument("--fixtures", help="read the command outputs from this directory (tests)")
    a = ap.parse_args()

    start = time.time()
    ok, m, err = True, {k: [] for k in HELP}, None
    try:
        m = collect(*gather(a.fixtures), now=start)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as e:
        ok, err = False, e
    end = time.time()
    last_ok = end if ok else previous_success(a.out)
    m.update({
        "zfs_pool_stats_success": [({}, 1 if ok else 0)],
        "zfs_pool_stats_last_run_timestamp_seconds": [({}, round(end))],
        "zfs_pool_stats_duration_seconds": [({}, round(end - start, 3))],
        "zfs_pool_stats_last_success_timestamp_seconds": [({}, round(last_ok))] if last_ok else [],
    })
    write(a.out, render(m))
    if not ok:
        print(f"zfs-pool-stats: {err}", file=sys.stderr)
        return 1
    print(f"zfs-pool-stats: {len(m['zfs_pool_state'])} pools, {len(m['zfs_vdev_state'])} vdevs in {end - start:.2f} s")
    return 0


if __name__ == "__main__":
    sys.exit(main())
