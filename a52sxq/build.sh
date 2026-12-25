#!/usr/bin/env bash
# Build and package the Galaxy A52s 5G (a52sxq) ColorOS port kernel as an
# AnyKernel3 zip. Run from a clone of this repository:
#
#   git clone --depth=1 -b a52sxq-coloros \
#       https://github.com/quxngeh/android_kernel_samsung_sm7325.git kernel
#   cd kernel && ./a52sxq/build.sh            # no root      -> ColorOS-Kernel-<ver>-a52sxq-<YYYYMMDD>.zip
#   ./a52sxq/build.sh --sukisu                # SukiSU-Nova -> ColorOS-Kernel-<ver>-a52sxq-SukiSU-<YYYYMMDD>.zip (needs the
#                                             # linux-5.4-coloros-sukisu-nova branch)
#
# Works on Ubuntu 24.04 (x86_64 or arm64) and Debian 12. The toolchain is
# pinned to clang/lld 18, the version the shipped kernels were built with.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: a52sxq/build.sh [options]

  --sukisu        build with SukiSU-Nova (CONFIG_KSU=y); the checkout must contain
                  drivers/kernelsu (branch linux-5.4-coloros-sukisu-nova)
  --out DIR       where to write the zip (default: a52sxq/out)
  -j N            parallel jobs (default: nproc)
  --skip-deps     do not install packages (already set up)
  --config-only   install deps and generate/verify .config, then stop
  -h, --help      show this help
EOF
}

SUKISU=0
JOBS=$(nproc)
SKIP_DEPS=0
CONFIG_ONLY=0
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUT="$ROOT/a52sxq/out"
EXPECTED_MODULES=87

while [ $# -gt 0 ]; do
    case "$1" in
        --sukisu|--ksunext) SUKISU=1 ;;
        --out) OUT=$(realpath -m "$2"); shift ;;
        -j) JOBS=$2; shift ;;
        -j*) JOBS=${1#-j} ;;
        --skip-deps) SKIP_DEPS=1 ;;
        --config-only) CONFIG_ONLY=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

log() { printf '\n==> %s\n' "$*"; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

install_deps() {
    log "Installing build dependencies"
    # shellcheck disable=SC1091
    . /etc/os-release
    local sudo=""
    [ "$(id -u)" -eq 0 ] || sudo=sudo
    local pkgs=(git build-essential bc bison flex libssl-dev libelf-dev cpio kmod
                python3 lz4 zip unzip curl wget ca-certificates)
    if [ "$(uname -m)" != aarch64 ]; then
        pkgs+=(binutils-aarch64-linux-gnu gcc-aarch64-linux-gnu)
    fi
    $sudo apt-get update -q
    $sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${pkgs[@]}"
    case "$ID" in
        ubuntu)
            $sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q \
                clang-18 lld-18 llvm-18
            ;;
        debian)
            if ! dpkg -s clang-18 lld-18 llvm-18 >/dev/null 2>&1; then
                # Debian 12 ships clang 14; use the official LLVM repository.
                $sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q \
                    lsb-release gnupg software-properties-common
                local tmp
                tmp=$(mktemp)
                wget -qO "$tmp" https://apt.llvm.org/llvm.sh
                $sudo bash "$tmp" 18
                rm -f "$tmp"
                $sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -q \
                    clang-18 lld-18 llvm-18
            fi
            ;;
        *) die "unsupported distribution '$ID' (use Ubuntu 24.04 or Debian 12)" ;;
    esac
}

[ "$SKIP_DEPS" -eq 1 ] || install_deps

# Unversioned clang/ld.lld/llvm-* for LLVM=1 (5.4 has no LLVM=-18 suffix).
export PATH="/usr/lib/llvm-18/bin:$PATH"
command -v clang >/dev/null || die "clang 18 not found in /usr/lib/llvm-18/bin"
clang --version | head -1 | grep -q ' 18\.' || die "expected clang 18, got: $(clang --version | head -1)"

cd "$ROOT"
[ -f arch/arm64/configs/vendor/lineage-a52sxq_defconfig ] || die "run this from the a52sxq kernel repository"

if [ "$SUKISU" -eq 1 ] && [ ! -f drivers/kernelsu/Makefile ]; then
    die "--sukisu needs drivers/kernelsu. Check out the SukiSU-Nova branch first:
  git fetch --depth=1 origin linux-5.4-coloros-sukisu-nova
  git checkout -B linux-5.4-coloros-sukisu-nova FETCH_HEAD"
fi

if [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    echo "WARNING: tracked files are modified; the kernel version will end in -dirty" >&2
fi

MAKE=(make ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- -j"$JOBS")

log "Generating .config"
"${MAKE[@]}" vendor/lineage-a52sxq_defconfig >/dev/null
# Keep ThinLTO enabled from defconfig for performance, while keeping CFI off.
scripts/config --file .config -e LTO -e LTO_CLANG -e THINLTO -d LTO_NONE \
    -d CFI_CLANG -d CFI_CLANG_SHADOW
if [ "$SUKISU" -eq 1 ]; then
    scripts/config --file .config -e KSU -d KSU_DEBUG -d KPM -d KSU_SUSFS \
        -d KSU_HACK_ARM64_BRANCH_LINK -e KSU_TAMPER_SYSCALL_TABLE -e KSU_LSM_SECURITY_HOOKS \
        -d KSU_HOSTSREDIRECT -e KSU_HEURISTIC_IN_TREE_BUILD -d KSU_ENABLE_FULL_UID_CHECKS \
        -d KSU_THRONE_TRACKER_ALWAYS_THREADED -d KSU_NOPRINTK -d KSU_SHELL_HAS_SU_ALWAYS
elif [ -f drivers/kernelsu/Kconfig ]; then
    # This branch defaults KSU to y even without --sukisu.
    scripts/config --file .config -d KSU
fi
"${MAKE[@]}" olddefconfig >/dev/null
grep -q '^CONFIG_THINLTO=y' .config || die "ThinLTO is not enabled in .config"
if [ "$SUKISU" -eq 1 ]; then
    grep -q '^CONFIG_KSU=y' .config || die "CONFIG_KSU did not stick in .config"
    grep -q '^CONFIG_KSU_TAMPER_SYSCALL_TABLE=y' .config || die "syscall table hook not selected"
    grep -q '^CONFIG_KSU_LSM_SECURITY_HOOKS=y' .config || die "LSM hooks not selected"
    ! grep -q '^CONFIG_KSU_SUSFS=y' .config || die "CONFIG_KSU_SUSFS requires the SUSFS kernel patches"
elif grep -Eq '^CONFIG_KSU=(y|m)$' .config; then
    die "refusing to label a SukiSU build as noroot"
fi
echo "config OK (sukisu=$SUKISU)"
[ "$CONFIG_ONLY" -eq 0 ] || exit 0

log "Building with $JOBS jobs"
start=$SECONDS
"${MAKE[@]}"
elapsed=$((SECONDS - start))

KREL=$(cat include/config/kernel.release)
SHA=$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)
VARIANT=noroot
[ "$SUKISU" -eq 0 ] || VARIANT=sukisu

log "Packaging $KREL ($VARIANT)"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -a a52sxq/ak3/. "$STAGE/"
rm -f "$STAGE"/modules/*.ko "$STAGE/modules/placeholder" "$STAGE/Image"
cp arch/arm64/boot/Image "$STAGE/Image"

while IFS= read -r ko; do
    name=$(basename "$ko")
    # The vendor init loads the Wi-Fi driver under this name.
    [ "$name" = wlan.ko ] && name=qca_cld3_wlan.ko
    [ ! -e "$STAGE/modules/$name" ] || die "duplicate module name $name"
    llvm-strip --strip-debug -o "$STAGE/modules/$name" "$ko"
done < <(find . -path ./a52sxq -prune -o -name '*.ko' -print | sort)

count=$(find "$STAGE/modules" -name '*.ko' | wc -l)
[ "$count" -eq "$EXPECTED_MODULES" ] || die "expected $EXPECTED_MODULES modules, got $count (anykernel.sh refuses anything else)"
bad=0
for m in "$STAGE"/modules/*.ko; do
    vm=$(modinfo -F vermagic "$m" | awk '{print $1}')
    [ "$vm" = "$KREL" ] || { echo "vermagic mismatch: $(basename "$m") has $vm" >&2; bad=1; }
done
[ "$bad" -eq 0 ] || die "module vermagic does not match $KREL"

if [ "$SUKISU" -eq 0 ]; then
    sed -i "s|^kernel.string=.*|kernel.string=ColorOS kernel $KREL by quxng|" "$STAGE/anykernel.sh"
else
    sed -i "s|^kernel.string=.*|kernel.string=ColorOS kernel (SukiSU Nova) $KREL by quxng|" "$STAGE/anykernel.sh"
fi

mkdir -p "$OUT"
KVER="${KREL%%-*}"
BUILD_DATE="$(date +%Y%m%d)"
if [ "$SUKISU" -eq 0 ]; then
    ZIP="$OUT/ColorOS-Kernel-$KVER-a52sxq-$BUILD_DATE.zip"
else
    ZIP="$OUT/ColorOS-Kernel-$KVER-a52sxq-SukiSU-$BUILD_DATE.zip"
fi
rm -f "$ZIP"
(cd "$STAGE" && zip -qr9 -X "$ZIP" .)
{
    echo "kernel: $KREL"
    echo "commit: $(git rev-parse HEAD 2>/dev/null || echo unknown)"
    echo "variant: $VARIANT"
    echo "toolchain: $(clang --version | head -1)"
    echo "modules: $count (vermagic $KREL)"
    echo "build time: $((elapsed / 60))m $((elapsed % 60))s with $JOBS jobs"
    echo "sha256: $(sha256sum "$ZIP" | cut -d' ' -f1)"
} | tee "${ZIP%.zip}.txt"
log "Done: $ZIP"
