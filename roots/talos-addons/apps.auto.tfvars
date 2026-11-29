# Moved apps that run on lylat-k8s (variables.tf apps_live). An app joins this list at its cutover, after its data
# is restored; the rest stay at replicas 0. Order of the cutovers: dark-triage, netbox, forgejo, matrix, nextcloud.
apps_live = ["dark-triage", "netbox", "forgejo", "matrix", "nextcloud"]
