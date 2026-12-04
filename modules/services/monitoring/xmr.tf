# Monero mining stats (roots/miner-vms, ansible/xmrig.yml) from the SupportXMR pool's public JSON API.
#
# Prometheus only reads its own text format, so a web API is scraped through an exporter, the same way as
# blackbox: Prometheus calls json-exporter:7979/probe?module=<m>&target=<API URL>, the exporter fetches the URL
# and turns JSON fields into metrics using the module's JSONPaths (xmr_exporter_config below).
# One target per worker (/stats/<worker>): the API's /stats/allWorkers sometimes returns only the total.
# The pool's amounts are atomic units: 1 XMR = 1e12.
# Scraped every 5 minutes, which is as long as Prometheus' lookback window: a plain instant query can find no
# sample right before the next scrape, so the rules read the newest value with last_over_time(...[10m]).
# Also through json-exporter: the pool's network stats (difficulty, block reward: expected XMR/day), CoinGecko's
# XMR/USD price (job coingecko) and each miner's own xmrig API (job xmrig, /2/summary every minute with a bearer
# token). The dashboard is Services/xmr-mining.json (dashboards/xmr.py); its USD row is collapsed by default.
locals {
  xmr_enabled   = var.supportxmr != null
  xmr_api       = local.xmr_enabled ? "https://www.supportxmr.com/api/miner/${var.supportxmr.wallet}" : null
  xmrig         = local.xmr_enabled ? var.supportxmr.xmrig : null
  xmr_price     = local.xmr_enabled ? var.supportxmr.price : false
  xmr_power     = local.xmr_enabled ? var.supportxmr.power : null
  xmr_price_url = "https://api.coingecko.com/api/v3/simple/price?ids=monero&vs_currencies=usd"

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
      # /api/network/stats: the Monero network (for the expected XMR/day: hashrate x 86400 / difficulty x reward).
      network = {
        metrics = [{
          name = "supportxmr_network"
          type = "object"
          path = "{ $ }"
          help = "Monero network stats from SupportXMR (block_reward in atomic units)"
          values = {
            difficulty   = "{ .difficulty }"
            height       = "{ .height }"
            block_reward = "{ .value }"
          }
        }]
      }
      # CoinGecko's public simple-price API: {"monero": {"usd": 378.98}}.
      price = {
        metrics = [{
          name   = "coingecko_price"
          type   = "object"
          path   = "{ .monero }"
          help   = "Coin price from CoinGecko's public API"
          labels = { coin = "monero" } # static label
          values = { usd = "{ .usd }" }
        }]
      }
      # xmrig's own HTTP API (/2/summary) on each miner VM: hashrate windows, shares, pool connection.
      xmrig = {
        # The token is a file (xmrig_token_file below): json-exporter logs its whole config at startup.
        http_client_config = { authorization = { type = "Bearer", credentials_file = "/etc/json_exporter/xmrig.token" } }
        metrics = [
          {
            name   = "xmrig"
            type   = "object"
            path   = "{ $ }"
            help   = "xmrig /2/summary of one miner"
            labels = { worker = "{ .worker_id }" }
            values = {
              hashrate_10s           = "{ .hashrate.total[0] }"
              hashrate_60s           = "{ .hashrate.total[1] }"
              hashrate_15m           = "{ .hashrate.total[2] }"
              hashrate_highest       = "{ .hashrate.highest }"
              uptime_seconds         = "{ .uptime }"
              shares_good            = "{ .results.shares_good }"
              shares_total           = "{ .results.shares_total }"
              hashes_total           = "{ .results.hashes_total }"
              best_share             = "{ .results.best[0] }"
              difficulty             = "{ .results.diff_current }"
              avg_share_time_seconds = "{ .results.avg_time }"
              pool_ping_ms           = "{ .connection.ping }"
              pool_uptime_seconds    = "{ .connection.uptime }"
              pool_failures          = "{ .connection.failures }"
              pool_accepted          = "{ .connection.accepted }"
              pool_rejected          = "{ .connection.rejected }"
              load1                  = "{ .resources.load_average[0] }"
              memory_free_bytes      = "{ .resources.memory.free }"
            }
          },
          {
            name   = "xmrig_build"
            type   = "object"
            path   = "{ $ }"
            help   = "xmrig version, CPU and algorithm (labels) with the thread count as value"
            labels = { worker = "{ .worker_id }", version = "{ .version }", cpu = "{ .cpu.brand }", algo = "{ .algo }" }
            values = { threads = "{ .cpu.threads }" }
          },
        ]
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
  xmr_scrape_configs = !local.xmr_enabled ? [] : concat([{
    job_name        = "supportxmr"
    scrape_interval = "5m" # trends and alerts only need this; be polite to a free API
    scrape_timeout  = "30s"
    metrics_path    = "/probe"
    static_configs = concat(
      [{ targets = ["${local.xmr_api}/stats"], labels = { __param_module = "miner", instance = "supportxmr", host = "supportxmr" } }],
      [{ targets = ["https://www.supportxmr.com/api/network/stats"], labels = { __param_module = "network", instance = "network", host = "supportxmr" } }],
      [for w in var.supportxmr.workers : { targets = ["${local.xmr_api}/stats/${w}"], labels = { __param_module = "worker", instance = w, host = w } }],
    )
    relabel_configs = [
      { source_labels = ["__address__"], target_label = "__param_target" },
      { target_label = "__address__", replacement = "json-exporter:7979" },
    ]
    }], local.xmr_price ? [{
    # XMR/USD for the dashboard's collapsed USD row. Free API without a key: every 5 minutes from both replicas.
    job_name        = "coingecko"
    scrape_interval = "5m"
    scrape_timeout  = "30s"
    metrics_path    = "/probe"
    static_configs  = [{ targets = [local.xmr_price_url], labels = { __param_module = "price", instance = "coingecko", host = "coingecko" } }]
    relabel_configs = [
      { source_labels = ["__address__"], target_label = "__param_target" },
      { target_label = "__address__", replacement = "json-exporter:7979" },
    ]
    }] : [], local.xmrig != null ? [{
    # Each miner's xmrig API (ansible/xmrig.yml binds it to the VM's management address with a bearer token).
    job_name        = "xmrig"
    scrape_interval = "1m"
    scrape_timeout  = "15s"
    metrics_path    = "/probe"
    static_configs = [for w in var.supportxmr.workers : {
      targets = ["http://${local.xmrig.addresses[w]}:${local.xmrig.port}/2/summary"]
      labels  = { __param_module = "xmrig", instance = w, host = w }
    } if contains(keys(local.xmrig.addresses), w)]
    relabel_configs = [
      { source_labels = ["__address__"], target_label = "__param_target" },
      { target_label = "__address__", replacement = "json-exporter:7979" },
    ]
  }] : [])

  xmr_rules = local.xmr_enabled ? [{
    name = "xmr"
    rules = concat([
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
      ], local.xmr_power == null ? [] : [
      # Hand-set inputs of the dashboard's USD row (monitoring-config xmr_power), recorded so history keeps old values.
      { record = "xmr:power_usd_per_kwh", expr = "vector(${local.xmr_power.usd_per_kwh})" },
      { record = "xmr:power_watts", expr = "vector(${local.xmr_power.watts})" },
    ])
  }] : []

  # json-exporter serves both xmr.tf and pbs.tf: one container, their modules merged into one config.
  json_exporter_enabled = local.xmr_enabled || local.pbs_enabled
  json_exporter_unit    = local.json_exporter_enabled ? templatefile("${path.module}/templates/json-exporter.container.tftpl", { image = var.images.json_exporter }) : null
  json_exporter_config = yamlencode({ modules = merge(
    local.xmr_enabled ? yamldecode(local.xmr_exporter_config).modules : null,
    local.pbs_json_modules,
  ) })

  json_exporter_files = concat(
    local.json_exporter_enabled ? [{ path = "${local.backend_conf}/json-exporter/config.yml", content = local.json_exporter_config, units = ["json-exporter"], restart = true }] : [],
    local.xmrig == null ? [] : [
      { path = "${local.backend_conf}/json-exporter/xmrig.token", mode = "0600", owner = "65534:65534", content = var.xmrig_token, units = ["json-exporter"], restart = true },
    ],
    local.pbs_token_file, # pbs.tf
  )
}
