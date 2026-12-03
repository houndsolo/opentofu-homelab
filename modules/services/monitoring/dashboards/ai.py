"""Local AI dashboard (Services/local-ai.json), built by custom.py (imported there).

The GPU hosts with llama.cpp (hand-built; exporters from ansible/local-ai.yml, jobs in
modules/services/monitoring/ai.tf):

- job "llama-server" (15 s): each host's llama-server --metrics (counters reset when the container restarts):
  llamacpp:prompt_tokens_total / prompt_seconds_total (prompt processing), tokens_predicted_total /
  tokens_predicted_seconds_total (generation), prompt_tokens_cached_total, requests_processing / requests_deferred,
  n_tokens_max (largest context so far). Labels host, model, gpu;
- job "nvidia-gpu" (15 s): nvidia_gpu_exporter on v100 and rx3080 (nvidia_smi_*, per uuid);
- job "node", role "ai": node_exporter; the RX 6800 XT's numbers come from its drm collector (node_drm_gpu_busy_percent,
  node_drm_memory_vram_*) and hwmon (amdgpu: power1 = average power, temp1 edge / temp2 junction / temp3 memory);
- job "hermes": hermes01's usage exporter (services-config hermes.tf): hermes_model_*_total by profile, model,
  provider and local="true|false" (a local AI host or a cloud API), hermes_sessions_total.
"""
from custom import (Board, BLUE, MERGE, bargauge, dashboard, organize, override, q, stat, steps, table, timeseries)
from theme import ERROR, OK, WARN_HIGH, INFO

AI = 'job="node", role="ai"'
# amdgpu hwmon series: join on the chip name, the chip label itself is a PCI path.
AMD_CHIP = '* on (instance, chip) group_left node_hwmon_chip_names{chip_name="amdgpu"}'
GPU_BUSY = (f"max by (host) (nvidia_smi_utilization_gpu_ratio) or "
            f"max by (host) (node_drm_gpu_busy_percent{{{AI}}}) / 100")
VRAM_USED = (f"max by (host) (nvidia_smi_memory_used_bytes) or "
             f"max by (host) (node_drm_memory_vram_used_bytes{{{AI}}})")
VRAM_TOTAL = (f"max by (host) (nvidia_smi_memory_total_bytes) or "
              f"max by (host) (node_drm_memory_vram_size_bytes{{{AI}}})")
GPU_WATTS = (f"sum by (host) (nvidia_smi_power_draw_watts) or "
             f'sum by (host) (node_hwmon_power_average_watt{{{AI}}} {AMD_CHIP})')
GPU_TEMP = (f"max by (host) (nvidia_smi_temperature_gpu) or "
            f'max by (host) (node_hwmon_temp_celsius{{{AI}, sensor="temp1"}} {AMD_CHIP})')
GPU_HOT = steps((OK, None), (WARN_HIGH, 75), (ERROR, 85))

# llama-server rates per host
GEN_TPS = ('sum by (host) (rate(llamacpp:tokens_predicted_total[$__rate_interval])) / '
           'sum by (host) (rate(llamacpp:tokens_predicted_seconds_total[$__rate_interval]))')
PROMPT_TPS = ('sum by (host) (rate(llamacpp:prompt_tokens_total[$__rate_interval])) / '
              'sum by (host) (rate(llamacpp:prompt_seconds_total[$__rate_interval]))')
# Share of wall time spent working: prompt + generation seconds per second.
BUSY = ('sum by (host) (rate(llamacpp:prompt_seconds_total[$__rate_interval]) + '
        'rate(llamacpp:tokens_predicted_seconds_total[$__rate_interval]))')

TOK = "short"
NEED_HERMES = "Needs job hermes (hermes01's hermes-usage-exporter, services-config hermes.tf)"
NEED_LOAD = "No requests in range"


def hourly(expr, legend):
    """A target stepped by the hour, so each bar is one hour's increase."""
    t = q(expr, legend)
    t["interval"] = "1h"
    return t


def tokens(expr_by, window):
    """Input + cache-read + output tokens over a window, grouped by the given labels."""
    return (f"sum by ({expr_by}) (increase(hermes_model_input_tokens_total[{window}]) + "
            f"increase(hermes_model_cache_read_tokens_total[{window}]) + "
            f"increase(hermes_model_output_tokens_total[{window}]))")


def ai():
    b = Board()

    b.row("Now")
    b.add(stat("llama-servers up", [q('sum(up{job="llama-server"}) or vector(0)', instant=True)],
               thresholds=steps((ERROR, None), (WARN_HIGH, 1), (OK, 3)), color_mode="value",
               desc="llama-server /metrics answering, of the 3 hosts. Alert LlamaServerDown after 10 min."), 4, 4)
    b.add(stat("Requests running", [q('sum(llamacpp:requests_processing) or vector(0)', instant=True)],
               thresholds=steps((INFO, None)), color_mode="value", graph=True,
               desc="Requests being processed right now, all hosts (each server has one slot: --parallel 1)."), 4, 4)
    b.add(stat("Requests queued", [q('sum(llamacpp:requests_deferred) or vector(0)', instant=True)],
               thresholds=steps((OK, None), (WARN_HIGH, 1)), color_mode="value",
               desc="Requests waiting for the slot (deferred)."), 4, 4)
    b.add(stat("GPU power now", [q(f"sum({GPU_WATTS})", instant=True)], unit="watt", decimals=0,
               thresholds=BLUE, color_mode="value", graph=True,
               desc="All three GPUs: nvidia-smi power.draw and the amdgpu average power."), 4, 4)
    b.add(stat("Local tokens (24 h)",
               [q(f'sum(increase(llamacpp:prompt_tokens_total[1d]) + increase(llamacpp:tokens_predicted_total[1d]))',
                  instant=True)],
               unit=TOK, decimals=1, thresholds=BLUE, color_mode="value",
               desc="Prompt + generated tokens the llama-servers processed in the last day (all clients: Hermes, "
                    "Open WebUI, ...). Prompt tokens served from llama.cpp's cache aren't counted."), 4, 4)
    b.add(stat("Cloud cost (24 h, est.)",
               [q('sum(increase(hermes_model_estimated_cost_usd_total{local="false"}[1d]))', instant=True)],
               unit="currencyUSD", decimals=2, thresholds=steps((INFO, None)), color_mode="value",
               no_value=NEED_HERMES,
               desc="Hermes' own cost estimate for cloud models (Anthropic, OpenAI) over the last day; local "
                    "models cost 0 here (see the energy panels)."), 4, 4)

    b.row("GPUs")
    b.add(timeseries("GPU busy", [q(GPU_BUSY, "{{host}}")], unit="percentunit", min_=0, max_=1, fill=10,
                     desc="nvidia-smi utilization.gpu; amdgpu gpu_busy_percent (drm collector)."), 8, 8)
    b.add(timeseries("GPU power", [q(GPU_WATTS, "{{host}}")], unit="watt", fill=10, stack=True,
                     desc="Stacked: the top line is all three cards. Limits: V100 250 W, 3080 280 W."), 8, 8)
    b.add(timeseries("GPU temperature", [q(GPU_TEMP, "{{host}}")], unit="celsius", fill=0, thresholds=GPU_HOT,
                     desc="NVIDIA core temperature; the 6800 XT's edge sensor (junction runs ~10-20 C higher). "
                          "Alert GpuTemperatureHigh above 85 C for 10 min."), 8, 8)
    b.add(bargauge("VRAM used", [q(f"({VRAM_USED}) / ({VRAM_TOTAL})", "{{host}}", instant=True)],
                   unit="percentunit", min_=0, max_=1, decimals=0,
                   thresholds=steps((OK, None), (WARN_HIGH, 0.9), (ERROR, 0.98)),
                   desc="Mostly the loaded model and its context cache: stays high while a model is loaded."), 8, 7)
    b.add(table("GPUs", [
        q('max by (host, gpu, model) (up{job="llama-server"})', table=True),
        q(GPU_BUSY, table=True),
        q(VRAM_USED, table=True),
        q(VRAM_TOTAL, table=True),
        q(GPU_WATTS, table=True),
        q(GPU_TEMP, table=True),
    ], sort="Host", transformations=[MERGE, organize(exclude=["Time"], rename={
        "host": "Host", "gpu": "GPU", "model": "Model", "Value #A": "Server", "Value #B": "Busy",
        "Value #C": "VRAM used", "Value #D": "VRAM", "Value #E": "Power", "Value #F": "Temp"},
        order=["Host", "GPU", "Model", "Server", "Busy", "VRAM used", "VRAM", "Power", "Temp"])],
        overrides=[override("Server", {"mappings": [{"type": "value", "options": {
                       "1": {"text": "up", "color": OK}, "0": {"text": "down", "color": ERROR}}}],
                       "custom.cellOptions": {"type": "color-text"}}),
                   override("Busy", {"unit": "percentunit", "decimals": 0}),
                   override("VRAM used", {"unit": "bytes", "decimals": 1}),
                   override("VRAM", {"unit": "bytes", "decimals": 0}),
                   override("Power", {"unit": "watt", "decimals": 0}),
                   override("Temp", {"unit": "celsius", "decimals": 0, "thresholds": GPU_HOT,
                                     "custom.cellOptions": {"type": "color-text"}})]), 16, 7)

    b.row("llama-server")
    b.add(timeseries("Generation speed", [q(GEN_TPS, "{{host}}")], unit="tok/s", fill=0, no_value=NEED_LOAD,
                     desc="Generated tokens per second of generation time (llama.cpp's own timing), averaged "
                          "over the step: what one request sees, not the throughput."), 8, 8)
    b.add(timeseries("Prompt processing speed", [q(PROMPT_TPS, "{{host}}")], unit="tok/s", fill=0,
                     no_value=NEED_LOAD,
                     desc="Prompt tokens per second of prompt-processing time (prefill). Long agent prompts make "
                          "this the bigger part of a request's time."), 8, 8)
    b.add(timeseries("Busy time", [q(BUSY, "{{host}}")], unit="percentunit", min_=0, max_=1, fill=20,
                     desc="Seconds spent on prompts + generation per second: 100 % = the slot never idled."), 8, 8)
    b.add(timeseries("Tokens per minute",
                     [q('sum by (host) (rate(llamacpp:prompt_tokens_total[$__rate_interval])) * 60', "prompt {{host}}"),
                      q('sum by (host) (rate(llamacpp:tokens_predicted_total[$__rate_interval])) * 60',
                        "generated {{host}}")],
                     unit=TOK, fill=10, no_value=NEED_LOAD,
                     desc="Tokens processed per minute (all clients)."), 12, 8)
    b.add(table("Since each server's last restart", [
        q('max by (host, model) (llamacpp:prompt_tokens_total)', table=True),
        q('max by (host, model) (llamacpp:prompt_tokens_cached_total)', table=True),
        q('max by (host, model) (llamacpp:tokens_predicted_total)', table=True),
        q('max by (host, model) (llamacpp:n_tokens_max)', table=True),
        q('max by (host, model) (llamacpp:tokens_predicted_total) / max by (host, model) '
          '(llamacpp:tokens_predicted_seconds_total)', table=True),
        q('max by (host, model) (llamacpp:prompt_tokens_total) / max by (host, model) '
          '(llamacpp:prompt_seconds_total)', table=True),
    ], sort="Host", transformations=[MERGE, organize(exclude=["Time"], rename={
        "host": "Host", "model": "Model", "Value #A": "Prompt tokens", "Value #B": "Cached prompt tokens",
        "Value #C": "Generated tokens", "Value #D": "Largest context", "Value #E": "Avg gen tok/s",
        "Value #F": "Avg prompt tok/s"},
        order=["Host", "Model", "Prompt tokens", "Cached prompt tokens", "Generated tokens", "Largest context",
               "Avg gen tok/s", "Avg prompt tok/s"])],
        overrides=[override("Prompt tokens", {"unit": TOK}), override("Cached prompt tokens", {"unit": TOK}),
                   override("Generated tokens", {"unit": TOK}), override("Largest context", {"unit": TOK}),
                   override("Avg gen tok/s", {"decimals": 1}), override("Avg prompt tok/s", {"decimals": 0})],
        desc="llama-server's counters start at 0 when its container restarts."), 12, 8)

    b.row("Hermes usage (local vs cloud)")
    b.add(stat("Local share of tokens (7 d)",
               [q('sum(increase(hermes_model_input_tokens_total{local="true"}[7d]) + '
                  'increase(hermes_model_cache_read_tokens_total{local="true"}[7d]) + '
                  'increase(hermes_model_output_tokens_total{local="true"}[7d])) / '
                  f'sum({tokens("local", "7d")})', instant=True)],
               unit="percentunit", decimals=1, thresholds=steps((INFO, None)), color_mode="value",
               no_value=NEED_HERMES,
               desc="Hermes tokens (input + cache reads + output) that went to local models, last 7 days."), 6, 4)
    b.add(stat("Hermes API calls (24 h)", [q('sum(increase(hermes_model_api_calls_total[1d]))', instant=True)],
               decimals=0, thresholds=BLUE, color_mode="value", no_value=NEED_HERMES), 6, 4)
    b.add(stat("Cloud cost (7 d, est.)",
               [q('sum(increase(hermes_model_estimated_cost_usd_total{local="false"}[7d]))', instant=True)],
               unit="currencyUSD", decimals=2, thresholds=steps((INFO, None)), color_mode="value",
               no_value=NEED_HERMES), 6, 4)
    b.add(stat("Sessions (24 h)", [q('sum(increase(hermes_sessions_total[1d]))', instant=True)], decimals=0,
               thresholds=BLUE, color_mode="value", no_value=NEED_HERMES,
               desc="New Hermes sessions (CLI, Matrix, cron, subagents), all profiles."), 6, 4)
    b.add(timeseries("Tokens per hour by model",
                     [hourly(tokens("model", "1h"), "{{model}}")], unit=TOK, stack=True, fill=40, draw="bars",
                     no_value=NEED_HERMES,
                     desc="Input + cache reads + output per hour. Cloud models read most of their prompt from "
                          "the provider's cache (cheap but still tokens)."), 12, 9)
    b.add(timeseries("Estimated cloud cost per hour",
                     [hourly('sum by (model) (increase(hermes_model_estimated_cost_usd_total{local="false"}[1h])) > 0',
                             "{{model}}")],
                     unit="currencyUSD", stack=True, fill=40, draw="bars", no_value=NEED_HERMES,
                     desc="Hermes' pricing table x tokens; the subscription you actually pay may differ."), 12, 9)
    b.add(table("Hermes by model (7 d)", [
        q('sum by (model, local) (increase(hermes_model_api_calls_total[7d]))', table=True),
        q('sum by (model, local) (increase(hermes_model_input_tokens_total[7d]))', table=True),
        q('sum by (model, local) (increase(hermes_model_cache_read_tokens_total[7d]))', table=True),
        q('sum by (model, local) (increase(hermes_model_output_tokens_total[7d]))', table=True),
        q('sum by (model, local) (increase(hermes_model_estimated_cost_usd_total[7d]))', table=True),
    ], sort="Calls", transformations=[MERGE, organize(exclude=["Time"], rename={
        "model": "Model", "local": "Local", "Value #A": "Calls", "Value #B": "Input", "Value #C": "Cache read",
        "Value #D": "Output", "Value #E": "Est. cost"},
        order=["Model", "Local", "Calls", "Input", "Cache read", "Output", "Est. cost"])],
        overrides=[override("Calls", {"decimals": 0}), override("Input", {"unit": TOK}),
                   override("Cache read", {"unit": TOK}), override("Output", {"unit": TOK}),
                   override("Est. cost", {"unit": "currencyUSD", "decimals": 2})],
        desc="All profiles (default, qwen). Local = the model ran on one of the GPU hosts."), 24, 8)

    b.row("Hosts")
    b.add(timeseries("CPU busy", [q(f'1 - avg by (host) (rate(node_cpu_seconds_total{{{AI}, mode="idle"}}'
                                    '[$__rate_interval]))', "{{host}}")],
                     unit="percentunit", min_=0, max_=1, fill=0,
                     desc="The 3080 keeps part of its MoE model's experts in system RAM, so its CPU works too."), 8, 8)
    b.add(timeseries("Memory used", [q(f'1 - node_memory_MemAvailable_bytes{{{AI}}} / node_memory_MemTotal_bytes{{{AI}}}',
                                       "{{host}}")],
                     unit="percentunit", min_=0, max_=1, fill=0), 8, 8)
    b.add(timeseries("Network", [q(f'sum by (host) (rate(node_network_receive_bytes_total{{{AI}, device!~"lo|veth.*|docker.*|br-.*"}}'
                                   '[$__rate_interval])) * 8', "in {{host}}"),
                                 q(f'sum by (host) (rate(node_network_transmit_bytes_total{{{AI}, device!~"lo|veth.*|docker.*|br-.*"}}'
                                   '[$__rate_interval])) * 8', "out {{host}}")],
                     unit="bps", fill=0, desc="Model loads from CephFS show up as big inbound bursts (3080, 6800 XT)."),
          8, 8)

    return dashboard("local-ai", "Local AI",
                     "GPU hosts with llama.cpp (v100, rx3080, rx6800xt) and Hermes' model usage, local vs cloud.",
                     b, tags=("ai", "llama"), time_from="now-24h")


DASHBOARDS = {"Services/local-ai.json": ai}
