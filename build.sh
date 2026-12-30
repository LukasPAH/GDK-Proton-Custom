#!/bin/bash

export PROTON_VERSION="Proton11-20"

PROTON_RELEASE="https://github.com/GloriousEggroll/proton-ge-custom/releases/download/GE-${PROTON_VERSION}/GE-${PROTON_VERSION}-x86_64.tar.gz"

# Remove the output of a previous build.
rm -rf proton
rm -f GDK-Proton*.tar.gz

# Patch first, so a patch that no longer applies fails the build before the WineGDK build.
mkdir -p build
./build_ge_wine.sh prepare || exit 1

# Download and extract Proton GE.
curl -L $PROTON_RELEASE -o proton.tar.gz
mkdir -p "GDK-${PROTON_VERSION}"
tar -xf proton.tar.gz -C "GDK-${PROTON_VERSION}" --strip-components=1
rm -f proton.tar.gz

# Patch Proton python script to include extra dlls.
./patch_proton.sh || exit 1

# Download required mingw64 dlls
brotli=('brotli-1.2.0-1' 'libbrotlicommon libbrotlidec')
cares=('c-ares-1.34.8-1' 'libcares-2')
curl=('curl-8.20.0-1' 'libcurl-4')
gettext=('gettext-runtime-1.0-1' 'libintl-8 libasprintf-0')
libiconv=('libiconv-1.19-1' 'libiconv-2 libcharset-1')
libidn2=('libidn2-2.3.8-4' 'libidn2-0')
libpsl=('libpsl-0.21.5-3' 'libpsl-5')
libssh2=('libssh2-1.11.1-2' 'libssh2-1')
libunistring=('libunistring-1.4.2-1' 'libunistring-5')
nghttp2=('nghttp2-1.69.0-1' 'libnghttp2-14')
nghttp3=('nghttp3-1.9.0-1' 'libnghttp3-9')
ngtcp2=('ngtcp2-1.22.1-1' 'libngtcp2-16 libngtcp2_crypto_ossl-0 libngtcp2_crypto_gnutls-8')
openssl=('openssl-3.6.2-2' 'libcrypto-3-x64 libssl-3-x64')
zlib=('zlib-1.3.2-2' 'zlib1')
zstd=('zstd-1.5.7-2' 'libzstd')

packages=(brotli cares curl gettext libiconv libidn2 libpsl libssh2 libunistring nghttp2 nghttp3 ngtcp2 openssl zlib zstd)

mkdir -p build
cd build
mkdir -p extra
cd extra

declare -n package
for package in ${packages[@]}; do
    name=package[0]
    if [ name == "cares" ]; then
        name="c-ares"
    fi
    echo "Downloading ${package[0]}..."
    curl "https://repo.msys2.org/mingw/mingw64/mingw-w64-x86_64-${package[0]}-any.pkg.tar.zst" -o - | tar --zstd -x $(echo ${package[1]} | xargs printf -- 'mingw64/bin/%s.dll ')--transform "s/mingw64\/bin\///"
done

# Copy libngtcp2_crypto_ossl-0.dll to libngtcp2_crypto_ossl.dll
cp libngtcp2_crypto_ossl-0.dll libngtcp2_crypto_ossl.dll

# Rename libcurl-4.dll to XCurl.dll
mv libcurl-4.dll XCurl.dll

cd ..

# WineGDK dlls to ship: build directory => dll name.
declare -A dlls=(
    [xgameruntime]=xgameruntime
    [windows.ui.core.textinput]=windows.ui.core.textinput
    [windows.devices.enumeration]=windows.devices.enumeration
    [windows.applicationmodel]=windows.applicationmodel
    [windows.appruntime.bootstrap]=Microsoft.WindowsAppRuntime.Bootstrap
    [wintypes]=wintypes
    [twinapi.appcore]=twinapi.appcore
    [propsys]=propsys
    [windows.web]=windows.web
    [microsoft.windows.storage.pickers]=microsoft.windows.storage.pickers
)

# Those of the dlls above that also have a unix side.
unixlibs=(xgameruntime microsoft.windows.storage.pickers)

# Configure WineGDK.
../WineGDK/configure --enable-win64 --disable-tests || exit 1

# Build only the WineGDK dlls we ship; make builds what they depend on.
targets=()
for src in "${!dlls[@]}"; do
    targets+=("dlls/${src}/x86_64-windows/${dlls[$src]}.dll")
done
for unixlib in "${unixlibs[@]}"; do
    targets+=("dlls/${unixlib}/${unixlib}.so")
done
make -j$(nproc) "${targets[@]}" || exit 1

cd ..

# Copy wine extra dlls to proton directory.
cp -r build/extra/* "GDK-${PROTON_VERSION}/files/lib/wine/x86_64-windows"

# Copy the WineGDK dlls to proton directory.
for src in "${!dlls[@]}"; do
    dst=${dlls[$src]}
    cp -f "build/dlls/${src}/x86_64-windows/${dst}.dll" \
       "GDK-${PROTON_VERSION}/files/lib/wine/x86_64-windows/${dst}.dll"
done

# Copy the unix sides of those dlls to proton directory.
for unixlib in "${unixlibs[@]}"; do
    cp -f "build/dlls/${unixlib}/${unixlib}.so" "GDK-${PROTON_VERSION}/files/lib/wine/x86_64-unix/${unixlib}.so"
done

# Build GE-Proton's Wine libraries that have fixes in patches/wine, patched at the start.
./build_ge_wine.sh build || exit 1

# Update Proton wine.
touch "GDK-${PROTON_VERSION}/files/share/wine/wine.inf"
rm -rf "GDK-${PROTON_VERSION}/files/share/default_pfx"

# Repackage Proton GE with the patched files.
mkdir -p proton
mv "GDK-${PROTON_VERSION}" "proton/GDK-${PROTON_VERSION}"
tar -czf GDK-${PROTON_VERSION}-x86_64.tar.gz -C "proton" .
