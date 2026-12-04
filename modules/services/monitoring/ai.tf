# Local AI: the llama.cpp servers on the GPU hosts (v100, rx3080, rx6800xt; hand-built, exporters from
# ansible/local-ai.yml) and Hermes' own model usage (services-config hermes.tf hermes-usage-exporter).
#   llama-server  each host's llama-server --metrics: tokens in/out, speed, requests running/queued
#   nvidia-gpu    nvidia_gpu_exporter (nvidia-smi) on the NVIDIA hosts, :9835: busy, VRAM, power, temperature
#   hermes        hermes01: tokens, calls and estimated cost per profile/model, local vs cloud (state.db)
# node_exporter on the hosts is in the node job (roots/monitoring-config local-ai.tf adds them, role "ai"); the
# 6800 XT's GPU numbers come from it (drm collector: busy %, VRAM; hwmon: power, temperatures).
# Dashboard Services/local-ai (dashboards/ai.py).
locals {
  ai_hosts  = try(var.local_ai.hosts, {})
  ai_hermes = try(var.local_ai.hermes, [])
  ai_nvidia = { for host, h in local.ai_hosts : host => h if h.gpu_vendor == "nvidia" }

  ai_scrape_configs = concat(
    length(local.ai_hosts) == 0 ? [] : [{
      job_name        = "llama-server"
      scrape_interval = "15s" # a request takes seconds: catch the busy periods
      # Router-mode hosts: one target per model; only the loaded one is up (autoload=false: scraping never swaps).
      static_configs = flatten([for host, h in local.ai_hosts : length(h.router_models) == 0 ? [{
        targets = ["${h.address}:${h.llama_port}"]
        labels  = { host = host, model = h.model, gpu = h.gpu_name }
        }] : [for m in h.router_models : {
        targets = ["${h.address}:${h.llama_port}"]
        labels  = { host = host, model = m, gpu = h.gpu_name, __param_model = m, __param_autoload = "false" }
      }]])
    }],
    length(local.ai_nvidia) == 0 ? [] : [{
      job_name        = "nvidia-gpu"
      scrape_interval = "15s"
      static_configs = [for host, h in local.ai_nvidia : {
        targets = ["${h.address}:9835"]
        labels  = { host = host, gpu = h.gpu_name }
      }]
    }],
    length(local.ai_hermes) == 0 ? [] : [{
      job_name       = "hermes"
      static_configs = [for t in local.ai_hermes : { targets = ["${t.address}:${t.port}"], labels = { host = t.host } }]
    }],
  )

  ai_rules = length(local.ai_hosts) == 0 ? [] : [{
    name = "local-ai"
    rules = [
      {
        alert = "LlamaServerDown"
        # max by host: a router-mode host has one target per model and only the loaded one answers.
        expr        = "max by (host, gpu) (up{job=\"llama-server\"}) == 0"
        for         = "10m"
        labels      = { severity = "warning" }
        annotations = { summary = "llama-server on {{ $labels.host }} isn't answering /metrics (no model loaded?) for 10 minutes" }
      },
      {
        # NVIDIA core temperature (the cards throttle at ~83-87 C), or the 6800 XT's junction sensor (hwmon temp2 of
        # the amdgpu chip; it throttles at 110 C, edge reads 10-20 C lower).
        alert       = "GpuTemperatureHigh"
        expr        = "max by (host) (nvidia_smi_temperature_gpu) > 85 or max by (host) (node_hwmon_temp_celsius{job=\"node\", role=\"ai\", sensor=\"temp2\"} * on (instance, chip) group_left node_hwmon_chip_names{chip_name=\"amdgpu\"}) > 100"
        for         = "10m"
        labels      = { severity = "warning" }
        annotations = { summary = "GPU on {{ $labels.host }} at {{ $value | humanize }} C for 10 minutes" }
      },
    ]
  }]
}
