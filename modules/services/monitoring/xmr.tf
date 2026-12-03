# Monero mining stats (roots/miner-vms, ansible/xmrig.yml) from the SupportXMR pool's public JSON API.
#
# Prometheus only reads its own text format, so a web API is scraped through an exporter, the same way as
# blackbox: Prometheus calls json-exporter:7979/probe?module=<m>&target=<API URL>, the exporter fetches the URL
# and turns JSON fields into metrics using the module's JSONPaths (xmr_exporter_config below).
# One target per worker (/stats/<worker>): the API's /stats/allWorkers sometimes returns only the total.
# The pool's amounts are atomic units: 1 XMR = 1e12.
# Scraped every 5 minutes, which is as long as Prometheus' lookback window: a plain instant query can find no
# sample right before the next scrape, so the rules read the newest value with last_over_time(...[10m]).
locals {
  xmr_enabled = var.supportxmr != null
  xmr_api     = local.xmr_enabled ? "https://www.supportxmr.com/api/miner/${var.supportxmr.wallet}" : null

  xmr_exporter_config = yamlencode({
    modules = {
      # /stats: the wallet's totals.
      miner = {
        metrics = [{
          name = "supportxmr_miner"
          type = "object"
          path = "{ $ }"
          help = "SupportXMR totals for the wallet (amounts in atomic units, 1 XMR = 1e12)"
          values = {
            hashrate       = "{ .hash }"
            amount_due     = "{ .amtDue }"
            amount_paid    = "{ .amtPaid }"
            valid_shares   = "{ .validShares }"
            invalid_shares = "{ .invalidShares }"
          }
        }]
      }
      # /stats/<worker>: one worker.
      worker = {
        metrics = [{
          name   = "supportxmr_worker"
          type   = "object"
          path   = "{ $ }"
          help   = "SupportXMR stats of one worker"
          labels = { worker = "{ .identifer }" } # sic: the API spells it identifer
          values = {
            hashrate                     = "{ .hash }"
            last_share_timestamp_seconds = "{ .lts }"
            valid_shares                 = "{ .validShares }"
          }
        }]
      }
    }
  })

  # Renders as:
  #   - job_name: supportxmr
  #     metrics_path: /probe
  #     static_configs:
  #       - targets: [https://www.supportxmr.com/api/miner/<wallet>/stats]
  #         labels: {__param_module: miner, instance: supportxmr, host: supportxmr}
  #       - targets: [https://www.supportxmr.com/api/miner/<wallet>/stats/xmr-venom]
  #         labels: {__param_module: worker, instance: xmr-venom, host: xmr-venom}
  #     relabel_configs:
  #       - {source_labels: [__address__], target_label: __param_target}   # the API URL becomes ?target=
  #       - {target_label: __address__, replacement: json-exporter:7979}   # and the exporter is what's scraped
  xmr_scrape_configs = local.xmr_enabled ? [{
    job_name        = "supportxmr"
    scrape_interval = "5m" # trends and alerts only need this; be polite to a free API
    scrape_timeout  = "30s"
    metrics_path    = "/probe"
    static_configs = concat(
      [{ targets = ["${local.xmr_api}/stats"], labels = { __param_module = "miner", instance = "supportxmr", host = "supportxmr" } }],
      [for w in var.supportxmr.workers : { targets = ["${local.xmr_api}/stats/${w}"], labels = { __param_module = "worker", instance = w, host = w } }],
    )
    relabel_configs = [
      { source_labels = ["__address__"], target_label = "__param_target" },
      { target_label = "__address__", replacement = "json-exporter:7979" },
    ]
  }] : []

  xmr_rules = local.xmr_enabled ? [{
    name = "xmr"
    rules = [
      {
        # A host that is down (greatfox is often powered off on purpose) takes its miner with it: not alerted.
        alert       = "XmrWorkerNoShares"
        expr        = "time() - last_over_time(supportxmr_worker_last_share_timestamp_seconds[10m]) > 1800 unless on (worker) label_replace(up{job=\"node\"} == 0, \"worker\", \"xmr-$1\", \"host\", \"(.+)\")"
        for         = "5m"
        labels      = { severity = "warning" }
        annotations = { summary = "Miner {{ $labels.worker }} sent no share to SupportXMR for {{ $value | humanizeDuration }}" }
      },
      {
        alert       = "XmrHashrateLow"
        expr        = "last_over_time(supportxmr_miner_hashrate[10m]) < 0.7 * avg_over_time(supportxmr_miner_hashrate[1d])"
        for         = "30m"
        labels      = { severity = "warning" }
        annotations = { summary = "Total Monero hashrate is {{ $value | humanize }}H/s, under 70% of the last day's average" }
      },
      {
        alert       = "XmrInvalidShares"
        expr        = "increase(supportxmr_miner_invalid_shares[1h]) > 0"
        labels      = { severity = "warning" }
        annotations = { summary = "SupportXMR rejected {{ $value }} shares in the last hour (unstable miner or wrong algo?)" }
      },
      {
        alert       = "XmrPoolStatsMissing"
        expr        = "absent_over_time(supportxmr_miner_hashrate[15m])"
        for         = "15m"
        labels      = { severity = "warning" }
        annotations = { summary = "No SupportXMR stats for 30 minutes: is the pool API down, or json-exporter on the monitoring VMs?" }
      },
    ]
  }] : []

  xmr_unit = local.xmr_enabled ? templatefile("${path.module}/templates/json-exporter.container.tftpl", { image = var.images.json_exporter }) : null

  xmr_files = local.xmr_enabled ? [
    { path = "${local.backend_conf}/json-exporter/config.yml", content = local.xmr_exporter_config, units = ["json-exporter"], restart = true },
  ] : []
}
