# Proxmox Backup Server monitoring (modules/services/monitoring/pbs.tf): the bare-metal pbs' API through
# json-exporter, and its node_exporter (ansible/pbs.yml) in job node.
# On only where the token file exists (git-ignored). The token is monitoring@pbs!prometheus with the Audit role on
# / (read-only), made on pbs with:
#   proxmox-backup-manager user create monitoring@pbs
#   proxmox-backup-manager user generate-token monitoring@pbs prometheus   # value -> pbs-monitoring-token.txt
#   proxmox-backup-manager acl update / Audit --auth-id 'monitoring@pbs!prometheus'
locals {
  pbs_token_file = "${path.root}/../../inventory/auto.tfvars.secret/pbs-monitoring-token.txt"
  pbs = fileexists(local.pbs_token_file) ? {
    address   = "10.20.8.1" # mgmt (UI: https://pbs.lylat.space)
    port      = 8007
    datastore = "backup"
    token_id  = "monitoring@pbs!prometheus"
  } : null
  pbs_token = fileexists(local.pbs_token_file) ? sensitive(trimspace(file(local.pbs_token_file))) : null
}
