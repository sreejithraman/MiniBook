#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
# Modified for Stagehand by Stagehand contributors.
#
# Build the SwiftPM archives for a native dependency release on an Apple silicon Mac.
# In the extracted NativeSources archive, --offline uses its bundled sources.
set -euo pipefail
# Archives are shared with other builders, including users of a shared package cache.
umask 022
cd "$(dirname "$0")/.."
ROOT="$PWD"
OUTPUT="$ROOT/Artifacts/Native"
[[ $# == 0 || ( $# == 1 && $1 == --offline ) ]] || { echo "usage: $0 [--offline]" >&2; exit 2; }
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export COPYFILE_DISABLE=1 ZERO_AR_DATE=1
mkdir -p "$WORK/Source/Scripts" "$WORK/Release"
cp -R Scripts/build-deps.sh Scripts/native "$WORK/Source/Scripts/"
cp LICENSE LICENSE-APACHE NOTICE "$WORK/Source/"

# Archive the checked commit before any build can generate files in its source tree.
while read -r repo tag commit; do
    [[ -n "$repo" && "$repo" != '#'* ]] || continue
    name="${repo##*/}"
    echo "==> $repo $tag"
    if [[ ${1:-} == --offline ]]; then
        cp -Rp "$ROOT/$name" "$WORK/Source/"
        continue
    fi
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$tag" --no-checkout \
        "https://github.com/$repo.git" "$WORK/$name"
    if [[ "$(git -C "$WORK/$name" rev-parse HEAD)" != "$commit" ]]; then
        echo "error: $repo $tag does not match the pinned commit $commit" >&2
        exit 1
    fi
    git -C "$WORK/$name" archive --prefix="$name/" HEAD | tar -xf - -C "$WORK/Source"
done < "$WORK/Source/Scripts/native/sources"
cd "$WORK"
RECIPE=Source/Scripts/native
chmod -R u=rwX,go=rX Source
# Do not distribute builder account names or Finder metadata.
tar --no-xattrs --no-acls --uid 0 --gid 0 --uname root --gname wheel -czf Release/NativeSources.tar.gz Source

# name | OpenSSL target | SDK | minimum deployment flag
SLICES=(
    "macos|darwin64-arm64-cc|macosx|-mmacosx-version-min=26.0"
    "ios|ios64-xcrun|iphoneos|-mios-version-min=26.0"
    "ios-simulator|iossimulator-arm64-xcrun|iphonesimulator|-mios-simulator-version-min=26.0"
)
OPTIONS=(no-shared no-tests no-apps no-docs no-engine no-dso no-async no-ui-console no-comp no-ssl3
    no-dtls no-srp no-psk no-idea no-rc5 no-md2 no-mdc2 no-whirlpool no-sm2 no-sm3 no-sm4 no-gost no-zlib)
JOBS="$(sysctl -n hw.ncpu)"

build_openssl() (
    mkdir "$platform/build"
    cd "$platform/build"
    export CC="xcrun --sdk $sdk clang"
    export SOURCE_DATE_EPOCH
    # git archive sets file modification times to the commit time.
    SOURCE_DATE_EPOCH="$(stat -f %m ../../Source/openssl/Configure)"
    # OpenSSL embeds its configured paths and compiler flags in libcrypto.
    ../../Source/openssl/Configure "$target" "${OPTIONS[@]}" --prefix=/opt/stagehand --libdir=lib \
        --openssldir=/opt/stagehand/ssl "$deployment" >configure.log 2>&1 || { tail -40 configure.log; exit 1; }
    make -j"$JOBS" build_libs >build.log 2>&1 || { tail -40 build.log; exit 1; }
    make install_dev DESTDIR="$PWD/install" >install.log 2>&1 || { tail -40 install.log; exit 1; }
    prefix=install/opt/stagehand
    libtool -static -o ../libOpenSSL.a "$prefix/lib/libssl.a" "$prefix/lib/libcrypto.a"
    mv "$prefix/include" ../OpenSSL
)

compile_library() {
    local name="$1" file
    shift
    local objects=()
    for file in "$@"; do
        # The VNC client and common code each have a sockets.c.
        local object="$platform/${file//\//_}.o"
        xcrun --sdk "$sdk" clang -arch arm64 "$deployment" -O2 "${flags[@]}" -c "$file" -o "$object"
        objects+=("$object")
    done
    libtool -static -o "$platform/lib$name.a" "${objects[@]}"
}

for slice in "${SLICES[@]}"; do
    IFS='|' read -r platform target sdk deployment <<< "$slice"
    echo "==> Building for $platform"
    export SDKROOT
    SDKROOT="$(xcrun --sdk "$sdk" --show-sdk-path)"
    mkdir -p "$platform"/{CLibSRTP,LibSSH2,LibVNCClient}
    build_openssl

    # libsrtp uses its built-in AES-ICM and HMAC-SHA1 implementations.
    flags=(-DHAVE_CONFIG_H -I"$RECIPE/libsrtp" -ISource/libsrtp/include -ISource/libsrtp/crypto/include)
    compile_library CLibSRTP Source/libsrtp/srtp/srtp.c \
        Source/libsrtp/crypto/cipher/{cipher,cipher_test_cases,null_cipher,aes,aes_icm}.c \
        Source/libsrtp/crypto/hash/{auth,auth_test_cases,null_auth,hmac,sha1}.c \
        Source/libsrtp/crypto/kernel/{alloc,crypto_kernel,err,key}.c \
        Source/libsrtp/crypto/math/datatypes.c Source/libsrtp/crypto/replay/{rdb,rdbx}.c
    cp Source/libsrtp/include/srtp.h "$platform/CLibSRTP/"
    echo 'module CLibSRTP { header "srtp.h" export * }' > "$platform/CLibSRTP/module.modulemap"

    # crypto.c includes the selected OpenSSL implementation.
    flags=(-DHAVE_CONFIG_H -I"$RECIPE/libssh2" -ISource/libssh2/include -ISource/libssh2/src -I"$platform/OpenSSL")
    compile_library LibSSH2 \
        Source/libssh2/src/{agent,bcrypt_pbkdf,chacha,channel,cipher-chachapoly,comp,crypt,crypto}.c \
        Source/libssh2/src/{global,hostkey,keepalive,kex,knownhost,mac,misc,packet,pem,poly1305}.c \
        Source/libssh2/src/{publickey,scp,session,sftp,transport,userauth,userauth_kbd_packet,version}.c
    cp Source/libssh2/include/{libssh2,libssh2_sftp}.h "$platform/LibSSH2/"

    # rfbclient.c includes the individual decoders as templates. The JPEG functions are in the app's shim.
    flags=(-I"$RECIPE/libvncserver" -ISource/libvncserver/include -ISource/libvncserver/src/common
        -ISource/libvncserver/src/libvncclient -I"$platform/OpenSSL")
    compile_library LibVNCClient \
        Source/libvncserver/src/libvncclient/{cursor,listen,rfbclient,sockets,vncviewer,tls_openssl}.c \
        Source/libvncserver/src/common/{sockets,crypto_openssl,minilzo}.c
    mkdir "$platform/LibVNCClient/rfb"
    cp Source/libvncserver/include/rfb/{keysym,rfbclient,rfbproto,threading}.h "$platform/LibVNCClient/rfb/"
    cp "$RECIPE/libvncserver/rfb/rfbconfig.h" "$platform/LibVNCClient/rfb/"
    cp Source/libvncserver/src/common/{crypto,turbojpeg}.h "$platform/LibVNCClient/"
done
unset SDKROOT

package_library() {
    local name="$1" licence="$2" slice platform
    local args=()
    for slice in "${SLICES[@]}"; do
        platform="${slice%%|*}"
        args+=(-library "$WORK/$platform/lib$name.a" -headers "$WORK/$platform/$name")
    done
    xcodebuild -create-xcframework "${args[@]}" -output "$name.xcframework"
    cp "$licence" "$name.xcframework/LICENSE.txt"
    if [[ "$name" == LibVNCClient ]]; then
        cp Source/LICENSE "$name.xcframework/LICENSE-GPL-3.0.txt"
    fi
    zip -q -X -r "Release/$name.xcframework.zip" "$name.xcframework"
}

package_library OpenSSL Source/openssl/LICENSE.txt
package_library CLibSRTP Source/libsrtp/LICENSE
package_library LibSSH2 Source/libssh2/COPYING
package_library LibVNCClient Source/libvncserver/COPYING
cd Release
shasum -a 256 -- *.zip *.tar.gz | tee SHA256SUMS
mkdir -p "$OUTPUT"
cp ./*.zip ./*.tar.gz SHA256SUMS "$OUTPUT/"
echo "Wrote $OUTPUT"
