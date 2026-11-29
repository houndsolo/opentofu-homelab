<?php
// Nextcloud on lylat-k8s (manifests/nextcloud): ConfigMap nextcloud-config, mounted over
// /var/www/html/config/lylat.config.php (the VMs' copy on CephFS stays untouched underneath, for rollback).
// Nextcloud loads config.php (installer-written, on CephFS: instanceid, secret, passwordsalt, version) and
// then every *.config.php with array_replace_recursive: keys here win, but nested keys this file doesn't
// name survive from config.php (hence 'sentinel' => null below). Keys set here can't be changed with occ.
// No secrets in this file: they come from the pod's environment (Secrets nextcloud-db, valkey-auth).
$CONFIG = [
  // Users only reach Nextcloud through the cluster Gateway (https://nextcloud.lylat.space/).
  'trusted_domains'       => ['nextcloud.lylat.space'],
  // Who may set X-Forwarded-For: the Gateway's Envoy (cilium-envoy, host network = node IPs in 10.100.0.0/16)
  // and pods (10.102.0.0/16). Two entries, like the VMs' two proxies: replace_recursive overwrites by index,
  // so a shorter list here would keep the old proxy IPs from config.php.
  'trusted_proxies'       => ['10.100.0.0/16', '10.102.0.0/16'],
  'forwarded_for_headers' => ['HTTP_X_FORWARDED_FOR'],
  // TLS ends at the Gateway: generated links must say https and the public name, not the pod.
  'overwriteprotocol'     => 'https',
  'overwritehost'         => 'nextcloud.lylat.space',
  'overwrite.cli.url'     => 'https://nextcloud.lylat.space',

  // Postgres: CloudNativePG (namespace db), same database/role as on Patroni. TLS without certificate checks.
  'dbhost'     => 'pg-rw.db.svc.cluster.local:5432',
  'dbname'     => 'nextcloud',
  'dbuser'     => 'nextcloud',
  'dbpassword' => (string)getenv('NEXTCLOUD_DB_PASSWORD'),
  'pgsql_ssl'  => ['mode' => 'require'],

  // Caches. APCu: per pod. Distributed cache + transactional file locking: the in-cluster Valkey (one server,
  // no Sentinel) through KeyValueCache. 'sentinel' => null cancels the VMs' Sentinel block in config.php.
  'memcache.local'       => '\OC\Memcache\APCu',
  'memcache.distributed' => '\OC\Memcache\KeyValueCache',
  'memcache.locking'     => '\OC\Memcache\KeyValueCache',
  'memcache.kvstore'     => [
    'sentinel'     => null,
    'server'       => ['host' => 'valkey.valkey.svc.cluster.local', 'port' => 6379],
    'password'     => (string)getenv('VALKEY_PASSWORD'),
    'dbindex'      => 2, // as on the VMs; PHP sessions use 3 (php.ini)
    'timeout'      => 1.5,
    'read_timeout' => 1.5,
  ],

  // App-store installs go to custom_apps (CephFS, so every pod has them).
  'apps_paths' => [
    ['path' => '/var/www/html/apps', 'url' => '/apps', 'writable' => false],
    ['path' => '/var/www/html/custom_apps', 'url' => '/custom_apps', 'writable' => true],
  ],

  // Heavy daily background jobs only in the 4 hours after this UTC hour (01:00 EST).
  'maintenance_window_start' => 6,
  'default_phone_region'     => 'US',

  // Logs to PHP's error log = the container's stderr.
  'log_type' => 'errorlog',
  'loglevel' => 2,

  // Upgrades come from a new image tag (an init hook runs occ upgrade), never from the web updater.
  'upgrade.disable-web' => true,
];
