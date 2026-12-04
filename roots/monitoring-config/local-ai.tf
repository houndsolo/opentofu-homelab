# Local AI hosts (modules/services/monitoring/ai.tf): hand-built GPU boxes running llama.cpp, exporters from
# ansible/local-ai.yml (keep the two lists in step: ansible/inventory/static.yml group ai). Their node_exporter
# joins the node job (role "ai"); Hermes' usage exporter runs on the role "hermes" VMs (services-config hermes.tf).
variable "local_ai" {
  description = "GPU hosts with llama-server: host => address, llama-server port, model alias, GPU. null = no local-AI jobs."
  type = object({
    hosts = map(object({
      address       = string
      llama_port    = number
      model         = string
      gpu_vendor    = string # nvidia (nvidia_gpu_exporter :9835) | amd (node_exporter drm/hwmon)
      gpu_name      = string
      router_models = optional(list(string), []) # llama-server router mode: every model id (one target each)
    }))
    hermes_port = optional(number, 9466) # services-config var.hermes.usage_exporter_port
  })
  default = {
    hosts = {
      v100 = {
        address = "10.12.0.10", llama_port = 8080, model = "qwen3.8-27b-v100", gpu_vendor = "nvidia", gpu_name = "Tesla V100 32GB"
        # ~/v100-llama/models.ini: one model in VRAM at a time (--models-max 1), stock or abliterated
        router_models = ["qwen3.8-27b-v100", "qwen3.8-27b-abliterated-v100"]
      }
      rx3080   = { address = "10.12.0.11", llama_port = 8081, model = "qwen3.6-35b-a3b-3080", gpu_vendor = "nvidia", gpu_name = "RTX 3080 10GB" } # :8080 is Open WebUI
      rx6800xt = { address = "10.12.0.12", llama_port = 8080, model = "qwen3.8-27b-6800", gpu_vendor = "amd", gpu_name = "RX 6800 XT 16GB" }
    }
  }
  validation {
    condition     = var.local_ai == null || alltrue([for h in values(var.local_ai.hosts) : contains(["nvidia", "amd"], h.gpu_vendor)])
    error_message = "gpu_vendor is nvidia or amd."
  }
}

locals {
  local_ai = var.local_ai == null ? null : {
    hosts = var.local_ai.hosts
    hermes = [for name, vm in local.service_vms : {
      host    = name
      address = coalesce(local.telemetry_address[name], local.mgmt[name])
      port    = var.local_ai.hermes_port
    } if vm.role == "hermes"]
  }
}
