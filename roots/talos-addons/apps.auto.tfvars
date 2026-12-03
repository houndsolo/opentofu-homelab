# Moved apps that run on lylat-k8s (variables.tf apps_live). An app joins this list once its data is restored;
# the rest stay at replicas 0.
apps_live = ["dark-triage", "netbox", "forgejo", "matrix", "nextcloud"]
