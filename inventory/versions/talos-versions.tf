# roots/talos: Proxmox (VMs, image download, HA rules), Talos (schematic, machine config, nodes, bootstrap) and
# Helm (helm_template only: renders Cilium into the control planes' inlineManifests; no cluster access).
# OpenTofu >= 1.11 for ephemeral resources and write-only arguments (the drain kubeconfig of talos_machine).
terraform {
  required_version = ">= 1.11.0"

  required_providers {
    proxmox = {
      source  = "local/mechanic/proxmox"
      version = "0.125.1"
    }
    talos = {
      source  = "siderolabs/talos"
      version = "0.12.0" # Talos SDK v1.14.0; talos_machine/talos_cluster (OS + Kubernetes upgrades) are new in 0.12
    }
    helm = {
      source  = "hashicorp/helm"
      version = "3.3.0"
    }
  }
}
