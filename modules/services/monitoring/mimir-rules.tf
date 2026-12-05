# Alert rules evaluated by the Mimir ruler (metrics.tf: ruler_storage local, /data/rules/anonymous/*.yaml on every
# Mimir VM; the ruler polls the directory every minute, so a rules-only change restarts nothing). Only for metrics
# that exist in Mimir alone: the in-cluster Alloy on lylat-k8s remote-writes pod-IP metrics straight to Mimir, so
# mon01/02's Prometheus never sees them. Everything Prometheus scrapes keeps its rules in main.tf & co.
# Alerts go to the same Alertmanager pair (ruler alertmanager_url), receiver null like the rest.
#   elasticsearch  lylat-es (namespace search), job search/prometheus-elasticsearch-exporter
#   cfgbk          cfgbk-web /metrics (namespace cfgbk, job cfgbk/cfgbk-web, both pods). Written so a missing
#                  metric (endpoint not deployed yet, pods down) just gives no alert.

locals {
  mimir_ruler_rules = {
    groups = [
      {
        name = "elasticsearch"
        rules = [
          {
            alert       = "ElasticsearchExporterDown"
            expr        = "max(up{job=\"search/prometheus-elasticsearch-exporter\"}) == 0"
            for         = "10m"
            labels      = { severity = "warning" }
            annotations = { summary = "The Elasticsearch exporter (lylat-k8s, namespace search) can't be scraped: no ES health data" }
          },
          {
            alert       = "ElasticsearchClusterNotGreen"
            expr        = "max by (cluster) (elasticsearch_cluster_health_status{color=\"green\"}) == 0"
            for         = "10m"
            labels      = { severity = "warning" }
            annotations = { summary = "Elasticsearch {{ $labels.cluster }} is not green for 10 min (replicas unassigned: a node is missing or can't take shards)" }
          },
          {
            alert       = "ElasticsearchClusterRed"
            expr        = "max by (cluster) (elasticsearch_cluster_health_status{color=\"red\"}) == 1"
            for         = "2m"
            labels      = { severity = "critical" }
            annotations = { summary = "Elasticsearch {{ $labels.cluster }} is red: a primary shard is unassigned, searches miss data and Forgejo can't index" }
          },
          {
            alert       = "ElasticsearchNodesMissing"
            expr        = "min by (cluster) (elasticsearch_cluster_health_number_of_nodes) < 3"
            for         = "5m"
            labels      = { severity = "warning" }
            annotations = { summary = "Elasticsearch {{ $labels.cluster }} has {{ $value }} of 3 nodes (one more loss = no master quorum)" }
          },
          {
            # ES's default watermarks: low 85% (no new shards on the node), high 90% (shards move away), flood 95%
            # (indices turn read-only).
            alert       = "ElasticsearchDiskWatermarkLow"
            expr        = "max by (cluster, name) (1 - elasticsearch_filesystem_data_available_bytes / elasticsearch_filesystem_data_size_bytes) > 0.85"
            for         = "10m"
            labels      = { severity = "warning" }
            annotations = { summary = "Elasticsearch node {{ $labels.name }} data disk is {{ $value | humanizePercentage }} full (low watermark 85%: no new shards there)" }
          },
          {
            alert       = "ElasticsearchDiskWatermarkHigh"
            expr        = "max by (cluster, name) (1 - elasticsearch_filesystem_data_available_bytes / elasticsearch_filesystem_data_size_bytes) > 0.90"
            for         = "5m"
            labels      = { severity = "critical" }
            annotations = { summary = "Elasticsearch node {{ $labels.name }} data disk is {{ $value | humanizePercentage }} full (high watermark 90%; at 95% its indices go read-only): grow the PVC" }
          },
        ]
      },
      {
        name = "cfgbk"
        rules = [
          {
            alert       = "CfgbkBackupStale"
            expr        = "time() - max(cfgbk_last_run_timestamp_seconds) > 8 * 3600"
            for         = "15m"
            labels      = { severity = "warning" }
            annotations = { summary = "No cfgbk backup run for {{ $value | humanizeDuration }} (timer every 6 h on a0-nix: cfgbk.timer)" }
          },
          {
            alert       = "CfgbkDeviceFailing"
            expr        = "max by (device, type) (cfgbk_device_failed) == 1"
            for         = "12h"
            labels      = { severity = "warning" }
            annotations = { summary = "cfgbk can't back up {{ $labels.device }} ({{ $labels.type }}) for 12 h: cfgbk log {{ $labels.device }} --json" }
          },
          {
            alert       = "CfgbkWebSyncFailing"
            expr        = "max by (pod) (cfgbk_web_sync_error) == 1"
            for         = "15m"
            labels      = { severity = "warning" }
            annotations = { summary = "cfgbk-web {{ $labels.pod }} can't fetch the data repo (lylat-configs) for 15 min: its pages go stale" }
          },
        ]
      },
    ]
  }
  mimir_ruler_rules_yml = yamlencode(local.mimir_ruler_rules)
}
