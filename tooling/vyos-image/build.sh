#!/usr/bin/env bash
# Build the lylat VyOS rolling image (IPv6-VTEP EVPN D-VNI fixes) on the build host (VM 150 vyos-build-vm).
#   ./build.sh [version]          version default 1.5-rolling-<UTC yyyymmddHHMM> (the fleet's naming)
# Needs docker (user in the docker group), passwordless sudo, ~30 GB free, 8 cores (~1 h: kernel ~28 min, image ~28).
#
# Steps: fresh vyos-build `rolling` clone -> check which of our fixes upstream already has -> flavor `generic`
# (qcow2 + iso) -> kernel with our patches -> image -> verify the ISO -> ~/vyos-images/<version>/ + manifest.
# Output: ~/vyos-images/<version>/vyos-<version>-generic-amd64.{iso,qcow2}, manifest.json, build.log.
# The last line of ~/vyos-images/<version>/status is "ok" or "failed: <step>" (the n8n job runner reads it).
#
# The image MUST be flavor "generic": `add system image` refuses an ISO whose version.json flavor differs from the
# running image's, and every lylat VyOS box runs generic. So we overwrite vyos-build's own generic.toml; never
# build another flavor name (a "qcow2" flavor can't upgrade a running box). Patch list and why: README.md.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
VERSION=${1:-1.5-rolling-$(date -u +%Y%m%d%H%M)}
[[ $VERSION =~ ^[0-9A-Za-z.+-]+$ ]] || { echo "bad version $VERSION" >&2; exit 2; }
OUT=~/vyos-images/$VERSION
W=~/vyos-image-build/$VERSION              # workspace, removed after a good build
mkdir -p "$OUT"
STATUS=$OUT/status
step() { STEP=$1; echo; echo "=== $(date -u +%H:%M:%S) $1"; echo "running: $1" > "$STATUS"; }
trap 'rc=$?; [ $rc -ne 0 ] && echo "failed: ${STEP:-start} (exit $rc)" > "$STATUS"' EXIT

step "clone vyos-build rolling"
sudo rm -rf "$W"; mkdir -p "$W"; cd "$W"
git clone -q -b rolling https://github.com/vyos/vyos-build
cd vyos-build
VB_COMMIT=$(git log -1 --format=%h)
KERNEL=$(sed -n 's/^kernel_version = "\(.*\)"/\1/p' data/defaults.toml)
FRR=$(sed -n '/name = "frr"/{n;s/commit_id = "\([0-9a-f]*\)".*/\1/p}' scripts/package-build/frr/package.toml)
echo "vyos-build $VB_COMMIT ($(git log -1 --format=%cd)), kernel $KERNEL, frr $FRR"

step "check which fixes upstream has"
# Kernel b853b94 (onlink nexthop device mismatch): mainline v7.0, never backported to 6.18.y. A hit = still missing.
kpatches=()
route_c=$(curl -fsS "https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/plain/net/ipv6/route.c?h=v$KERNEL")
if grep -q "invalid gateway or device mismatch" <<<"$route_c"; then
  kpatches+=(1001-lylat-ipv6-allow-nexthop-device-mismatch-with-onlink.patch)
  echo "kernel $KERNEL lacks b853b94: patching"
else
  echo "kernel $KERNEL already has b853b94: NOT patching (drop the patch from the repo)"
fi
# FRR 390ddee (DVNI encap type for IPv6 VTEPs) + 8bacfca (TUNNEL_CSUM): upstream since frr-10.7.1. If the pin ever
# loses them (downgrade/branch switch), stop: we carry no FRR patches any more.
for c in 390ddee81c60d706afea99ac128338baa41aa4f1 8bacfcadd; do
  s=$(curl -fsS "https://api.github.com/repos/FRRouting/frr/compare/$c...$FRR" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("status"))')
  echo "frr pin $FRR vs fix $c: $s"
  [[ $s == ahead || $s == identical ]] || { echo "FRR pin $FRR lacks fix $c: re-add the FRR patch (README.md)" >&2; exit 1; }
done

step "flavor generic (qcow2 + iso, cloud-init, qemu-guest-agent)"
cp "$HERE/generic.toml" data/build-flavors/generic.toml
for p in "${kpatches[@]}"; do
  cp "$HERE/patches/kernel/$p" scripts/package-build/linux-kernel/patches/kernel/
done
ls scripts/package-build/linux-kernel/patches/kernel/

step "pull build container"
docker pull -q vyos/vyos-build:rolling

step "build kernel + image (inside vyos/vyos-build:rolling)"
docker run --rm --privileged --sysctl net.ipv6.conf.lo.disable_ipv6=0 \
  -e GOSU_UID="$(id -u)" -e GOSU_GID="$(id -g)" -e VERSION="$VERSION" \
  -v "$W":/vyos -v /dev:/dev -w /vyos/vyos-build \
  vyos/vyos-build:rolling bash -euxc '
    cd scripts/package-build/linux-kernel
    rm -rf linux linux-[0-9]*/                       # an extracted tree would get the patches twice
    ./build.py --config package.toml --packages linux-kernel
    mkdir -p /vyos/vyos-build/packages
    cp linux-image-*-vyos_*_amd64.deb linux-headers-*-vyos_*_amd64.deb /vyos/vyos-build/packages/   # pinned 1001: wins over the repo kernel
    cd /vyos/vyos-build
    sudo ./build-vyos-image --version "$VERSION" generic
  ' > "$OUT/build-container.log" 2>&1 \
  || { tail -40 "$OUT/build-container.log"; exit 1; }
grep -E -A2 "Apply Kernel patch" "$OUT/build-container.log" || true
for p in "${kpatches[@]}"; do   # the patch must really have gone in (build-kernel.sh is set -e, this is belt and braces)
  hunk=$(grep -A3 "Apply Kernel patch: .*/$p" "$OUT/build-container.log" || true)
  grep -q "patching file" <<<"$hunk" && ! grep -q "FAILED" <<<"$hunk" \
    || { echo "kernel patch $p not applied" >&2; exit 1; }
done

step "verify the ISO (what add system image reads)"
ISO=build/vyos-$VERSION-generic-amd64.iso; QCOW=build/vyos-$VERSION-generic-amd64.qcow2
ls -l "$ISO" "$QCOW"
M=$(mktemp -d); SQ=$(mktemp -d); K=$(mktemp -d)
sudo mount -o loop,ro "$ISO" "$M"
read -r flavor ver arch < <(python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["flavor"],d["version"],d["architecture"])' "$M/version.json")
echo "version.json: $ver $flavor $arch"
[[ $flavor == generic && $ver == "$VERSION" && $arch == amd64 ]] || { echo "ISO is $ver/$flavor/$arch" >&2; exit 1; }
dpkg-deb -x packages/linux-image-*-vyos_*_amd64.deb "$K"
[ "$(sha256sum < "$M/live/vmlinuz")" = "$(sha256sum < "$K"/boot/vmlinuz-*)" ] || { echo "ISO kernel != built kernel" >&2; exit 1; }
sudo mount -o loop,ro "$M/live/filesystem.squashfs" "$SQ"
PKGS=$(sudo chroot "$SQ" dpkg-query -W -f '${Package}=${Version}\n' frr cloud-init qemu-guest-agent 'linux-image-*' vyos-1x)
echo "$PKGS"
sudo umount "$SQ" "$M"; rm -rf "$M" "$SQ" "$K"

step "publish to $OUT"
cp "$ISO" "$QCOW" "$OUT/"
ISO_SHA=$(sha256sum "$OUT/$(basename "$ISO")" | cut -d' ' -f1)
QCOW_SHA=$(sha256sum "$OUT/$(basename "$QCOW")" | cut -d' ' -f1)
python3 - "$OUT/manifest.json" <<EOF
import json, sys
pk = dict(l.split("=", 1) for l in """$PKGS""".split())
json.dump({
  "version": "$VERSION", "flavor": "generic", "built": "$(date -u +%FT%TZ)",
  "vyos_build_commit": "$VB_COMMIT", "kernel": "$KERNEL", "frr_pin": "$FRR",
  "kernel_patches": "${kpatches[*]}".split(),
  "packages": pk,
  "iso": {"file": "$(basename "$ISO")", "sha256": "$ISO_SHA"},
  "qcow2": {"file": "$(basename "$QCOW")", "sha256": "$QCOW_SHA"},
}, open(sys.argv[1], "w"), indent=1)
EOF
cat "$OUT/manifest.json"

step "clean up"
cd ~; sudo rm -rf "$W"
ls -1dt ~/vyos-images/*/ | tail -n +4 | xargs -r rm -rf     # keep the 3 newest builds
echo ok > "$STATUS"
