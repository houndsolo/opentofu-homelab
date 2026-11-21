#!/usr/bin/env python3
"""Tests for zfs-pool-stats.py (no ZFS needed):  python3 -I roots/monitoring-config/pve-collectors/test_zfs_pool_stats.py

testdata/zfs/ holds real `zpool status/get -jp --json-int` output from macbeth (OpenZFS 2.4.3,
raidz1 pool sauria); the degraded/resilver cases are derived from it in the tests."""
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
SCRIPT = HERE / "zfs-pool-stats.py"
FIX = HERE / "testdata" / "zfs"


def run(fixtures, out):
    return subprocess.run([sys.executable, "-I", str(SCRIPT), "--fixtures", str(fixtures), "--out", str(out)],
                          capture_output=True, text=True)


def samples(text):
    out = {}
    for line in text.splitlines():
        if line and not line.startswith("#"):
            series, value = line.rsplit(" ", 1)
            out[series] = float(value)
    return out


class ZfsPoolStats(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.fx = self.tmp / "fx"
        shutil.copytree(FIX, self.fx)
        self.out = self.tmp / "zfs_pools.prom"

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def collect(self):
        r = run(self.fx, self.out)
        self.assertEqual(r.returncode, 0, r.stderr)
        return samples(self.out.read_text())

    def edit_status(self, fn):
        p = self.fx / "status.json"
        d = json.loads(p.read_text())
        fn(d["pools"]["sauria"])
        p.write_text(json.dumps(d))

    def test_healthy_pool(self):
        s = self.collect()
        self.assertEqual(s['zfs_pool_state{pool="sauria"}'], 0)
        self.assertEqual(s['zfs_pool_capacity_ratio{pool="sauria"}'], 0.89)
        self.assertEqual(s['zfs_pool_fragmentation_ratio{pool="sauria"}'], 0.4)
        self.assertEqual(s['zfs_pool_size_bytes{pool="sauria"}'], 32006096289792)
        self.assertEqual(s['zfs_pool_last_scrub_end_timestamp_seconds{pool="sauria"}'], 1794191854)
        self.assertEqual(s['zfs_pool_scan_active{pool="sauria"}'], 0)
        self.assertEqual(s['zfs_pool_stats_success'], 1)
        info = [k for k in s if k.startswith("zfs_vdev_info{") and 'type="disk"' in k]
        self.assertEqual(len(info), 4)
        self.assertTrue(any('device="sdf"' in k and 'disk="/dev/sdf"' in k and 'parent="raidz1-0"' in k
                            and 'devid="ata-ST8000DM004-2CX188_ZCT2MCWB"' in k for k in info), info)
        self.assertIn('zfs_pool_info{pool="sauria",state="ONLINE",layout="1x raidz",'
                      'status="Some supported and requested features are not enabled on the pool."}', s)
        self.assertEqual(s['zfs_vdev_size_bytes{pool="sauria",vdev="raidz1-0"}'], 32006096289792)
        # Pool-level only: nothing below the pool name (dataset names, mountpoints, NFS paths) is exported.
        self.assertFalse([k for k in s if k.startswith(("zfs_dataset_", "zfs_nfs_"))])
        self.assertFalse([k for k in s if "sauria/" in k or "mountpoint=" in k or "path=" in k])

    def test_degraded_with_errors_and_resilver(self):
        def degrade(p):
            p["state"] = "DEGRADED"
            p["error_count"] = 3
            raidz = p["vdevs"]["sauria"]["vdevs"]["raidz1-0"]
            raidz["state"] = "DEGRADED"
            disk = raidz["vdevs"]["wwn-0x5000c500c626f2e5"]
            disk.update(state="FAULTED", read_errors=12, checksum_errors=7)
            p["scan_stats"].update(function="RESILVER", state="SCANNING", issued=p["scan_stats"]["to_examine"] // 4)
        self.edit_status(degrade)
        s = self.collect()
        self.assertEqual(s['zfs_pool_state{pool="sauria"}'], 1)
        self.assertEqual(s['zfs_pool_data_errors{pool="sauria"}'], 3)
        self.assertEqual(s['zfs_vdev_state{pool="sauria",vdev="wwn-0x5000c500c626f2e5"}'], 2)
        self.assertEqual(s['zfs_vdev_read_errors{pool="sauria",vdev="wwn-0x5000c500c626f2e5"}'], 12)
        self.assertEqual(s['zfs_vdev_checksum_errors{pool="sauria",vdev="wwn-0x5000c500c626f2e5"}'], 7)
        self.assertEqual(s['zfs_pool_scan_active{pool="sauria"}'], 1)
        self.assertAlmostEqual(s['zfs_pool_scan_progress_ratio{pool="sauria"}'], 0.25, places=3)
        self.assertNotIn('zfs_pool_scan_end_timestamp_seconds{pool="sauria"}', s)       # running
        self.assertNotIn('zfs_pool_last_scrub_end_timestamp_seconds{pool="sauria"}', s)  # last scan isn't a scrub
        self.assertIn('zfs_pool_scan_info{pool="sauria",function="RESILVER",state="SCANNING"}', s)

    def test_failure_keeps_previous_success(self):
        s = self.collect()
        first = s["zfs_pool_stats_last_success_timestamp_seconds"]
        (self.fx / "status.json").write_text("{not json")
        r = run(self.fx, self.out)
        self.assertEqual(r.returncode, 1)
        s = samples(self.out.read_text())
        self.assertEqual(s["zfs_pool_stats_success"], 0)
        self.assertEqual(s["zfs_pool_stats_last_success_timestamp_seconds"], first)
        self.assertFalse([k for k in s if k.startswith("zfs_pool_state")])  # no stale pool values


if __name__ == "__main__":
    unittest.main()
