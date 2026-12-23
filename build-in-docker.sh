#!/bin/bash
# Build Solar inside an Ubuntu container with Theos + ldid.
#   docker volume create solar-theos   (or reuse an existing Theos volume)
#   docker run --rm -v solar-theos:/opt/theos -v "$PWD":/work -w /work ubuntu:22.04 bash /work/build-in-docker.sh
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

# /work is usually a Windows drvfs mount (all files 0777), which makes Theos
# reject the package permissions. Build on the container's ext4 /tmp instead and
# copy the resulting .deb back to /work/packages.
SRC="${SRC:-/work}"
OUT="${OUT:-/work/packages}"
BUILD="${BUILD:-/tmp/solar-build}"
rm -rf "$BUILD"
mkdir -p "$BUILD" "$OUT"
shopt -s nullglob
cp -a "$SRC"/Makefile "$SRC"/control "$SRC"/*.plist "$SRC"/*.m "$SRC"/*.h "$SRC"/*.xm "$SRC"/*.x "$SRC"/*.mm "$SRC"/*.cpp "$SRC"/*.c "$BUILD"/
shopt -u nullglob
if [ -d "$SRC/layout" ]; then cp -a "$SRC/layout" "$BUILD/"; fi
chmod -R u+rwX,go+rX,go-w "$BUILD"
if [ -f "$BUILD/layout/DEBIAN/postinst" ]; then chmod 0755 "$BUILD/layout/DEBIAN/postinst"; fi

cd "$BUILD"
make clean || true
make package FINALPACKAGE=1

echo "=== artifacts ==="
cp -v "$BUILD"/packages/*.deb "$OUT"/
ls -l "$OUT"
