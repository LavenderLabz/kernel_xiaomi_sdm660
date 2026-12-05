#!/usr/bin/env bash

SECONDS=0

DEVICE="lavender"
DEVICE_NAME="Redmi Note 7"
DEFCONFIG="vendor/xiaomi/lavender_defconfig"
DROIDSPACES_CONFIG="arch/arm64/configs/vendor/xiaomi/lavender_droidspaces.config"

TC_DIR="$(pwd)/tc/clang-r596125"
export PATH="$TC_DIR/bin:$PATH"

AK3_REPO="https://github.com/LavenderLabz/AnyKernel3"
AK3_BRANCH="master"
AK3_DIR="$(pwd)/AnyKernel3"

OUT_ROOT="$(pwd)/out"
BAKASU_DIR="$(pwd)/KernelSU"

BUILD_MODE="vanilla"
BUILD_UNDERVOLT=0
BUILD_DROIDSPACES=0
CLEAN_BUILD=0
REGEN_MODE=""
ZIPNAME_PREFIX="SouthWest-NG-${DEVICE}-$(date '+%Y%m%d-%H%M')"

for arg in "$@"; do
    case "$arg" in
        --susfs)
            BUILD_MODE="susfs"
            ;;
        --bakasu|--ksu)
            BUILD_MODE="bakasu"
            ;;
        --pure|--vanilla|--no-ksu)
            BUILD_MODE="vanilla"
            ;;
        --droidspaces|--droidspace|--ds)
            BUILD_DROIDSPACES=1
            ;;
        --undervolt|--uv|-uv)
            BUILD_UNDERVOLT=1
            ;;
        --clean|-c)
            CLEAN_BUILD=1
            ;;
        --regen|-r)
            REGEN_MODE="savedefconfig"
            ;;
        --regen-full|-rf)
            REGEN_MODE="defconfig"
            ;;
    esac
done

OUT_DIR="$OUT_ROOT/$BUILD_MODE"
if [ "$BUILD_DROIDSPACES" -eq 1 ]; then
    OUT_DIR="${OUT_DIR}-droidspaces"
fi
BOOT_DIR="$OUT_DIR/arch/arm64/boot"
KERNEL_IMG="$BOOT_DIR/Image.gz-dtb"

if [ "$CLEAN_BUILD" -eq 1 ]; then
    rm -rf -- "$OUT_DIR"
fi

if [[ "$BUILD_MODE" == "vanilla" && -f "KernelSU/kernel/setup.sh" ]]; then
    echo "[*] Removing BakaSU integration for Vanilla build..."
    bash KernelSU/kernel/setup.sh --cleanup || exit 1
fi

if [[ "$REGEN_MODE" == "savedefconfig" ]]; then
    mkdir -p "$OUT_DIR"
    make O="$OUT_DIR" ARCH=arm64 "$DEFCONFIG" savedefconfig
    cp "$OUT_DIR/defconfig" "arch/arm64/configs/$DEFCONFIG"
    exit 0
elif [[ "$REGEN_MODE" == "defconfig" ]]; then
    mkdir -p "$OUT_DIR"
    make O="$OUT_DIR" ARCH=arm64 "$DEFCONFIG"
    cp "$OUT_DIR/.config" "arch/arm64/configs/$DEFCONFIG"
    exit 0
fi

case "$BUILD_MODE" in
    bakasu)
        ZIPNAME_PREFIX="${ZIPNAME_PREFIX}-BakaSU"
        ;;
    susfs)
        ZIPNAME_PREFIX="${ZIPNAME_PREFIX}-SUSFS"
        ;;
    *)
        ZIPNAME_PREFIX="${ZIPNAME_PREFIX}-Vanilla"
        ;;
esac

if [ "$BUILD_DROIDSPACES" -eq 1 ]; then
    ZIPNAME_PREFIX="${ZIPNAME_PREFIX}-Droidspaces"
fi

if [ "$BUILD_UNDERVOLT" -eq 1 ]; then
    ZIPNAME_PREFIX="${ZIPNAME_PREFIX}-UV"
    echo "[*] Enabling CPU Undervolt (-50mV)..."
    sed -i 's/qcom,custom-voltage-reduce = <[0-9]*>;/qcom,custom-voltage-reduce = <50000>;/g' arch/arm64/boot/dts/vendor/qcom/sdm660-regulator.dtsi
fi

if test -z "$(git rev-parse --show-cdup 2>/dev/null)" &&
   head=$(git rev-parse --verify HEAD 2>/dev/null); then
    ZIPNAME="${ZIPNAME_PREFIX}-$(echo "$head" | cut -c1-8)"
else
    ZIPNAME="${ZIPNAME_PREFIX}"
fi

ZIPNAME="${ZIPNAME}.zip"

if ! [ -d "$TC_DIR" ]; then
    git clone --depth=1 "https://gitlab.com/crdroidandroid/android_prebuilts_clang_host_linux-x86_clang-r596125" "$TC_DIR" || exit 1
fi

export KBUILD_COMPILER_STRING="$("$TC_DIR/bin/clang" --version | head -n 1)"

MAKE_ARGS=(
    O="$OUT_DIR"
    ARCH=arm64
    CC=clang
    LD=ld.lld
    AS=llvm-as
    AR=llvm-ar
    NM=llvm-nm
    OBJCOPY=llvm-objcopy
    OBJDUMP=llvm-objdump
    STRIP=llvm-strip
    CROSS_COMPILE=aarch64-linux-gnu-
    CROSS_COMPILE_ARM32=arm-linux-gnueabi-
    LLVM=1
    LLVM_IAS=1
)

mkdir -p "$OUT_DIR"
make "${MAKE_ARGS[@]}" "$DEFCONFIG" || exit 1

if [ "$BUILD_DROIDSPACES" -eq 1 ]; then
    echo "[*] Applying Droidspaces kernel configuration..."
    scripts/kconfig/merge_config.sh -m -O "$OUT_DIR" \
        "$OUT_DIR/.config" "$DROIDSPACES_CONFIG" || exit 1
fi

if [[ "$BUILD_MODE" == "bakasu" || "$BUILD_MODE" == "susfs" ]]; then
    echo "[*] Fetching the latest BakaSU from main..."
    if [[ -d "$BAKASU_DIR/.git" ]]; then
        git -C "$BAKASU_DIR" stash push --include-untracked >/dev/null 2>&1 || exit 1
        git -C "$BAKASU_DIR" fetch origin main || exit 1
        git -C "$BAKASU_DIR" checkout -B main origin/main || exit 1
    fi
    curl -fsSL "https://raw.githubusercontent.com/Baka-SU/BakaSU/main/kernel/setup.sh" | bash -s -- main
    echo "[*] Injecting KernelSU configs dynamically..."
    if [[ "$BUILD_MODE" == "susfs" ]]; then
        scripts/config --file "$OUT_DIR/.config" \
            --enable KSU \
            --disable KSU_TRACEPOINT_HOOK \
            --disable KSU_MANUAL_HOOK \
            --enable KSU_SUSFS \
            --enable KSU_SUSFS_SUS_PATH \
            --enable KSU_SUSFS_SUS_MOUNT \
            --enable KSU_SUSFS_SUS_KSTAT \
            --enable KSU_SUSFS_SPOOF_UNAME \
            --enable KSU_SUSFS_ENABLE_LOG \
            --enable KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
            --enable KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
            --enable KSU_SUSFS_OPEN_REDIRECT \
            --enable KSU_SUSFS_SUS_MAP \
            --enable KSU_SUSFS_PRIORITY_UID_FILTER
    else
        scripts/config --file "$OUT_DIR/.config" \
            --enable KSU \
            --disable KSU_SUSFS \
            --enable KSU_MANUAL_HOOK \
            --disable KSU_MANUAL_HOOK_AUTO_SETUID_HOOK \
            --disable KSU_MANUAL_HOOK_AUTO_INITRC_HOOK \
            --disable KSU_MANUAL_HOOK_AUTO_INPUT_HOOK
    fi
fi

make "${MAKE_ARGS[@]}" olddefconfig || exit 1

make -j"$(nproc --all)" "${MAKE_ARGS[@]}" Image.gz-dtb || exit 1

if ! [ -f "$KERNEL_IMG" ]; then
    exit 1
fi

rm -rf AnyKernel3
git clone -q --depth=1 -b "$AK3_BRANCH" "$AK3_REPO" AnyKernel3 || exit 1

cp "$KERNEL_IMG" AnyKernel3/Image.gz-dtb
rm -rf "$OUT_DIR/arch/arm64/boot"

cd AnyKernel3 || exit 1
zip -r9 "../$ZIPNAME" * -x .git README.md "*placeholder*"
cd ..
rm -rf AnyKernel3

echo "[✓] Done in $((SECONDS / 60))m $((SECONDS % 60))s"
echo "[✓] Zip: $ZIPNAME"
