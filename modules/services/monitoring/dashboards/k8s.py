"""lylat-k8s (Talos) dashboards, built by custom.py (imported there).

The cluster is watched from outside: mon01/02 scrape it over lylat-telemetry (modules/services/monitoring/
kubernetes.tf): etcd (:2381), the API servers, kube-scheduler, kube-controller-manager, kubelet + cAdvisor,
node-exporter (:9100), Cilium agent/Envoy/Hubble (:9962/9964/9965), cilium-operator, ceph-csi and
kube-state-metrics (LB 10.101.0.30). Inside, alloy-cluster scrapes what only has a pod IP (CNPG, cert-manager,
CoreDNS, NetBox, the Alloys; job = <namespace>/<app>, Mimir only) and pushes Kubernetes events to Loki
(source="k8s-events"); alloy-logs ships every pod's log (source="k8s"). Talos itself pushes its service and kernel
logs to loki01-03 (source="talos", app = Talos service). Every series carries cluster="lylat-k8s".

Three dashboards, tag k8s (dropdown "Kubernetes dashboards", shared with the community ones from update.py):
- k8s-overview: is the cluster healthy, nodes, workloads, storage, certificates, events and pod errors;
- k8s-control-plane: etcd, the API servers, scheduler/controller-manager leases, Talos service logs;
- k8s-network: Cilium agents, BGP to the leaves, drops, Hubble flows, the Gateway (Envoy).
"""
from custom import (Board, BLUE, GREEN, MERGE, NODE_DASH, OK_FAIL, OK_STEPS, ORANGE_IF_ANY, PERCENT, RED_IF_ANY,
                    UP_MAP, UP_STEPS, bargauge, cell, dashboard, fixed_color, mapping, organize, override, q, stat,
                    state_timeline, steps, table, timeseries)
from logs import level_colors, lq, logs, on_loki, per_bucket
from theme import ACCENT, ACCENT2, ERROR, INFO, OK, WARN, WARN_HIGH

K = 'cluster="lylat-k8s"'
KSM = 'job="kube-state-metrics"'
NODE = f'job="node", {K}'
ETCD = 'job="k8s-etcd"'
API = 'job="kube-apiserver"'
CADV = 'job="cadvisor", container!="", container!="POD"'
CIL = 'job="cilium-agent"'
HUB = 'job="hubble"'
ENVOY = 'job="cilium-envoy"'
RATE = "[$__rate_interval]"
TALOS = '{source="talos"}'
EVENTS = '{source="k8s-events"}'
PODS = '{source="k8s"}'
TIME = "${__url_time_range}"

K8S_LINK = {"type": "dashboards", "tags": ["k8s"], "asDropdown": True, "title": "Kubernetes dashboards",
            "includeVars": False, "keepTime": True, "icon": "external link", "targetBlank": False,
            "tooltip": "", "url": ""}
OVERVIEW = "/d/k8s-overview/lylat-k8s"
CONTROL = "/d/k8s-control-plane/lylat-k8s-control-plane"
NETWORK = "/d/k8s-network/lylat-k8s-network"
PODS_DASH = "/d/k8s-pods/kubernetes-pods-community"
NODES_DASH = "/d/k8s-nodes/kubernetes-nodes-community"
CNPG_DASH = "/d/cloudnative-pg/cloudnative-pg-community"
ETCD_DASH = "/d/k8s-etcd-community/kubernetes-etcd-community"
APISERVER_DASH = "/d/k8s-apiserver/kubernetes-api-server-community"
CILIUM_DASH = "/d/cilium-agent/kubernetes-cilium-agent-community"

DAYS = steps((ERROR, None), (WARN_HIGH, 7), (WARN, 21), (OK, 30))
LAT = steps((OK, None), (WARN, 0.05), (WARN_HIGH, 0.1), (ERROR, 0.5))  # etcd disk: 10 ms is healthy, 100 ms slow
BGP_MAP = mapping(**{"0": ("down", ERROR), "1": ("established", OK)})
LEADER_MAP = mapping(**{"0": ("follower", INFO), "1": ("leader", ACCENT)})


def health(title, checks, desc):
    """One tile per check: 1 = OK, 0 (or no series) = FAIL."""
    return stat(title, [q(f"({expr}) or vector(0)", name, instant=True) for name, expr in checks],
                mappings=OK_FAIL, thresholds=OK_STEPS, text_mode="value_and_name", orientation="vertical",
                text_size=(12, 18), desc=desc)


def node_label(expr):
    """kube-state-metrics' node label as host (its own host label is lylat-k8s), for joins with node-exporter."""
    return f'label_replace({expr}, "host", "$1", "node", "(.*)")'


def ksm_now(title, expr, *, thresholds=RED_IF_ANY, desc="", unit=None, links=None):
    return stat(title, [q(f"({expr}) or vector(0)", instant=True)], thresholds=thresholds, color_mode="value",
                decimals=0, unit=unit, text_size=(12, 30), desc=desc, links=links)


# --- lylat-k8s ----------------------------------------------------------------------------------------------------
def overview():
    b = Board()
    b.row("Cluster")
    b.add(health("Health", [
        ("API servers", f"min(up{{{API}}}) == bool 1"),
        ("etcd quorum", f"count(etcd_server_has_leader{{{ETCD}}} == 1) >= bool 2"),
        ("Nodes Ready", f'sum(kube_node_status_condition{{{KSM}, condition="Ready", status="true"}}) '
                        f'== bool count(kube_node_info{{{KSM}}})'),
        ("Cilium mesh", f"sum(cilium_unreachable_nodes{{{CIL}}}) == bool 0"),
        ("BGP", f"min(cilium_bgp_control_plane_session_state{{{CIL}}}) == bool 1"),
        ("Postgres replicas", 'max(cnpg_pg_replication_streaming_replicas{namespace="db"}) >= bool 2'),
        ("Certificates", "min(certmanager_certificate_expiration_timestamp_seconds) - time() > bool 7 * 86400"),
    ], desc="API: every kube-apiserver scraped (up). etcd: at least 2 of 3 members see a leader. Nodes: every "
            "node Ready. Cilium: no node unreachable from any agent's health probes. BGP: every Cilium BGP session "
            "to the leaves (10.100.0.1) established. Postgres: CNPG pg streams to both replicas. Certificates: "
            "none expires within 7 days. A missing series reads FAIL."), 4, 11)
    b.col(4,
          (ksm_now("Nodes", f"count(kube_node_info{{{KSM}}})", thresholds=BLUE,
                   desc="Nodes registered (3 control planes, 3 workers).", links=[("Nodes", NODES_DASH + "?" + TIME)]), 4),
          (stat("etcd leader", [q(f"max by (host) (etcd_server_is_leader{{{ETCD}}}) == 1", "{{host}}", instant=True)],
                text_mode="name", color_mode="value", thresholds=BLUE, text_size=(12, 22),
                no_value="No leader", links=[("Control plane", CONTROL + "?" + TIME)],
                desc="The etcd member holding Raft leadership."), 4),
          (stat("API VIP on", [q('max by (host) (up{job="kube-apiserver"}) * 0 + 1', "{{host}}", instant=True)],
                text_mode="name", color_mode="none", thresholds=BLUE, text_size=(12, 13), no_value="-",
                desc="API servers being scraped (all three serve; Talos moves the 10.20.100.10 VIP between them)."), 3))
    b.col(4,
          (ksm_now("Pods running", f'sum(kube_pod_status_phase{{{KSM}, phase="Running"}})', thresholds=BLUE,
                   desc="Pods in phase Running.", links=[("Pods", PODS_DASH + "?" + TIME)]), 4),
          (ksm_now("Pods not running", f'sum(kube_pod_status_phase{{{KSM}, phase=~"Pending|Failed|Unknown"}})',
                   desc="Pods Pending (unschedulable, pulling, waiting for a volume), Failed or Unknown. Completed "
                        "job pods (Succeeded) don't count."), 4),
          (ksm_now("Workloads short", f"sum(kube_deployment_status_replicas_unavailable{{{KSM}}}) + "
                                      f"sum(kube_daemonset_status_number_unavailable{{{KSM}}})",
                   desc="Deployment replicas plus DaemonSet pods that should run but aren't available."), 3))
    b.col(4,
          (ksm_now("Restarts (range)", f"sum(increase(kube_pod_container_status_restarts_total{{{KSM}}}[$__range]))",
                   thresholds=ORANGE_IF_ANY, desc="Container restarts over the dashboard's time range, all pods."), 4),
          (stat("Waiting containers", [q(f"sum by (reason) (kube_pod_container_status_waiting_reason{{{KSM}}}) > 0",
                                         "{{reason}}", instant=True)],
                text_mode="value_and_name", color_mode="value", thresholds=ORANGE_IF_ANY, decimals=0,
                no_value="None", text_size=(12, 18),
                desc="Containers stuck waiting, by reason (CrashLoopBackOff, ImagePullBackOff, "
                     "ContainerCreating ...)."), 4),
          (ksm_now("Failed jobs", f"sum(kube_job_status_failed{{{KSM}}} > 0)", thresholds=ORANGE_IF_ANY,
                   desc="Jobs with failed pods that still exist (CronJob history keeps the last failures)."), 3))
    b.col(4,
          (stat("CPU", [q(f'1 - avg(rate(node_cpu_seconds_total{{{NODE}, mode="idle"}}{RATE}))')],
                unit="percentunit", decimals=1, graph=True, color_mode="value",
                thresholds=steps((OK, None), (WARN_HIGH, 0.75), (ERROR, 0.9)), text_size=(12, 26),
                desc="All six nodes' CPUs (node-exporter)."), 4),
          (stat("Memory", [q(f"1 - sum(node_memory_MemAvailable_bytes{{{NODE}}}) / sum(node_memory_MemTotal_bytes{{{NODE}}})")],
                unit="percentunit", decimals=1, graph=True, color_mode="value",
                thresholds=steps((OK, None), (WARN_HIGH, 0.8), (ERROR, 0.9)), text_size=(12, 26),
                desc="All nodes, MemTotal - MemAvailable."), 4),
          (stat("API 5xx", [q(f'sum(rate(apiserver_request_total{{{API}, code=~"5.."}}{RATE})) / '
                              f'sum(rate(apiserver_request_total{{{API}}}{RATE}))')],
                unit="percentunit", decimals=2, color_mode="value",
                thresholds=steps((OK, None), (WARN_HIGH, 0.01), (ERROR, 0.05)), text_size=(12, 20),
                desc="Share of API requests answered 5xx (all three API servers)."), 3))
    b.add(table("Certificates", [
        q("min by (exported_namespace, name, issuer_name) (certmanager_certificate_expiration_timestamp_seconds) - time()",
          table=True),
        q('max by (exported_namespace, name) (certmanager_certificate_ready_status{condition="True"})', table=True)],
        transformations=[MERGE, organize(exclude=["Time", "issuer_name"], rename={
            "exported_namespace": "Namespace", "name": "Certificate", "Value #A": "Expires in", "Value #B": "Ready"},
            order=["Certificate", "Namespace", "Expires in", "Ready"])],
        sort="Expires in", overrides=[
            override("Expires in", {"unit": "dtdurations", "thresholds": steps((ERROR, None), (WARN_HIGH, 7 * 86400),
                                                                              (OK, 21 * 86400)),
                                    "custom.cellOptions": {"type": "color-text"}}),
            override("Ready", {"mappings": OK_FAIL, "thresholds": OK_STEPS,
                               "custom.cellOptions": {"type": "color-background"}, "custom.width": 70})],
        desc="cert-manager certificates (the Gateway's Let's Encrypt wildcard, the in-cluster CAs) and how long until "
             "they expire; cert-manager renews 30 days before by default."), 4, 11)

    b.row("Nodes")
    b.add(table("Nodes now", [
        q(node_label(f'max by (node) (kube_node_status_condition{{{KSM}, condition="Ready", status="true"}})'), table=True),
        q(f'1 - avg by (host) (rate(node_cpu_seconds_total{{{NODE}, mode="idle"}}{RATE}))', table=True),
        q(f"1 - max by (host) (node_memory_MemAvailable_bytes{{{NODE}}} / node_memory_MemTotal_bytes{{{NODE}}})", table=True),
        q(f'1 - max by (host) (node_filesystem_avail_bytes{{{NODE}, mountpoint="/var"}} / '
          f'node_filesystem_size_bytes{{{NODE}, mountpoint="/var"}})', table=True),
        q('max by (host) (kubelet_running_pods{job="kubelet"})', table=True),
        q(f"time() - max by (host) (node_boot_time_seconds{{{NODE}}})", table=True),
        q(f"max by (host, role) (up{{{NODE}}})", table=True)],
        transformations=[MERGE, organize(exclude=["Time", "Value #G"], rename={
            "host": "Node", "role": "Role", "Value #A": "Ready", "Value #B": "CPU", "Value #C": "Memory",
            "Value #D": "/var", "Value #E": "Pods", "Value #F": "Uptime"},
            order=["Node", "Role", "Ready", "CPU", "Memory", "/var", "Pods", "Uptime"])],
        sort="Node", overrides=[
            override("Ready", {"mappings": mapping(**{"0": ("NotReady", ERROR), "1": ("Ready", OK)}),
                               "thresholds": OK_STEPS, "custom.cellOptions": {"type": "color-background"}}),
            *[override(c, {"unit": "percentunit", "max": 1, "min": 0, "thresholds": steps((OK, None), (WARN_HIGH, 0.75), (ERROR, 0.9)),
                           "custom.cellOptions": {"type": "gauge", "mode": "gradient"}}) for c in ("CPU", "Memory", "/var")],
            override("Uptime", {"unit": "dtdurations"}),
            override("Node", {"links": [{"title": "Node Exporter Full", "url": NODE_DASH + "?var-job=node&var-node=${__value.raw}:9100&" + TIME}]})],
        desc="Per node: Ready (kube-state-metrics), CPU, memory and the /var (EPHEMERAL) partition (node-exporter), "
             "running pods (kubelet), uptime. /var holds images, pod logs and emptyDirs: Talos' kubelet evicts pods "
             "when it runs full."), 14, 8)
    b.add(timeseries("CPU by node", [
        q(f'1 - avg by (host) (rate(node_cpu_seconds_total{{{NODE}, mode="idle"}}{RATE}))', "{{host}}")],
        unit="percentunit", min_=0, max_=1, calcs=("mean", "max"), fill=8, gradient="opacity",
        desc="Busy share of each node's CPUs."), 5, 8)
    b.add(timeseries("Memory by node", [
        q(f"1 - node_memory_MemAvailable_bytes{{{NODE}}} / node_memory_MemTotal_bytes{{{NODE}}}", "{{host}}")],
        unit="percentunit", min_=0, max_=1, calcs=("mean", "max"), fill=8, gradient="opacity",
        desc="Used share of each node's memory (MemTotal - MemAvailable)."), 5, 8)
    b.add(timeseries("Network by node (rx + tx)", [
        q(f'sum by (host) (rate(node_network_receive_bytes_total{{{NODE}, device=~"eth.*"}}{RATE}) + '
          f'rate(node_network_transmit_bytes_total{{{NODE}, device=~"eth.*"}}{RATE})) * 8', "{{host}}")],
        unit="bps", calcs=("mean", "max"), fill=8, gradient="opacity",
        desc="The nodes' NICs: eth0 management, eth1 the cluster network (10.100/16, pod traffic, Ceph), eth2 "
             "lylat-telemetry (metrics and logs)."), 8, 8)
    b.add(timeseries("Disk I/O by node", [
        q(f'sum by (host) (rate(node_disk_read_bytes_total{{{NODE}}}{RATE}))', "{{host}} read"),
        q(f'-sum by (host) (rate(node_disk_written_bytes_total{{{NODE}}}{RATE}))', "{{host}} write")],
        unit="Bps", calcs=("mean", "max"), fill=8,
        desc="The nodes' own disks (the OS and /var on Ceph RBD); writes below the axis. etcd's WAL fsyncs land "
             "here on the control planes."), 8, 8)
    b.add(timeseries("Disk latency by node", [
        q(f'max by (host) (rate(node_disk_write_time_seconds_total{{{NODE}}}{RATE}) / '
          f'rate(node_disk_writes_completed_total{{{NODE}}}{RATE}))', "{{host}} write"),
        q(f'max by (host) (rate(node_disk_read_time_seconds_total{{{NODE}}}{RATE}) / '
          f'rate(node_disk_reads_completed_total{{{NODE}}}{RATE}))', "{{host}} read")],
        unit="s", calcs=("mean", "max"), fill=0, thresholds=LAT,
        desc="Average time per completed write/read. etcd wants its WAL fsync under 10 ms; on the control "
             "planes, write latency here is what etcd's \"took too long\" warnings follow."), 8, 8)

    b.row("Workloads")
    b.add(timeseries("CPU by namespace", [
        q(f"sum by (namespace) (rate(container_cpu_usage_seconds_total{{{CADV}}}{RATE}))", "{{namespace}}")],
        unit="short", stack=True, fill=30, calcs=("mean", "max"), desc="CPU cores used by the namespace's containers (cAdvisor)."), 8, 9)
    b.add(timeseries("Memory by namespace", [
        q(f"sum by (namespace) (container_memory_working_set_bytes{{{CADV}}})", "{{namespace}}")],
        unit="bytes", stack=True, fill=30, calcs=("mean", "max", "lastNotNull"),
        desc="Working set (what the OOM killer counts) of the namespace's containers."), 8, 9)
    b.add(bargauge("Pods by namespace", [
        q(f'sort_desc(sum by (namespace) (kube_pod_status_phase{{{KSM}, phase="Running"}}))', "{{namespace}}", instant=True)],
        thresholds=BLUE, mode="gradient", decimals=0, bar_height=14, desc="Running pods per namespace."), 8, 9)
    b.add(table("Restarts in range", [
        q(f"sort_desc(sum by (namespace, pod) (increase(kube_pod_container_status_restarts_total{{{KSM}}}[$__range])) > 0)",
          table=True)],
        transformations=[organize(exclude=["Time"], rename={"namespace": "Namespace", "pod": "Pod", "Value": "Restarts"})],
        sort="Restarts", desc_sort=True, no_value="No restarts in range",
        overrides=[override("Restarts", {"decimals": 0, "thresholds": ORANGE_IF_ANY,
                                         "custom.cellOptions": {"type": "color-text"}}),
                   override("Pod", {"links": [{"title": "Pod", "url": PODS_DASH + "?var-namespace=${__data.fields.Namespace}&var-pod=${__value.raw}&" + TIME}]})],
        desc="Container restarts per pod over the time range (OOM kills, failed liveness probes, crashes; also every "
             "node reboot)."), 8, 9)
    b.add(table("Pods not running", [
        q(f'max by (namespace, pod, phase) (kube_pod_status_phase{{{KSM}, phase=~"Pending|Failed|Unknown"}} == 1)', table=True),
        ],
        transformations=[organize(exclude=["Time", "Value"], rename={"namespace": "Namespace", "pod": "Pod", "phase": "Phase"})],
        no_value="Every pod is Running or Succeeded",
        overrides=[override("Phase", {"custom.cellOptions": {"type": "color-text"}, "color": {"mode": "fixed", "fixedColor": WARN_HIGH}})],
        desc="Pods Pending, Failed or Unknown right now."), 8, 9)
    b.add(timeseries("OOM kills", [
        q(f"sum by (namespace, pod) (increase(container_oom_events_total{{{CADV}}}{RATE})) > 0", "{{namespace}}/{{pod}}")],
        draw="bars", fill=70, decimals=0, calcs=("sum",), no_value="No OOM kills in range",
        desc="Containers the kernel OOM-killed (cAdvisor), at their memory limit or under node pressure."), 8, 9)

    b.row("Storage and Postgres")
    b.add(bargauge("PVC usage", [
        q("sort_desc(max by (namespace, persistentvolumeclaim) (kubelet_volume_stats_used_bytes / "
          "kubelet_volume_stats_capacity_bytes))", "{{namespace}}/{{persistentvolumeclaim}}", instant=True)],
        unit="percentunit", min_=0, max_=1, mode="gradient", bar_height=14,
        thresholds=steps((OK, None), (WARN_HIGH, 0.8), (ERROR, 0.9)),
        desc="Used share of each mounted PVC (kubelet). CephFS volumes report the whole filesystem, not the "
             "subvolume's quota, so they all read the same."), 8, 10)
    b.add(stat("Postgres (CNPG pg)", [
        q('max by (pod) (1 - cnpg_pg_replication_in_recovery{namespace="db"})', "{{pod}}", instant=True)],
        mappings=mapping(**{"1": ("primary", ACCENT), "0": ("replica", INFO)}), thresholds=BLUE,
        text_mode="value_and_name", orientation="vertical", text_size=(12, 16), no_value="No CNPG metrics",
        links=[("CloudNativePG", CNPG_DASH + "?var-namespace=db&var-cluster=pg&" + TIME)],
        desc="Role of each instance of the CNPG cluster pg (ns db)."), 3, 10)
    b.col(5,
          (stat("Last backup", [q('time() - max(cnpg_collector_last_available_backup_timestamp{namespace="db"})', instant=True)],
                unit="dtdurations", color_mode="value", thresholds=steps((OK, None), (WARN_HIGH, 26 * 3600), (ERROR, 50 * 3600)),
                text_size=(12, 20), no_value="No backup yet",
                desc="Age of the newest completed barman-cloud base backup (daily at 01:30)."), 5),
          (stat("WAL archived", [q('min(cnpg_pg_stat_archiver_seconds_since_last_archival{namespace="db"} '
                                   'and on (pod) cnpg_pg_replication_in_recovery{namespace="db"} == 0)', instant=True)],
                unit="dtdurations", color_mode="value", thresholds=steps((OK, None), (WARN_HIGH, 600), (ERROR, 3600)),
                text_size=(12, 20), no_value="-",
                desc="Time since the primary last archived a WAL segment to object storage (a quiet database "
                     "switches WAL at least every archive_timeout, 5 min)."), 5))
    b.add(timeseries("Replication lag", [
        q('max by (pod) (cnpg_pg_replication_lag{namespace="db"})', "{{pod}}")],
        unit="s", calcs=("mean", "max"), fill=8,
        desc="How far each replica's replay is behind (0 on the primary)."), 8, 10)

    b.row("Events and logs")
    b.add(per_bucket("Warning events by reason", [
        lq(f'sum by (reason) (count_over_time({EVENTS} |= "type=Warning" | logfmt | __error__="" [$__auto]))', "{{reason}}")],
        desc="Kubernetes Warning events (alloy-cluster -> Loki): BackOff, Unhealthy (failed probes), FailedMount, "
             "FailedScheduling ..."), 8, 9)
    b.add(per_bucket("Pod log errors by namespace", [
        lq(f'sum by (namespace) (count_over_time({{source="k8s", level=~"error|critical"}} [$__auto]))', "{{namespace}}")],
        desc="Pod log lines whose own level is error or worse (alloy-logs parses JSON/logfmt/klog levels; "
             "lines without one carry no level)."), 8, 9)
    b.add(per_bucket("Talos service warnings", [
        lq(f'sum by (app) (count_over_time({{source="talos", level=~"warning|error|critical"}} [$__auto]))', "{{app}}")],
        desc="Warnings and errors from the Talos services (etcd, kubelet, machined, apid, containerd ...) and the "
             "kernel. etcd's \"took too long\" warnings dominate when its disk is slow.",
        links=[("Control plane", CONTROL + "?" + TIME)]), 8, 9)
    b.add(logs("Warning events", f'{EVENTS} |= "type=Warning"',
               desc="The Warning events themselves (object, reason, message)."), 12, 12)
    b.add(logs("Pod log errors", f'{{source="k8s", level=~"error|critical"}}',
               desc="Error lines from every pod; filter with the Loki labels namespace, app, container, host."), 12, 12)

    return dashboard("k8s-overview", "lylat-k8s",
                     "The Talos cluster at a glance: health checks, nodes, workloads, PVCs and Postgres, "
                     "certificates, Warning events and pod/Talos errors.",
                     b, tags=["k8s"], time_from="now-6h", nav_links=[K8S_LINK, dict(K8S_LINK, tags=["lylat"], title="Dashboards")])


# --- control plane ------------------------------------------------------------------------------------------------
def quantile(metric, sel, by="host", qv=0.99):
    return f"histogram_quantile({qv}, sum by ({by}, le) (rate({metric}{{{sel}}}{RATE})))"


def control_plane():
    b = Board()
    b.row("etcd")
    b.add(state_timeline("Raft leader", [
        q(f"max by (host) (etcd_server_is_leader{{{ETCD}}})", "{{host}}")],
        mappings=LEADER_MAP, thresholds=steps((INFO, None), (ACCENT, 1)),
        desc="Which member led when. Every change is a leader election; each one makes the API servers retry "
             "and the controllers' leases wobble."), 12, 5)
    b.col(4,
          (stat("Leader changes (range)", [q(f"max(increase(etcd_server_leader_changes_seen_total{{{ETCD}}}[$__range]))", instant=True)],
                decimals=0, color_mode="value", thresholds=ORANGE_IF_ANY, text_size=(12, 24),
                desc="Leader elections seen in the time range (the most any member counted)."), 5))
    b.col(4,
          (stat("DB size", [q(f"max(etcd_mvcc_db_total_size_in_bytes{{{ETCD}}})", instant=True)],
                unit="bytes", color_mode="value", thresholds=BLUE, text_size=(12, 24),
                desc="Backend file size (largest member); in use vs quota on the right."), 5))
    b.col(4,
          (stat("Of quota", [q(f"max(etcd_mvcc_db_total_size_in_bytes{{{ETCD}}} / etcd_server_quota_backend_bytes{{{ETCD}}})", instant=True)],
                unit="percentunit", decimals=1, color_mode="value", thresholds=PERCENT, text_size=(12, 24),
                desc="At 100 % etcd raises NOSPACE and goes read-only: defragment or raise the quota."), 5))
    b.add(timeseries("WAL fsync p99", [q(quantile("etcd_disk_wal_fsync_duration_seconds_bucket", ETCD), "{{host}}")],
                     unit="s", calcs=("mean", "max"), fill=8, thresholds=LAT,
                     desc="Time to fsync the write-ahead log per member. etcd's guidance: p99 under 10 ms. Above "
                          "~100 ms heartbeats and proposals start missing their deadlines."), 8, 8)
    b.add(timeseries("Backend commit p99", [q(quantile("etcd_disk_backend_commit_duration_seconds_bucket", ETCD), "{{host}}")],
                     unit="s", calcs=("mean", "max"), fill=8, thresholds=LAT,
                     desc="Time to commit the bbolt backend per member (guidance: under 25 ms)."), 8, 8)
    b.add(timeseries("Peer round trip p99", [
        q(quantile("etcd_network_peer_round_trip_time_seconds_bucket", ETCD), "{{host}} to its peers")],
        unit="s", calcs=("mean", "max"), fill=0,
        desc="Raft RTT between members (over the cluster network). The heartbeat is 300 ms and the election "
             "timeout 3 s (roots/talos), so RTT matters only when it nears those."), 8, 8)
    b.add(timeseries("Proposals", [
        q(f"sum(rate(etcd_server_proposals_committed_total{{{ETCD}}}{RATE}))", "committed/s"),
        q(f"sum(rate(etcd_server_proposals_failed_total{{{ETCD}}}{RATE}))", "failed/s"),
        q(f"max(etcd_server_proposals_pending{{{ETCD}}})", "pending")],
        calcs=("mean", "max"), fill=0,
        overrides=[fixed_color("failed/s", ERROR), fixed_color("pending", WARN)],
        desc="Raft proposals: failures mean a lost leader or quorum during the proposal."), 8, 8)
    b.add(timeseries("Slow applies / heartbeat failures", [
        q(f"sum by (host) (increase(etcd_server_slow_apply_total{{{ETCD}}}{RATE})) > 0", "{{host}} slow apply"),
        q(f"sum by (host) (increase(etcd_server_heartbeat_send_failures_total{{{ETCD}}}{RATE})) > 0", "{{host}} heartbeat failed")],
        draw="bars", fill=70, decimals=0, calcs=("sum",), no_value="None in range",
        desc="Applies over 100 ms and heartbeats the leader couldn't send in time (a slow disk on the leader)."), 8, 8)
    b.add(per_bucket("\"took too long\" warnings", [
        lq('sum by (host) (count_over_time({source="talos", app="etcd"} |= "took too long" [$__auto]))', "{{host}}")],
        desc="etcd's own slow-request warnings (Talos logs), per member. The per-request trace lines are dropped "
             "at loki01-03's Alloy; these warnings stay."), 8, 8)

    b.row("API servers")
    b.add(timeseries("Requests by code", [
        q(f'sum by (code) (rate(apiserver_request_total{{{API}}}{RATE}))', "{{code}}")],
        unit="reqps", stack=True, fill=30, calcs=("mean", "max"),
        overrides=[override("5..", {"color": {"mode": "fixed", "fixedColor": ERROR}}, regex=True),
                   override("4..", {"color": {"mode": "fixed", "fixedColor": WARN}}, regex=True)],
        links=[("API server (community)", APISERVER_DASH + "?" + TIME)],
        desc="All three API servers, by HTTP status (WATCH streams count once, when they start)."), 8, 8)
    b.add(timeseries("Latency p99 by verb", [
        q(f'histogram_quantile(0.99, sum by (verb, le) (rate(apiserver_request_duration_seconds_bucket{{{API}, verb!~"WATCH|CONNECT"}}{RATE})))',
          "{{verb}}")],
        unit="s", calcs=("mean", "max"), fill=0,
        desc="99th percentile request time (without long-running WATCH/CONNECT). It follows etcd's latency."), 8, 8)
    b.add(timeseries("In flight", [
        q(f"sum by (host, request_kind) (apiserver_current_inflight_requests{{{API}}})", "{{host}} {{request_kind}}")],
        calcs=("mean", "max"), fill=0, decimals=0,
        desc="Requests being served per API server (mutating / read-only); the limits are 200 / 400."), 8, 8)

    b.row("Scheduler and controller manager")
    b.add(state_timeline("Lease holders", [
        q('max by (host, name) (leader_election_master_status{job=~"kube-scheduler|kube-controller-manager"})', "{{name}} · {{host}}")],
        mappings=LEADER_MAP, thresholds=steps((INFO, None), (ACCENT, 1)),
        desc="Which control plane holds kube-scheduler's and kube-controller-manager's leader lease (60 s lease, 40 s "
             "renew deadline, roots/talos). A slow etcd makes renewals miss: the holder exits and another takes over."), 12, 7)
    b.add(timeseries("Pending pods (scheduler)", [
        q('sum by (queue) (scheduler_pending_pods{job="kube-scheduler"})', "{{queue}}")],
        calcs=("mean", "max"), fill=8, decimals=0,
        desc="Pods waiting to be scheduled: active, backoff, unschedulable (no node fits), gated."), 6, 7)
    b.add(timeseries("Controller work queues", [
        q('topk(8, max by (name) (workqueue_depth{job="kube-controller-manager"})) > 0', "{{name}}")],
        calcs=("mean", "max"), fill=0, decimals=0, no_value="All queues empty",
        desc="The deepest controller work queues (deployment, endpointslice, garbage collector ...)."), 6, 7)
    b.add(per_bucket("Lost leases (pod logs)", [
        lq('sum by (host, container) (count_over_time({source="k8s", namespace="kube-system"} |~ "leaderelection lost|failed to renew lease" [$__auto]))',
           "{{container}} · {{host}}")],
        desc="kube-scheduler / kube-controller-manager lines saying they lost or failed to renew their lease."), 12, 7)
    b.add(per_bucket("Restarts of control-plane pods", [
        lq(f'sum by (reason) (count_over_time({EVENTS} |~ "name=kube-(apiserver|scheduler|controller-manager)-" | logfmt | __error__="" [$__auto]))',
           "{{reason}}")],
        desc="Events about the static control-plane pods (Unhealthy probes, BackOff, Killing)."), 12, 7)

    b.row("Talos")
    b.add(per_bucket("Talos logs by level", [
        lq(f"sum by (level) (count_over_time({TALOS} [$__auto]))", "{{level}}")],
        overrides=level_colors(), desc="Every Talos service and kernel line, by level (all six nodes)."), 8, 8)
    b.add(per_bucket("Warnings by node", [
        lq('sum by (host) (count_over_time({source="talos", level=~"warning|error|critical"} != "took too long" [$__auto]))', "{{host}}")],
        desc="Talos warnings and errors per node, without etcd's \"took too long\" (its own panel above)."), 8, 8)
    b.add(per_bucket("Warnings by service", [
        lq('sum by (app) (count_over_time({source="talos", level=~"warning|error|critical"} != "took too long" [$__auto]))', "{{app}}")],
        desc="Same, per Talos service."), 8, 8)
    b.add(logs("Talos warnings and errors", '{source="talos", level=~"warning|error|critical"} != "took too long"',
               desc="Talos service and kernel lines at warning or above, without etcd's slow-request warnings."), 24, 12)

    return dashboard("k8s-control-plane", "lylat-k8s control plane",
                     "etcd (leader, disk latency, Raft), the API servers, scheduler/controller-manager leases and the "
                     "Talos service logs.",
                     b, tags=["k8s"], time_from="now-6h", nav_links=[K8S_LINK, dict(K8S_LINK, tags=["lylat"], title="Dashboards")])


# --- network ------------------------------------------------------------------------------------------------------
def network():
    b = Board()
    b.row("Cilium")
    b.add(stat("Agents", [q(f"max by (host) (up{{{CIL}}})", "{{host}}", instant=True)],
               mappings=UP_MAP, thresholds=UP_STEPS, text_mode="value_and_name", orientation="vertical",
               text_size=(12, 16), desc="Cilium agent per node answering its metrics port.",
               links=[("Cilium agent (community)", CILIUM_DASH + "?" + TIME)]), 4, 9)
    b.add(table("BGP to the leaves", [
        q(f"max by (host, neighbor, neighbor_asn) (cilium_bgp_control_plane_session_state{{{CIL}}})", table=True),
        q(f'max by (host, neighbor, neighbor_asn) (cilium_bgp_control_plane_advertised_routes{{{CIL}, afi="ipv4"}})', table=True),
        q(f'max by (host, neighbor, neighbor_asn) (cilium_bgp_control_plane_received_routes{{{CIL}, afi="ipv4"}})', table=True)],
        transformations=[MERGE, organize(exclude=["Time"], rename={
            "host": "Node", "neighbor": "Neighbor", "neighbor_asn": "AS", "Value #A": "Session",
            "Value #B": "Advertised", "Value #C": "Received"}, order=["Node", "Neighbor", "AS", "Session", "Advertised", "Received"])],
        sort="Node", overrides=[override("Session", {"mappings": BGP_MAP, "thresholds": OK_STEPS,
                                                     "custom.cellOptions": {"type": "color-background"}})],
        desc="Cilium's BGP control plane (AS 65057) to the leaf anycast gateway 10.100.0.1 (AS 65000): it "
             "advertises the LoadBalancer IPs (10.101/16)."), 10, 9)
    b.col(5,
          (stat("Unreachable nodes", [q(f"(max(cilium_unreachable_nodes{{{CIL}}})) or vector(0)", instant=True)],
                thresholds=RED_IF_ANY, color_mode="value", decimals=0, text_size=(12, 26),
                desc="Most nodes any agent can't reach with its health probes."), 3),
          (stat("Endpoints", [q(f'sum(cilium_endpoint_state{{{CIL}, endpoint_state="ready"}})', instant=True)],
                thresholds=BLUE, color_mode="value", decimals=0, text_size=(12, 26),
                desc="Pod endpoints ready on all agents."), 3),
          (stat("Not-ready endpoints", [q(f'(sum(cilium_endpoint_state{{{CIL}, endpoint_state!="ready"}})) or vector(0)', instant=True)],
                thresholds=ORANGE_IF_ANY, color_mode="value", decimals=0, text_size=(12, 26),
                desc="Endpoints regenerating, waiting for identity, or failing."), 3))
    b.col(5,
          (stat("Failing controllers", [q(f"(sum(cilium_controllers_failing{{{CIL}}})) or vector(0)", instant=True)],
                thresholds=RED_IF_ANY, color_mode="value", decimals=0, text_size=(12, 26),
                desc="Cilium's internal controllers in a failing state (all agents)."), 3),
          (stat("BPF map pressure", [q(f"max(cilium_bpf_map_pressure{{{CIL}}})", instant=True)],
                unit="percentunit", thresholds=PERCENT, color_mode="value", decimals=1, text_size=(12, 26),
                desc="Fullest BPF map on any node (conntrack, NAT ...). Full maps drop new connections."), 3),
          (stat("Errors/warnings", [q(f"sum(increase(cilium_errors_warnings_total{{{CIL}}}[$__range]))", instant=True)],
                thresholds=ORANGE_IF_ANY, color_mode="value", decimals=0, text_size=(12, 26),
                desc="Agent log lines at warning/error in the range."), 3))
    b.add(timeseries("Forwarded traffic by node", [
        q(f"sum by (host, direction) (rate(cilium_forward_bytes_total{{{CIL}}}{RATE})) * 8", "{{host}} {{direction}}")],
        unit="bps", calcs=("mean", "max"), fill=8, gradient="opacity",
        desc="Bytes the datapath forwarded, ingress and egress, per node."), 12, 8)
    b.add(timeseries("Drops by reason", [
        q(f"sum by (reason, direction) (rate(cilium_drop_count_total{{{CIL}}}{RATE})) > 0", "{{reason}} ({{direction}})")],
        unit="pps", calcs=("mean", "max"), fill=0, no_value="No drops in range",
        desc="Packets the datapath dropped. \"Unsupported L3 protocol\" is IPv6 (the cluster is IPv4-only): noise. "
             "Policy denied would be a NetworkPolicy at work."), 12, 8)

    b.row("Hubble flows")
    b.add(timeseries("Flows by verdict", [
        q(f"sum by (verdict) (rate(hubble_flows_processed_total{{{HUB}}}{RATE}))", "{{verdict}}")],
        unit="ops", stack=True, fill=30, calcs=("mean", "max"),
        overrides=[fixed_color("FORWARDED", OK), fixed_color("DROPPED", ERROR), fixed_color("ERROR", WARN_HIGH)],
        desc="Flow events Hubble saw on all nodes, by verdict."), 8, 8)
    b.add(timeseries("Flows by kind", [
        q(f"sum by (type, subtype) (rate(hubble_flows_processed_total{{{HUB}}}{RATE}))", "{{type}} {{subtype}}")],
        unit="ops", stack=True, fill=30, calcs=("mean", "max"),
        desc="to-endpoint (into a pod), to-stack (to the host), to-network (leaving the node), policy verdicts ..."), 8, 8)
    b.add(timeseries("Hubble drops by reason", [
        q(f"sum by (reason, protocol) (rate(hubble_drop_total{{{HUB}}}{RATE})) > 0", "{{reason}} {{protocol}}")],
        unit="pps", calcs=("mean", "max"), fill=0, no_value="No drops in range",
        desc="Hubble's view of the drops (per protocol)."), 8, 8)
    b.add(timeseries("TCP flags", [
        q(f'sum by (flag) (rate(hubble_tcp_flags_total{{{HUB}, flag=~"SYN|RST|FIN"}}{RATE}))', "{{flag}}")],
        unit="ops", calcs=("mean", "max"), fill=0,
        overrides=[fixed_color("RST", ERROR), fixed_color("SYN", ACCENT2)],
        desc="New connections (SYN), closes (FIN) and resets (RST). A RST climb with steady SYNs = refused connections."), 12, 8)
    b.add(timeseries("Top destination ports", [
        q(f"topk(8, sum by (port, protocol) (rate(hubble_port_distribution_total{{{HUB}}}{RATE})))", "{{protocol}}/{{port}}")],
        unit="ops", calcs=("mean", "max"), fill=0,
        desc="Busiest destination ports by flow count."), 12, 8)

    b.row("Gateway (Envoy)")
    b.add(timeseries("Requests by class", [
        q(f'sum by (envoy_response_code_class) (rate(envoy_http_downstream_rq_xx{{{ENVOY}, envoy_http_conn_manager_prefix=~"listener-.*"}}{RATE}))',
          "{{envoy_response_code_class}}xx")],
        unit="reqps", stack=True, fill=30, calcs=("mean", "max"),
        overrides=[fixed_color("5xx", ERROR), fixed_color("4xx", WARN), fixed_color("2xx", OK), fixed_color("3xx", INFO)],
        desc="Requests the Cilium Gateway (Envoy on every node) answered, by status class (HTTP and HTTPS listeners)."), 8, 8)
    b.add(timeseries("Request time p95", [
        q(f'histogram_quantile(0.95, sum by (le) (rate(envoy_http_downstream_rq_time_bucket{{{ENVOY}, envoy_http_conn_manager_prefix=~"listener-.*"}}{RATE})))',
          "p95"),
        q(f'histogram_quantile(0.5, sum by (le) (rate(envoy_http_downstream_rq_time_bucket{{{ENVOY}, envoy_http_conn_manager_prefix=~"listener-.*"}}{RATE})))',
          "p50")],
        unit="ms", calcs=("mean", "max"), fill=0,
        desc="Time from the request's first byte to the response's last, on the Gateway listeners."), 8, 8)
    b.add(timeseries("Upstream requests by service", [
        q(f'label_replace(topk(8, sum by (envoy_cluster_name) (rate(envoy_cluster_upstream_rq_total{{{ENVOY}, envoy_cluster_name=~"gateway/.*"}}{RATE}))) > 0, '
          f'"service", "$1", "envoy_cluster_name", "gateway/[^/]+/(.*)")', "{{service}}")],
        unit="reqps", calcs=("mean", "max"), fill=0, no_value="No upstream traffic",
        desc="Requests the Gateway sent to each backend Service (namespace_service_port)."), 8, 8)

    return dashboard("k8s-network", "lylat-k8s network",
                     "Cilium agents and BGP to the leaves, datapath drops, Hubble flows and the Gateway (Envoy).",
                     b, tags=["k8s"], time_from="now-6h", nav_links=[K8S_LINK, dict(K8S_LINK, tags=["lylat"], title="Dashboards")])


DASHBOARDS = {
    "Kubernetes/k8s-overview.json": overview,
    "Kubernetes/k8s-control-plane.json": control_plane,
    "Kubernetes/k8s-network.json": network,
}
