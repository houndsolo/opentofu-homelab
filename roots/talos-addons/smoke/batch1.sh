#!/usr/bin/env bash
# Batch-1 smoke tests for lylat-k8s, run from a0-nix after roots/talos + talos-addons are applied.
# Creates only temporary objects (a VolumeSnapshot, a restored PVC, a reader pod) and deletes them again.
#   bash roots/talos-addons/smoke/batch1.sh [hubble|lb|resize|snapshot|all]
set -euo pipefail
export KUBECONFIG=${KUBECONFIG:-$HOME/.kube/lylat-k8s}
what=${1:-all}
ok()   { printf '  OK   %s\n' "$*"; }
fail() { printf '  FAIL %s\n' "$*"; rc=1; }
rc=0

hubble() {
  echo "== Hubble relay + UI"
  kubectl -n kube-system rollout status deploy/hubble-relay --timeout=120s >/dev/null && ok "hubble-relay ready" || fail "hubble-relay"
  kubectl -n kube-system rollout status deploy/hubble-ui --timeout=120s >/dev/null && ok "hubble-ui ready" || fail "hubble-ui"
  code=$(curl -s -m 5 -o /dev/null -w '%{http_code}' http://10.101.0.11/ || true)
  [ "$code" = 200 ] && ok "UI answers on http://10.101.0.11/ (hubble-k8s.lylat.space)" || fail "UI on 10.101.0.11 -> $code"
  kubectl -n kube-system exec ds/cilium -c cilium-agent -- hubble observe --last 3 -o compact >/dev/null 2>&1 \
    && ok "hubble observe works on a node" || fail "hubble observe"
}

lb() {
  echo "== LoadBalancer: externalTrafficPolicy Cluster (hello) vs Local (whoami-local)"
  me=$(ip -4 route get 10.101.0.12 | grep -o 'src [0-9.]*' | cut -d' ' -f2)
  h=$(curl -s -m 5 http://10.101.0.10/ | awk '/^RemoteAddr/{print $2}')
  w=$(curl -s -m 5 http://10.101.0.12/ | awk '/^RemoteAddr/{print $2}')
  echo "  my address $me | hello sees ${h:-?} | whoami-local sees ${w:-?}"
  [ "${w%:*}" = "$me" ] && ok "Local keeps the client IP" || fail "whoami-local should see $me"
  [ "${h%:*}" != "$me" ] && ok "Cluster SNATs to a node IP (${h%:*})" || echo "  note hello saw the client IP"
  echo "  nodes running whoami-local:"; kubectl -n hello get pod -l app=whoami-local -o wide --no-headers | awk '{print "    "$7}'
  echo "  announced by (cilium bgp routes, per node):"
  for p in $(kubectl -n kube-system get pod -l k8s-app=cilium -o name); do
    n=$(kubectl -n kube-system get "$p" -o jsonpath='{.spec.nodeName}')
    kubectl -n kube-system exec "$p" -c cilium-agent -- cilium-dbg bgp routes advertised ipv4 unicast 2>/dev/null | grep -q '10.101.0.12/32' && echo "    $n"
  done
  echo "  then check a leaf: lylat run leaf-1x 'vtysh -c \"show ip route vrf lylat-k8s 10.101.0.12\"'"
}

resize() {
  echo "== Volume expansion (PVC storage-example/data 1Gi -> 2Gi)"
  cap=$(kubectl -n storage-example get pvc data -o jsonpath='{.status.capacity.storage}')
  [ "$cap" = 2Gi ] && ok "PVC capacity $cap" || fail "PVC capacity is $cap (resize still running? kubectl -n storage-example describe pvc data)"
  kubectl -n storage-example exec deploy/writer -- df -h /data | tail -1 | sed 's/^/  df: /'
}

snapshot() {
  echo "== Snapshot + restore"
  ns=storage-example
  lines=$(kubectl -n $ns exec deploy/writer -- wc -l /data/log | awk '{print $1}')
  kubectl -n $ns delete volumesnapshot smoke-snap --ignore-not-found >/dev/null
  kubectl -n $ns delete pod smoke-reader --ignore-not-found --wait >/dev/null
  kubectl -n $ns delete pvc smoke-restore --ignore-not-found --wait >/dev/null
  kubectl apply -f - >/dev/null <<EOF
apiVersion: snapshot.storage.k8s.io/v1
kind: VolumeSnapshot
metadata: { name: smoke-snap, namespace: $ns }
spec:
  volumeSnapshotClassName: ceph-rbd-snapclass
  source: { persistentVolumeClaimName: data }
EOF
  for i in $(seq 1 60); do
    [ "$(kubectl -n $ns get volumesnapshot smoke-snap -o jsonpath='{.status.readyToUse}' 2>/dev/null)" = true ] && break; sleep 2
  done
  [ "$(kubectl -n $ns get volumesnapshot smoke-snap -o jsonpath='{.status.readyToUse}')" = true ] && ok "snapshot ready ($lines log lines at snapshot time)" || { fail "snapshot not ready"; return; }
  kubectl apply -f - >/dev/null <<EOF
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: smoke-restore, namespace: $ns }
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: ceph-rbd
  dataSource: { name: smoke-snap, kind: VolumeSnapshot, apiGroup: snapshot.storage.k8s.io }
  resources: { requests: { storage: 2Gi } }
---
apiVersion: v1
kind: Pod
metadata: { name: smoke-reader, namespace: $ns }
spec:
  restartPolicy: Never
  securityContext: { runAsNonRoot: true, runAsUser: 65534, fsGroup: 65534, seccompProfile: { type: RuntimeDefault } }
  containers:
    - name: r
      image: docker.io/library/busybox:1.37.0
      command: ["sh", "-c", "wc -l < /data/log; tail -n1 /data/log"]
      securityContext: { allowPrivilegeEscalation: false, capabilities: { drop: [ALL] } }
      volumeMounts: [{ name: d, mountPath: /data }]
  volumes: [{ name: d, persistentVolumeClaim: { claimName: smoke-restore } }]
EOF
  kubectl -n $ns wait --for=jsonpath='{.status.phase}'=Succeeded pod/smoke-reader --timeout=180s >/dev/null || true
  got=$(kubectl -n $ns logs smoke-reader 2>/dev/null | head -1)
  [ -n "$got" ] && [ "$got" -ge 1 ] && ok "restored volume has $got lines (source had $lines)" || fail "restore: $(kubectl -n $ns get pod smoke-reader -o jsonpath='{.status.phase}')"
  echo "  Ceph side while it exists: lylat run macbeth 'rbd ls -l haypool'"
  kubectl -n $ns delete pod smoke-reader --wait >/dev/null; kubectl -n $ns delete pvc smoke-restore --wait >/dev/null
  kubectl -n $ns delete volumesnapshot smoke-snap --wait >/dev/null && ok "cleaned up (snapshot, restored PVC, reader pod)"
}

case $what in
  hubble) hubble ;; lb) lb ;; resize) resize ;; snapshot) snapshot ;;
  all) hubble; lb; resize; snapshot ;;
  *) echo "usage: $0 [hubble|lb|resize|snapshot|all]"; exit 2 ;;
esac
exit $rc
