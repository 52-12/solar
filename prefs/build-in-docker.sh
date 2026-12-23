#!/bin/bash
# Build the SolarPrefs PreferenceLoader bundle (and its rootless .deb)
# inside an Ubuntu container with Theos + ldid, reusing the same Theos volume
# as the main tweak build.
#
# From the repository root:
#   docker run --rm --volume solar-theos:/opt/theos --volume "$PWD/prefs":/work -w /work ubuntu:22.04 bash /work/build-in-docker.sh
#
# Output under prefs/packages:
#   com.local.solar.prefs_0.1.0_iphoneos-arm64.deb
#   staging/Library/PreferenceBundles/SolarPrefs.bundle/...   (unpacked, for manual install)
#   staging/Library/PreferenceLoader/Preferences/SolarPrefs.plist
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq git make clang lld curl xz-utils file dpkg-dev fakeroot perl pkg-config libplist-dev libssl-dev zlib1g-dev rsync

if [ ! -e /usr/lib/x86_64-linux-gnu/libtinfo.so.5 ] && [ -e /lib/x86_64-linux-gnu/libtinfo.so.6 ]; then
  ln -sf /lib/x86_64-linux-gnu/libtinfo.so.6 /usr/lib/x86_64-linux-gnu/libtinfo.so.5
fi

export THEOS=/opt/theos
if [ ! -d "$THEOS/.git" ]; then
  echo "== downloading Theos"
  git clone --recursive --depth 1 https://github.com/theos/theos.git "$THEOS"
fi

if [ ! -x "$THEOS/toolchain/linux/iphone/bin/clang" ]; then
  echo "== downloading iOS toolchain"
  mkdir -p "$THEOS/toolchain"
  case "$(uname -m)" in
    x86_64|aarch64) tc="iOSToolchain-$(uname -m).tar.xz" ;;
    *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
  esac
  curl -fL "https://github.com/L1ghtmann/llvm-project/releases/latest/download/$tc" | tar -xJ -C "$THEOS/toolchain"
fi

mkdir -p "$THEOS/sdks"
if ! ls "$THEOS"/sdks/*.sdk >/dev/null 2>&1; then
  echo "== downloading iOS SDKs"
  curl -fL https://github.com/theos/sdks/archive/refs/heads/master.tar.gz -o /tmp/sdks.tar.gz
  tar xzf /tmp/sdks.tar.gz -C /tmp
  cp -r /tmp/sdks-master/*.sdk "$THEOS/sdks/"
fi

if ! command -v ldid >/dev/null 2>&1; then
  git clone --depth 1 https://github.com/ProcursusTeam/ldid.git /tmp/ldid
  make -C /tmp/ldid -j"$(nproc)"
  cp /tmp/ldid/ldid /usr/local/bin/ldid
fi

# /work is usually a Windows drvfs mount (everything looks 0777), which makes
# fakeroot/dpkg unhappy. Build on the container's ext4 /tmp instead, then copy
# the resulting artifacts back into /work/packages.
SRC="${SRC:-/work}"
OUT="${OUT:-/work/packages}"
BUILD="${BUILD:-/tmp/solar-prefs-build}"
rm -rf "$BUILD"
mkdir -p "$BUILD" "$OUT"
shopt -s nullglob
cp -a "$SRC"/Makefile "$SRC"/control "$SRC"/*.m "$SRC"/*.h "$BUILD"/
shopt -u nullglob
if [ -d "$SRC/Resources" ]; then cp -a "$SRC/Resources" "$BUILD/"; fi
if [ -d "$SRC/layout" ]; then cp -a "$SRC/layout" "$BUILD/"; fi
chmod -R u+rwX,go+rX,go-w "$BUILD"
# The Windows mount reports 0777 for everything; keep bundled plists non-executable.
find "$BUILD" -type f -name '*.plist' -exec chmod 0644 {} +

cd "$BUILD"
make clean || true
make package FINALPACKAGE=1

echo "=== artifacts ==="
cp -v "$BUILD"/packages/*.deb "$OUT"/

# Also keep unpacked copies so the bundle can be copied to the device by hand.
STAGE="$BUILD/.theos/_/var/jb"
if [ -d "$STAGE/Library/PreferenceBundles/SolarPrefs.bundle" ]; then
  mkdir -p "$OUT/staging/Library/PreferenceBundles" "$OUT/staging/Library/PreferenceLoader/Preferences"
  rm -rf "$OUT/staging/Library/PreferenceBundles/SolarPrefs.bundle"
  cp -a "$STAGE/Library/PreferenceBundles/SolarPrefs.bundle" "$OUT/staging/Library/PreferenceBundles/"
  if [ -f "$STAGE/Library/PreferenceLoader/Preferences/SolarPrefs.plist" ]; then
    cp -a "$STAGE/Library/PreferenceLoader/Preferences/SolarPrefs.plist" "$OUT/staging/Library/PreferenceLoader/Preferences/"
  fi
fi
ls -lR "$OUT"
