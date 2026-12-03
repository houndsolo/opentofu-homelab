# Monero mining stats (modules/services/monitoring/xmr.tf): the SupportXMR pool API, each miner's xmrig API,
# the XMR price and the hand-set power cost inputs.
# On only where the wallet file exists: it is git-ignored and shared with ansible/xmrig.yml, like the xmrig API
# token (xmr-api-token.txt; without it the xmrig job is left out).
locals {
  xmr_secret_dir  = "${path.root}/../../inventory/auto.tfvars.secret"
  xmr_wallet_file = "${local.xmr_secret_dir}/xmr-wallet.txt"
  xmr_token_file  = "${local.xmr_secret_dir}/xmr-api-token.txt"
  # One miner VM per Proxmox node (roots/miner-vms): xmr-<node> at management_address with %d = the node id.
  xmr_miners = { for name, node in var.nodes.proxmox : "xmr-${name}" => split("/", format(var.miner_vms.management_address, node.id))[0] }
  supportxmr = fileexists(local.xmr_wallet_file) ? {
    wallet  = trimspace(file(local.xmr_wallet_file))
    workers = sort(keys(local.xmr_miners))
    xmrig = fileexists(local.xmr_token_file) ? {
      port      = 18088 # ansible/xmrig.yml
      addresses = local.xmr_miners
    } : null
    price = true
    power = var.xmr_power
  } : null
  xmrig_token = fileexists(local.xmr_token_file) ? sensitive(trimspace(file(local.xmr_token_file))) : null
}

variable "xmr_power" {
  description = <<-EOT
    Inputs of the Monero dashboard's collapsed USD row: the electricity price (USD per kWh) and the miners'
    extra power draw in watts (all miners together, measured or estimated). Recorded as xmr:power_usd_per_kwh /
    xmr:power_watts, so a change keeps the old values in the history. null = the cost panels say "not set".
  EOT
  type = object({
    usd_per_kwh = number
    watts       = number
  })
  default = null
}
