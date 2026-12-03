"""Monero mining dashboard (Services/xmr-mining.json), built by custom.py (imported there).

One xmr-<node> miner VM per Proxmox node (roots/miner-vms, ansible/xmrig.yml), mining on SupportXMR. Data, all
through json-exporter on mon01/02 (modules/services/monitoring/xmr.tf):

- job "supportxmr" (every 5 min): the pool's view per worker (supportxmr_worker_*: hashrate, last share) and for
  the wallet (supportxmr_miner_*: amount due/paid in atomic units, 1 XMR = 1e12), plus the network stats
  (supportxmr_network_difficulty / _block_reward). A 5-min scrape equals the lookback window, so every query
  reads the newest value with last_over_time(...[10m]);
- job "xmrig" (every minute): each miner's own API (/2/summary): xmrig_hashrate_10s/60s/15m, shares, pool
  connection (ping, failures, rejected), xmrig_build_threads{version, cpu, algo};
- job "coingecko" (every 5 min): coingecko_price_usd{coin="monero"};
- recording rules xmr:power_usd_per_kwh / xmr:power_watts from monitoring-config var xmr_power (hand-set).

All USD panels sit in the last row, collapsed by default (the owner doesn't want to see them unless he opens it).
"""
from custom import (Board, BLUE, MERGE, bargauge, dashboard, gauge, organize, override, q, stat, steps, table,
                    timeseries)
from theme import ERROR, OK, WARN_HIGH, INFO

W10 = "[10m]"
POOL_W = f"last_over_time(supportxmr_worker_hashrate{W10})"
DUE = f"last_over_time(supportxmr_miner_amount_due{W10}) / 1e12"
PAID = f"last_over_time(supportxmr_miner_amount_paid{W10}) / 1e12"
DIFF = f"scalar(last_over_time(supportxmr_network_difficulty{W10}))"
REWARD = f"scalar(last_over_time(supportxmr_network_block_reward{W10})) / 1e12"
POOL_FEE = 0.006  # SupportXMR PPLNS fee
PAYOUT = 0.1      # the wallet's payout threshold on SupportXMR (XMR)
# Expected XMR per day at the pool-reported hashrate: share of the network hashrate (difficulty / 120 s blocks)
# x 720 blocks/day x block reward = H x 86400 / difficulty x reward, minus the pool fee.
EXPECTED_DAY = f"sum({POOL_W}) * 86400 / {DIFF} * {REWARD} * {1 - POOL_FEE}"
# Label-less vectors for arithmetic: an empty price (job not scraped yet) gives no value instead of NaN.
PRICE = 'max(last_over_time(coingecko_price_usd{coin="monero"}[10m]))'
DUE_V = f"sum({DUE})"
PAID_V = f"sum({PAID})"
EARNED_1D = ("sum(last_over_time(supportxmr_miner_amount_due[10m]) + last_over_time(supportxmr_miner_amount_paid[10m]))"
             " - sum(last_over_time(supportxmr_miner_amount_due[10m] offset 1d)"
             " + last_over_time(supportxmr_miner_amount_paid[10m] offset 1d))")
# Vector on the left: with xmr_power unset the result is empty (the panel shows NEED_POWER), not NaN.
POWER_COST_DAY = "(xmr:power_watts / 1000 * 24 * scalar(xmr:power_usd_per_kwh))"
PVE_HOSTS = "fichina|macbeth|titania|zoness|fortuna|eldarad|venom|greatfox"

HS = "si:H/s"
XMR = "suffix: XMR"
USD = "currencyUSD"
NEED_XMRIG = "Needs the xmrig API on the miners (ansible/xmrig.yml http.host) + job xmrig"
NEED_PRICE = "Needs job coingecko (xmr.tf)"
NEED_POWER = "Not set: monitoring-config var xmr_power (usd_per_kwh, watts)"
NEED_HISTORY = "Needs a day of pool history"
SHARE_AGE = steps((OK, None), (WARN_HIGH, 600), (ERROR, 1800))


def xmr():
    b = Board()

    b.row("Fleet")
    b.add(stat("Hashrate (pool)", [q(f"sum({POOL_W})", instant=True)], unit=HS, decimals=1, thresholds=BLUE,
               graph=True, color_mode="value",
               desc="Sum of the workers' hashrate as SupportXMR sees it (its own average over the last minutes)."), 4, 4)
    b.add(stat("Hashrate (miners)", [q("sum(xmrig_hashrate_60s)", instant=True)], unit=HS, decimals=1,
               thresholds=BLUE, color_mode="value", no_value=NEED_XMRIG,
               desc="Sum of xmrig's own 60 s hashrate on every miner (job xmrig)."), 4, 4)
    b.add(stat("Workers sending shares",
               [q(f"count(time() - last_over_time(supportxmr_worker_last_share_timestamp_seconds{W10}) < 1800) "
                  "or vector(0)", instant=True)],
               thresholds=steps((ERROR, None), (WARN_HIGH, 1), (OK, 7)), color_mode="value",
               desc="Workers whose last share reached the pool in the last 30 min (8 miners; greatfox's is off "
                    "whenever greatfox is). Alert XmrWorkerNoShares."), 4, 4)
    b.add(stat("Unpaid balance", [q(DUE, instant=True)], unit=XMR, decimals=4, thresholds=BLUE,
               color_mode="value", graph=True, desc="Amount due on SupportXMR, paid out at 0.1 XMR."), 4, 4)
    b.add(gauge("Payout progress", [q(f"({DUE}) / {PAYOUT}", instant=True)], unit="percentunit", min_=0, max_=1,
                decimals=1, thresholds=steps((INFO, None)),
                desc=f"Unpaid balance / the {PAYOUT} XMR payout threshold."), 4, 4)
    b.add(stat("Next payout in", [q(f"clamp_min({PAYOUT} - {DUE_V}, 0) / ({EXPECTED_DAY}) * 86400", instant=True)],
               unit="dtdurations", thresholds=BLUE, color_mode="value",
               desc="Remaining amount to the payout threshold / expected XMR per day at the current pool "
                    "hashrate. An estimate: pool luck moves it by days."), 4, 4)

    b.add(stat("Expected per day", [q(EXPECTED_DAY, instant=True)], unit=XMR, decimals=5, thresholds=BLUE,
               color_mode="value",
               desc="Pool hashrate x 86400 / network difficulty x block reward, minus SupportXMR's 0.6 % fee. "
                    "What the hashrate should earn on average (no luck)."), 4, 4)
    b.add(stat("Earned last 24 h", [q(f"({EARNED_1D}) / 1e12", instant=True)], unit=XMR,
               decimals=5, thresholds=BLUE, color_mode="value", no_value=NEED_HISTORY,
               desc="Growth of (amount due + amount paid) over the last day: what the pool actually credited."),
          4, 4)
    b.add(stat("Paid out (all time)", [q(PAID, instant=True)], unit=XMR, decimals=4, thresholds=BLUE,
               color_mode="value"), 4, 4)
    b.add(stat("Pool share of network",
               [q(f"sum({POOL_W}) / ({DIFF} / 120)", instant=True)], unit="percentunit", decimals=5,
               thresholds=BLUE, color_mode="value",
               desc="Our hashrate / the Monero network hashrate (difficulty / 120 s block time)."), 4, 4)
    b.add(stat("Invalid shares (24 h)",
               [q(f"(sum(increase(supportxmr_miner_invalid_shares[1d])) or vector(0)) + "
                  "(sum(increase(xmrig_pool_rejected[1d])) or vector(0))", instant=True)],
               thresholds=steps((OK, None), (ERROR, 1)), color_mode="value",
               desc="Shares the pool rejected (pool count + xmrig's rejected counter). Alert XmrInvalidShares."), 4, 4)
    b.add(stat("Firing Xmr alerts", [q('count(ALERTS{alertname=~"Xmr.*", alertstate="firing"}) or vector(0)',
                                       instant=True)],
               thresholds=steps((OK, None), (WARN_HIGH, 1)), color_mode="background",
               desc="XmrWorkerNoShares, XmrHashrateLow, XmrInvalidShares, XmrPoolStatsMissing (xmr.tf). Nobody "
                    "is paged: Alertmanager's receiver is null."), 4, 4)

    b.row("Hashrate")
    b.add(timeseries("Hashrate per miner (xmrig, 60 s)", [q("max by (worker) (xmrig_hashrate_60s)", "{{worker}}")],
                     unit=HS, stack=True, fill=40, no_value=NEED_XMRIG,
                     desc="Each miner's own 60 s average, stacked: the top line is the fleet total."), 12, 9)
    b.add(timeseries("Pool vs miners",
                     [q(f"sum({POOL_W})", "pool (SupportXMR)"), q("sum(xmrig_hashrate_15m)", "miners (xmrig 15 min)"),
                      q("avg_over_time(sum(xmrig_hashrate_60s)[1d:5m])", "miners, 1 d average")],
                     unit=HS, fill=0,
                     overrides=[override("miners, 1 d average", {"custom.lineStyle": {"fill": "dash", "dash": [10, 10]}})],
                     desc="The pool estimates our hashrate from submitted shares, so it scatters around what the "
                          "miners report; a lasting gap means lost or rejected shares."), 12, 9)
    b.add(bargauge("Share of the fleet", [q(f"max by (worker) ({POOL_W}) / scalar(sum({POOL_W}))", "{{worker}}",
                                            instant=True)],
                   unit="percentunit", min_=0, max_=0.4, decimals=1, thresholds=steps((INFO, None)),
                   desc="Each worker's part of the pool-reported total (bigger hosts get more vCPUs: half of each "
                        "node's cores, roots/miner-vms)."), 8, 8)
    b.add(table("Miners", [
        q(f"max by (worker) ({POOL_W})", table=True),
        q("max by (worker) (xmrig_hashrate_15m)", table=True),
        q(f"time() - max by (worker) (last_over_time(supportxmr_worker_last_share_timestamp_seconds{W10}))",
          table=True),
        q("max by (worker) (xmrig_uptime_seconds)", table=True),
        q("max by (worker) (xmrig_pool_accepted)", table=True),
        q("max by (worker) (xmrig_pool_rejected)", table=True),
        q("max by (worker) (xmrig_pool_ping_ms)", table=True),
        q("max by (worker, version, cpu) (xmrig_build_threads)", table=True),
    ], sort="Worker", transformations=[MERGE, organize(exclude=["Time"], rename={
        "worker": "Worker", "Value #A": "Pool H/s", "Value #B": "xmrig H/s (15 min)", "Value #C": "Last share",
        "Value #D": "Uptime", "Value #E": "Accepted", "Value #F": "Rejected", "Value #G": "Pool ping",
        "Value #H": "Threads", "version": "xmrig", "cpu": "CPU"},
        order=["Worker", "Pool H/s", "xmrig H/s (15 min)", "Last share", "Uptime", "Accepted", "Rejected",
               "Pool ping", "Threads", "xmrig", "CPU"])],
        overrides=[override("Pool H/s", {"unit": HS, "decimals": 0}),
                   override("xmrig H/s (15 min)", {"unit": HS, "decimals": 0}),
                   override("Last share", {"unit": "s", "decimals": 0, "thresholds": SHARE_AGE,
                                           "custom.cellOptions": {"type": "color-text"}}),
                   override("Uptime", {"unit": "dtdurations"}),
                   override("Rejected", {"thresholds": steps((OK, None), (ERROR, 1)),
                                         "custom.cellOptions": {"type": "color-text"}}),
                   override("Pool ping", {"unit": "ms"})],
        desc="Pool view (hashrate, last share) next to each miner's xmrig API (since its last restart: "
             "uptime, accepted/rejected shares, ping to pool.supportxmr.com:443)."), 16, 8)

    b.row("Health")
    b.add(timeseries("Time since last share",
                     [q(f"time() - max by (worker) (last_over_time(supportxmr_worker_last_share_timestamp_seconds{W10}))",
                        "{{worker}}")],
                     unit="s", fill=0, thresholds=SHARE_AGE,
                     desc="Seconds since each worker's last share reached the pool (a share every ~30 s per "
                          "miner at the current difficulty). XmrWorkerNoShares fires above 30 min."), 8, 8)
    b.add(timeseries("Pool ping", [q("max by (worker) (xmrig_pool_ping_ms)", "{{worker}}")], unit="ms", fill=0,
                     no_value=NEED_XMRIG, desc="xmrig's round trip to the pool."), 8, 8)
    b.add(timeseries("Pool trouble (per hour)",
                     [q("sum by (worker) (increase(xmrig_pool_failures[1h])) > 0", "failures {{worker}}"),
                      q("sum by (worker) (increase(xmrig_pool_rejected[1h])) > 0", "rejected {{worker}}"),
                      q("increase(supportxmr_miner_invalid_shares[1h]) > 0", "invalid (pool)")],
                     fill=0, draw="bars", no_value="No pool failures or rejected shares in range",
                     desc="Reconnects to the pool (xmrig connection failures), shares the pool rejected."), 8, 8)

    b.row("Cost to the lab")
    b.add(timeseries("Proxmox host CPU busy",
                     [q(f'1 - avg by (host) (rate(node_cpu_seconds_total{{job="node", mode="idle", host=~"{PVE_HOSTS}"}}'
                        '[$__rate_interval]))', "{{host}}")],
                     unit="percentunit", min_=0, max_=1, fill=0,
                     desc="Whole-host CPU use. Each miner VM gets half of its node's cores (xmrig at nice 10 "
                          "inside the VM, but the host scheduler doesn't know that)."), 8, 8)
    b.add(timeseries("etcd WAL fsync (lylat-k8s)",
                     [q('sum by (instance) (rate(etcd_disk_wal_fsync_duration_seconds_sum{job="k8s-etcd"}[$__rate_interval]))'
                        ' / sum by (instance) (rate(etcd_disk_wal_fsync_duration_seconds_count{job="k8s-etcd"}[$__rate_interval]))',
                        "avg {{instance}}"),
                      q('histogram_quantile(0.99, sum by (le) (rate(etcd_disk_wal_fsync_duration_seconds_bucket{job="k8s-etcd"}[$__rate_interval])))',
                        "p99 (all)")],
                     unit="s", fill=0,
                     desc="etcd's disk sync time on the control planes: the first thing to suffer when the hosts "
                          "are busy. Healthy is a few ms; leader elections start near a second."), 8, 8)
    b.add(timeseries("Ceph OSD commit latency",
                     [q("avg(ceph_osd_commit_latency_ms)", "avg"), q("max(ceph_osd_commit_latency_ms)", "worst OSD")],
                     unit="ms", fill=0,
                     desc="Ceph OSD daemons run on the same hosts as the miners."), 8, 8)

    # Collapsed: the owner opens it when he wants to see dollars.
    b.row("USD (collapsed on purpose)", collapsed=True)
    b.add(stat("XMR price", [q(PRICE, instant=True)], unit=USD, decimals=2,
               thresholds=BLUE, color_mode="value", graph=True, no_value=NEED_PRICE,
               desc="CoinGecko public API, every 5 min (job coingecko)."), 4, 4)
    b.add(stat("Unpaid balance", [q(f"{DUE_V} * {PRICE}", instant=True)], unit=USD, decimals=2, thresholds=BLUE,
               color_mode="value", no_value=NEED_PRICE), 4, 4)
    b.add(stat("Expected per day", [q(f"({EXPECTED_DAY}) * {PRICE}", instant=True)], unit=USD, decimals=2,
               thresholds=BLUE, color_mode="value", no_value=NEED_PRICE), 4, 4)
    b.add(stat("Power cost per day", [q(POWER_COST_DAY,
                                        instant=True)],
               unit=USD, decimals=2, thresholds=steps((WARN_HIGH, None)), color_mode="value", no_value=NEED_POWER,
               desc="xmr_power.watts / 1000 x 24 h x xmr_power.usd_per_kwh (monitoring-config; hand-set, "
                    "recorded as xmr:power_*)."), 4, 4)
    b.add(stat("Net per day",
               [q(f"({EXPECTED_DAY}) * {PRICE} - {POWER_COST_DAY}", instant=True)], unit=USD, decimals=2,
               thresholds=steps((ERROR, None), (OK, 0)), color_mode="background", no_value=NEED_POWER,
               desc="Expected earnings at today's price minus the power cost."), 4, 4)
    b.add(stat("Paid out, at today's price", [q(f"{PAID_V} * {PRICE}", instant=True)], unit=USD, decimals=2,
               thresholds=BLUE, color_mode="value", no_value=NEED_PRICE), 4, 4)
    b.add(timeseries("Per day: expected earnings vs power cost",
                     [q(f"({EXPECTED_DAY}) * {PRICE}", "expected earnings"),
                      q(POWER_COST_DAY, "power cost")],
                     unit=USD, fill=10, no_value=NEED_PRICE,
                     overrides=[override("power cost", {"color": {"mode": "fixed", "fixedColor": WARN_HIGH}})]), 12, 8)
    b.add(timeseries("XMR price", [q('last_over_time(coingecko_price_usd{coin="monero"}[10m])', "XMR/USD")],
                     unit=USD, fill=10, no_value=NEED_PRICE), 12, 8)

    return dashboard("xmr-mining", "Monero mining",
                     "xmr-<node> miner VMs on SupportXMR: pool and xmrig stats, payout, what it costs the lab. "
                     "USD row collapsed by default.", b, tags=("xmr",), time_from="now-24h")


DASHBOARDS = {"Services/xmr-mining.json": xmr}
