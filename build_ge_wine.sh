#!/bin/bash

set -eo pipefail

: "${PROTON_VERSION:?PROTON_VERSION must be set}"

PATCH_DIR="$(cd "$(dirname "$0")" && pwd)/patches/wine"
SRC_DIR="$PWD/build/proton-ge"
BUILD_DIR="$PWD/build/ge-wine64"
DEST_DIR="$PWD/GDK-${PROTON_VERSION}/files/lib/wine/x86_64-unix"
WINDOWS_DEST_DIR="$PWD/GDK-${PROTON_VERSION}/files/lib/wine/x86_64-windows"
UNIX_LIBS=(dlls/winewayland.drv/winewayland.so)
WINDOWS_LIBS=(dlls/kernelbase/x86_64-windows/kernelbase.dll dlls/combase/x86_64-windows/combase.dll dlls/ole32/x86_64-windows/ole32.dll)
PREP=patches/protonprep-valve-staging.sh

prepare() {
    rm -rf "$SRC_DIR" "$BUILD_DIR"

    echo "Cloning GE-${PROTON_VERSION} source..."
    git -c advice.detachedHead=false clone -q --depth 1 --branch "GE-${PROTON_VERSION}" \
        https://github.com/GloriousEggroll/proton-ge-custom.git "$SRC_DIR"
    git -C "$SRC_DIR" submodule update -q --init --depth 1 wine wine-staging

    cd "$SRC_DIR"

    {
        sed -n '1,/^### (1) PREP SECTION ###/p' "$PREP"
        sed -n '/^### (2) WINE PATCHING ###/,/^### END WINE PATCHING ###/p' "$PREP"
    } > wine-prep.sh
    if ! grep -q '^### END WINE PATCHING ###' wine-prep.sh; then
        echo "Wine patching section not found in $PREP" >&2
        exit 1
    fi

    for commit in $(grep -oE 'git revert --no-commit [0-9a-f]{40}' wine-prep.sh | awk '{print $4}'); do
        git -C wine fetch -q --depth 2 origin "$commit"
    done

    echo "Applying GE-Proton Wine patches (log: $SRC_DIR/wine-prep.log)..."
    bash wine-prep.sh > wine-prep.log 2>&1
    # GE's script carries on past a failed patch, so its log is the only sign of one.
    failed=$(grep -E "FAILED|can't find file|malformed patch|Reversed \(or previously applied\)|Failed to apply patch|^error:|^fatal:" \
                  wine-prep.log || true)
    if [ -n "$failed" ]; then
        echo "GE-Proton's Wine patches failed (log: $SRC_DIR/wine-prep.log):" >&2
        echo "$failed" | head -n 20 >&2
        exit 1
    fi

    echo "Applying patches/wine..."
    for patch in "$PATCH_DIR"/*.patch; do
        echo "  $(basename "$patch")"
        if ! patch -d wine -Np1 --no-backup-if-mismatch < "$patch"; then
            echo "patches/wine/$(basename "$patch") doesn't apply to GE-${PROTON_VERSION}'s Wine" >&2
            exit 1
        fi
    done

    (cd wine && XDG_CACHE_HOME="$SRC_DIR/.cache" dlls/winevulkan/make_vulkan -x vk.xml -X video.xml)
    (cd wine && tools/make_specfiles) || true
}

build() {
    if [ ! -f "$SRC_DIR/wine/configure" ]; then
        echo "GE's Wine source isn't there; run $0 prepare first" >&2
        exit 1
    fi

    echo "Building ${UNIX_LIBS[*]} ${WINDOWS_LIBS[*]}..."
    rm -rf "$BUILD_DIR"
    mkdir -p "$BUILD_DIR"
    cd "$BUILD_DIR"
    if ! "$SRC_DIR/wine/configure" --enable-win64 --disable-tests --with-wayland > configure.log 2>&1; then
        tail -n 30 configure.log >&2
        exit 1
    fi
    make -j"$(nproc)" "${UNIX_LIBS[@]}" "${WINDOWS_LIBS[@]}"

    exports=$(nm -D --defined-only "$DEST_DIR/ntdll.so" "$DEST_DIR/win32u.so" | awk 'NF == 3 {print $3}' | sort -u)

    for lib in "${UNIX_LIBS[@]}"; do
        shipped="$DEST_DIR/$(basename "$lib")"
        missing=$(comm -13 <(nm -D --undefined-only "$shipped" | awk '{print $2}' | sort -u) \
                           <(nm -D --undefined-only "$lib" | awk '{print $2}' | sort -u) |
                  grep -v '@' | comm -23 - <(echo "$exports") || true)
        if [ -n "$missing" ]; then
            echo "$lib needs symbols that GE's ntdll.so/win32u.so don't export:" >&2
            echo "$missing" >&2
            exit 1
        fi

        strip --strip-unneeded "$lib"
        rm -f "$shipped"
        install -m 755 "$lib" "$shipped"
        echo "Installed $shipped"
    done

    for lib in "${WINDOWS_LIBS[@]}"; do
        shipped="$WINDOWS_DEST_DIR/$(basename "$lib")"
        rm -f "$shipped"
        install -m 755 "$lib" "$shipped"
        echo "Installed $shipped"
    done
}

case "$1" in
    prepare) prepare ;;
    build) build ;;
    *)
        echo "Usage: $0 prepare|build" >&2
        exit 1
        ;;
esac
