#!/bin/sh
# Nextcloud on lylat-k8s (manifests/nextcloud): ConfigMap nextcloud-hooks, mounted as the image's
# /docker-entrypoint-hooks.d/before-starting/10-upgrade.sh (fpm container only, not the cron job).
# The code lives in an emptyDir, so the entrypoint always sees "version 0.0.0.0": it copies the code but
# never runs occ upgrade (and never installs: no NEXTCLOUD_ADMIN_* set). This hook does the upgrade after a
# new image tag: the first pod to get the lock upgrades the database, the others then find it done.
# The lock file is on CephFS, where flock is cluster-wide, so two pods never upgrade at once.
set -eu
cd /var/www/html
exec 8>/var/www/html/data/.k8s-upgrade.lock
flock 8
rc=0
php occ status -e >/dev/null 2>&1 || rc=$?
case "$rc" in
  0) ;;
  2) echo "nextcloud: database older than the code, running occ upgrade"; php occ upgrade ;;
  *) echo "nextcloud: occ status -e exited $rc (maintenance mode or database unreachable); starting php-fpm anyway" ;;
esac
