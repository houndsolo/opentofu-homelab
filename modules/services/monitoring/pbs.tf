# Proxmox Backup Server (bare metal "pbs") through its REST API, read by json-exporter (the same container as the
# SupportXMR/xmrig scrapes, xmr.tf). Prometheus calls json-exporter:7979/probe?module=pbs_<x>&target=<API URL>.
# Token: monitoring@pbs!prometheus with the Audit role on / (read-only), handed to json-exporter as a credentials
# file. Never put it in the config or a header map: json-exporter logs its whole config at startup, so it would
# land in the journal and Loki.
#   pbs_group_*         per backup group (= guest): last backup time, snapshot count
#   pbs_snapshot_*      per snapshot: size; labels name (the vzdump notes = guest name), backup_time
#   pbs_datastore_*     usage + the last garbage collection's chunk statistics (dedup)
#   pbs_gc_* / pbs_prune_job_* / pbs_verify_job_*   job schedules and last-run state (label state)
#   pbs_task_*          finished tasks (backup, gc, prune, verify, ...): start/end, label status
#   pbs_node_*          host cpu/iowait/memory/root disk/uptime
# The host's node_exporter (ansible/pbs.yml, role pbs in job node) adds the ZFS pool, disks and NICs.
# Dashboard Storage/pbs.json (dashboards/pbs.py).
locals {
  pbs_enabled = var.pbs != null
  pbs_api     = local.pbs_enabled ? "https://${var.pbs.address}:${var.pbs.port}/api2/json" : null
  pbs_client = {
    tls_config    = { insecure_skip_verify = true } # PBS' self-signed certificate
    authorization = { type = "PBSAPIToken", credentials_file = "/etc/json_exporter/pbs.token" }
  }

  pbs_json_modules = merge(local.pbs_enabled ? local.pbs_json_all : null) # null: no pbs modules
  pbs_json_all = {
    pbs_groups = {
      http_client_config = local.pbs_client
      metrics = [{
        name   = "pbs_group"
        type   = "object"
        path   = "{ .data[*] }"
        help   = "PBS backup group (one guest): newest backup and snapshot count"
        labels = { backup_type = "{ .backup-type }", backup_id = "{ .backup-id }" }
        values = { last_backup_timestamp_seconds = "{ .last-backup }", snapshots = "{ .backup-count }" }
      }]
    }
    pbs_snapshots = {
      http_client_config = local.pbs_client
      metrics = [{
        name   = "pbs_snapshot"
        type   = "object"
        path   = "{ .data[*] }"
        help   = "PBS snapshot: logical size; name = the vzdump notes ({{guestname}})"
        labels = { backup_type = "{ .backup-type }", backup_id = "{ .backup-id }", name = "{ .comment }", backup_time = "{ .backup-time }" }
        values = { size_bytes = "{ .size }" }
      }]
    }
    pbs_datastores = {
      http_client_config = local.pbs_client
      metrics = [{
        name   = "pbs_datastore"
        type   = "object"
        path   = "{ .data[*] }"
        help   = "PBS datastore usage and the last garbage collection's chunk statistics"
        labels = { datastore = "{ .store }" }
        values = {
          total_bytes                      = "{ .total }"
          used_bytes                       = "{ .used }"
          avail_bytes                      = "{ .avail }"
          estimated_full_timestamp_seconds = "{ .estimated-full-date }"
          index_data_bytes                 = "{ .gc-status.index-data-bytes }" # what the snapshots reference
          disk_bytes                       = "{ .gc-status.disk-bytes }"       # unique chunks on disk
          disk_chunks                      = "{ .gc-status.disk-chunks }"
          pending_bytes                    = "{ .gc-status.pending-bytes }"
          removed_bytes                    = "{ .gc-status.removed-bytes }"
          still_bad_chunks                 = "{ .gc-status.still-bad }"
        }
      }]
    }
    pbs_gc = {
      http_client_config = local.pbs_client
      metrics = [{
        name   = "pbs_gc"
        type   = "object"
        path   = "{ .data[*] }"
        help   = "PBS garbage collection per datastore (state = last run)"
        labels = { datastore = "{ .store }", state = "{ .last-run-state }" }
        values = { last_run_end_timestamp_seconds = "{ .last-run-endtime }", next_run_timestamp_seconds = "{ .next-run }", duration_seconds = "{ .duration }" }
      }]
    }
    pbs_prune = {
      http_client_config = local.pbs_client
      metrics = [{
        name   = "pbs_prune_job"
        type   = "object"
        path   = "{ .data[*] }"
        help   = "PBS prune job (state = last run)"
        labels = { prune_job = "{ .id }", datastore = "{ .store }", state = "{ .last-run-state }" }
        values = { last_run_end_timestamp_seconds = "{ .last-run-endtime }", next_run_timestamp_seconds = "{ .next-run }" }
      }]
    }
    pbs_verify = {
      http_client_config = local.pbs_client
      metrics = [{
        name   = "pbs_verify_job"
        type   = "object"
        path   = "{ .data[*] }"
        help   = "PBS verify job (state = last run; empty before the first run)"
        labels = { verify_job = "{ .id }", datastore = "{ .store }", state = "{ .last-run-state }" }
        values = { last_run_end_timestamp_seconds = "{ .last-run-endtime }", next_run_timestamp_seconds = "{ .next-run }" }
      }]
    }
    pbs_tasks = {
      http_client_config = local.pbs_client
      metrics = [{
        name   = "pbs_task"
        type   = "object"
        path   = "{ .data[?(@.endtime)] }" # finished only: a running task has no endtime/status yet
        help   = "PBS finished task (newest 300): status OK, WARNINGS: n or the error"
        labels = { type = "{ .worker_type }", id = "{ .worker_id }", status = "{ .status }", upid = "{ .upid }" }
        values = { start_timestamp_seconds = "{ .starttime }", end_timestamp_seconds = "{ .endtime }" }
      }]
    }
    pbs_node = {
      http_client_config = local.pbs_client
      metrics = [{
        name = "pbs_node"
        type = "object"
        path = "{ .data }"
        help = "PBS host status"
        values = {
          cpu                = "{ .cpu }"
          iowait             = "{ .wait }"
          load1              = "{ .loadavg[0] }"
          memory_used_bytes  = "{ .memory.used }"
          memory_total_bytes = "{ .memory.total }"
          root_used_bytes    = "{ .root.used }"
          root_total_bytes   = "{ .root.total }"
          uptime_seconds     = "{ .uptime }"
        }
      }]
    }
  }

  # module => [API path, scrape interval]
  pbs_endpoints = {
    pbs_groups     = ["admin/datastore/${local.pbs_store}/groups", "2m"]
    pbs_snapshots  = ["admin/datastore/${local.pbs_store}/snapshots", "5m"]
    pbs_datastores = ["status/datastore-usage", "2m"]
    pbs_gc         = ["admin/gc", "5m"]
    pbs_prune      = ["admin/prune", "5m"]
    pbs_verify     = ["admin/verify", "5m"]
    pbs_tasks      = ["nodes/localhost/tasks?limit=300", "2m"]
    pbs_node       = ["nodes/localhost/status", "1m"]
  }
  pbs_store = local.pbs_enabled ? var.pbs.datastore : ""

  # One job per interval; instance = the module, host = pbs.
  pbs_scrape_configs = !local.pbs_enabled ? [] : [for interval in distinct([for e in values(local.pbs_endpoints) : e[1]]) : {
    job_name        = "pbs-${interval}"
    scrape_interval = interval
    scrape_timeout  = "30s"
    metrics_path    = "/probe"
    static_configs = [for module, e in local.pbs_endpoints : {
      targets = ["${local.pbs_api}/${e[0]}"]
      labels  = { __param_module = module, instance = module, host = "pbs", pbs = "pbs" }
    } if e[1] == interval]
    relabel_configs = [
      { source_labels = ["__address__"], target_label = "__param_target" },
      { target_label = "__address__", replacement = "json-exporter:7979" },
      { target_label = "job", replacement = "pbs" }, # one job name for every interval
    ]
  }]

  pbs_rules = !local.pbs_enabled ? [] : [{
    name = "pbs"
    rules = concat([
      {
        alert       = "PbsApiDown"
        expr        = "max(up{job=\"pbs\"}) == 0"
        for         = "15m"
        labels      = { severity = "warning" }
        annotations = { summary = "No answer from the Proxmox Backup Server API for 15 minutes: is pbs (10.20.8.1) down?" }
      },
      {
        alert       = "PbsDatastoreAlmostFull"
        expr        = "max by (datastore) (pbs_datastore_used_bytes / pbs_datastore_total_bytes) > 0.85"
        for         = "1h"
        labels      = { severity = "warning" }
        annotations = { summary = "PBS datastore {{ $labels.datastore }} is {{ $value | humanizePercentage }} full" }
      },
      {
        alert       = "PbsTaskFailed"
        expr        = "count by (type, id, status) (time() - last_over_time(pbs_task_end_timestamp_seconds{status!~\"OK|WARNINGS.*\"}[10m]) < 86400) > 0"
        labels      = { severity = "warning" }
        annotations = { summary = "PBS {{ $labels.type }} task {{ $labels.id }} failed in the last 24 h: {{ $labels.status }}" }
      },
      {
        alert       = "PbsGuestBackupStale"
        expr        = "time() - max by (backup_type, backup_id) (last_over_time(pbs_group_last_backup_timestamp_seconds[10m])) > 8 * 86400"
        for         = "1h"
        labels      = { severity = "warning" }
        annotations = { summary = "PBS: no backup of {{ $labels.backup_type }}/{{ $labels.backup_id }} for over 8 days (weekly jobs run on Sundays)" }
      },
      ], [for kind, m in { Gc = "pbs_gc", Prune = "pbs_prune_job", Verify = "pbs_verify_job" } : {
        alert                 = "Pbs${kind}Failed"
        expr                  = "count by (datastore, state) (last_over_time(${m}_last_run_end_timestamp_seconds{state!~\"OK|\"}[15m])) > 0"
        labels                = { severity = "warning" }
        annotations           = { summary = "PBS ${lower(kind)} on {{ $labels.datastore }}: the last run ended {{ $labels.state }}" }
    }])
  }]

  pbs_token_file = local.pbs_enabled ? [
    { path = "${local.backend_conf}/json-exporter/pbs.token", mode = "0600", owner = "65534:65534", content = "${var.pbs.token_id}:${var.pbs_token}", units = ["json-exporter"], restart = true },
  ] : []
}
