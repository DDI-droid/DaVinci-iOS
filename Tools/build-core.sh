#!/usr/bin/env bash
# The core for one Apple SDK, configured as DaVinci's own CI does, merged with OpenSSL into build/core/<sdk>/libdavinci_core.a.
set -euo pipefail

SDK=${1:?usage: build-core.sh iphoneos|iphonesimulator}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CORE="$ROOT/Vendor/DaVinci"
WORK="$ROOT/build/core-work/$SDK"
OUT="$ROOT/build/core/$SDK"
OPTIONS=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 -DDV_BUILD_TESTS=OFF -DDV_BUILD_BENCH=OFF -DDV_BUILD_QUIC=ON -DDV_BUILD_IPAD_CODE=ON)

case "$SDK" in
iphoneos) # ci.yml's ios-core job
    OPENSSL_TARGET=ios
    OPTIONS+=(-G Xcode)
    BUILD=(--config Release)
    TOOL=(-- -sdk iphoneos CODE_SIGNING_ALLOWED=NO)
    ;;
iphonesimulator) # quic.yml's ios-simulator build
    OPENSSL_TARGET=ios-simulator
    OPTIONS+=(-G Ninja -DCMAKE_OSX_SYSROOT=iphonesimulator -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_MACOSX_BUNDLE=OFF -DCMAKE_BUILD_TYPE=RelWithDebInfo)
    BUILD=(-j 4)
    TOOL=()
    ;;
*)
    echo "unknown SDK $SDK" >&2
    exit 1
    ;;
esac

OPENSSL="$HOME/openssl-apple/$OPENSSL_TARGET"
bash "$CORE/.github/apple/openssl.sh" "$OPENSSL_TARGET" "$OPENSSL"
OPTIONS+=("-DOPENSSL_ROOT_DIR=$OPENSSL" "-DOPENSSL_INCLUDE_DIR=$OPENSSL/include"
    "-DOPENSSL_SSL_LIBRARY=$OPENSSL/lib/libssl.a" "-DOPENSSL_CRYPTO_LIBRARY=$OPENSSL/lib/libcrypto.a")

cmake -S "$CORE" -B "$WORK" "${OPTIONS[@]}"
for target in dv_core dv_quic dv_render_metal dv_ipad_code; do
    cmake --build "$WORK" "${BUILD[@]}" --target "$target" ${TOOL[@]+"${TOOL[@]}"}
done

rm -rf "$OUT"
mkdir -p "$OUT/include"
# Cargo keeps a second copy of its library further down in release.
find "$WORK" -name '*.a' -not -path '*/release/*/*' > "$OUT/archives.txt"
cat "$OUT/archives.txt"
printf '%s\n' "$OPENSSL/lib/libssl.a" "$OPENSSL/lib/libcrypto.a" >> "$OUT/archives.txt"
xcrun libtool -static -no_warning_for_no_symbols -o "$OUT/libdavinci_core.a" -filelist "$OUT/archives.txt"
cp -R "$OPENSSL/include/openssl" "$OUT/include/"
ls -l "$OUT"
