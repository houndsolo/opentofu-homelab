# Monero mining stats from the SupportXMR pool API (modules/services/monitoring/xmr.tf).
# On only where the wallet file exists: it is git-ignored and shared with ansible/xmrig.yml.
locals {
  xmr_wallet_file = "${path.root}/../../inventory/auto.tfvars.secret/xmr-wallet.txt"
  supportxmr = fileexists(local.xmr_wallet_file) ? {
    wallet  = trimspace(file(local.xmr_wallet_file))
    workers = [for name in sort(keys(var.nodes.proxmox)) : "xmr-${name}"] # roots/miner-vms
  } : null
}
