# roots/talos-addons: Helm releases and Kubernetes objects on the running Talos cluster (roots/talos).
terraform {
  required_version = ">= 1.11.0"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "3.3.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "3.5.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5" # local_sensitive_file: the scrape token for roots/monitoring-config
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7" # as services-config
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.1" # lylat-es HTTP certificate + its CA (search.tf)
    }
  }
}
