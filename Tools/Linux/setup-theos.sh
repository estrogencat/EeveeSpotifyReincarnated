#!/usr/bin/env bash
# a Theos that can build the tweak on linux: Swift 6.3.2 from swift.org with the iOS parts of its macOS
# package, kabiroberai's Darwin linker tools and the iOS 26.5 SDK. needs no root, and does nothing when
# <dir> already has it.
#
#   setup-theos.sh <dir>

set -euo pipefail

SWIFT=6.3.2
DARWIN_TOOLS=2.4.0
UBUNTU=https://archive.ubuntu.com/ubuntu/pool/main
SDK=iPhoneOS26.5.sdk
SDK_COMMIT=1b92ff4a8928f582876e1d388d1381c6a0c59eb9
THEOS_COMMIT=86ef9717c65f587ed636d481ed7737861ef79597
STAMP="swift $SWIFT, darwin tools $DARWIN_TOOLS, sdk $SDK_COMMIT, theos $THEOS_COMMIT"

DIR="${1:?usage: setup-theos.sh <dir>}"
if [ "$(cat "$DIR/.eevee-setup" 2>/dev/null)" = "$STAMP" ]; then
    echo "theos is ready in $DIR"
    exit 0
fi

get() { curl -fsSL --retry 3 --retry-all-errors "$1" -o "$2"; }

# made beside <dir> and moved over at the end, so a failed setup never leaves half a toolchain behind
NEW="$DIR.new"
rm -rf "$NEW"
mkdir -p "$NEW/tmp"
cd "$NEW/tmp"

echo "downloading (about 2.6 GB)"
BASE="https://download.swift.org/swift-$SWIFT-release"
get "$BASE/xcode/swift-$SWIFT-RELEASE/swift-$SWIFT-RELEASE-osx.pkg" mac.pkg & P1=$!
get "$BASE/ubuntu2404/swift-$SWIFT-RELEASE/swift-$SWIFT-RELEASE-ubuntu24.04.tar.gz" linux.tgz & P2=$!
get "https://github.com/kabiroberai/darwin-tools-linux/releases/download/v$DARWIN_TOOLS/darwin-tools-ubuntu24.04.tar.gz" darwin.tgz & P3=$!
# ubuntu 24.04's libxml2, which Swift is linked to and newer systems no longer have
get "$UBUNTU/libx/libxml2/libxml2_2.9.14+dfsg-1.3ubuntu3_amd64.deb" libxml2.deb
get "$UBUNTU/i/icu/libicu74_74.2-1ubuntu3_amd64.deb" libicu.deb
git init -q theos
git -C theos fetch -q --depth 1 https://github.com/theos/theos.git "$THEOS_COMMIT"
git -C theos checkout -q FETCH_HEAD
git -C theos submodule update -q --init --recursive --depth 1
git init -q sdks
git -C sdks remote add origin https://github.com/xybp888/iOS-SDKs.git
git -C sdks config remote.origin.promisor true
git -C sdks fetch -q --depth 1 --filter=blob:none origin "$SDK_COMMIT"
git -C sdks sparse-checkout set "$SDK"
git -C sdks checkout -q "$SDK_COMMIT"
wait $P1; wait $P2; wait $P3

echo "unpacking"
mkdir -p linux/host linux/iphone mac
tar -xzf linux.tgz --strip-components=2 -C linux/host
PAYLOAD="$(bsdtar -tf mac.pkg | grep -E '(^|/)Payload$' | head -1)"
bsdtar -xOf mac.pkg "$PAYLOAD" | bsdtar -xf - -C mac './usr/lib/swift/*' './usr/lib/clang/*'

# every host file linked into the iphone tree, then the libraries swapped for the macOS package's
cp -as "$PWD/linux/host/." linux/iphone/
find linux/iphone -type l -lname "$PWD/linux/*" -print0 | while IFS= read -r -d '' link; do
    ln -sfnr "$(readlink "$link")" "$link"
done
rm -rf linux/iphone/lib/swift linux/iphone/lib/swift_static
cp -a mac/usr/lib/swift linux/iphone/lib/
rm -rf linux/iphone/lib/swift/clang
cp -a linux/host/lib/swift/clang linux/iphone/lib/swift/
cp -a mac/usr/lib/clang/*/lib/darwin linux/iphone/lib/clang/*/lib/
tar -xzf darwin.tgz
dpkg-deb -x libxml2.deb compat
dpkg-deb -x libicu.deb compat

mkdir -p theos/toolchain theos/sdks
mv linux theos/toolchain/linux
ln -sfn linux/iphone theos/toolchain/swift
mv "sdks/$SDK" theos/sdks/
mv compat/usr/lib/x86_64-linux-gnu theos/compat

# the linker finds none of UIKit's Swift names in UIKit.tbd, so they are written out as two small libraries:
# the ones that apps from before ios 17 take from libswiftUIKit ("$ld$previous" there), and UIKit's own.
library() {
    printf '%s\n' '--- !tapi-tbd' 'tbd-version: 4' 'targets: [ arm64-ios, arm64e-ios ]' "install-name: $1" \
        'exports:' '  - targets: [ arm64-ios, arm64e-ios ]' '    symbols:'
    sed "s/.*/      - '&'/"
    echo '...'
}
grep -oE "'[^']+'" "theos/sdks/$SDK/System/Library/Frameworks/UIKit.framework/UIKit.tbd" | tr -d "'" | sort -u > names
sed -nE 's|^.ld.previous./usr/lib/swift/libswiftUIKit\.dylib.[0-9.]+.2.12\.2.17\.0.(_.*).$|\1|p' names | sort -u > old
grep '^_\$s' names | sort -u | comm -23 - old > own
library /usr/lib/swift/libswiftUIKit.dylib < old > theos/lib/libEeveeSwiftUIKit.tbd
library /System/Library/Frameworks/UIKit.framework/UIKit < own > theos/lib/libEeveeUIKit.tbd

# the build asks xcrun where the SDK is, and to run tools that are already on PATH
mkdir -p theos/shims
cat > theos/shims/xcrun <<'EOF'
#!/bin/sh
sdk="$(dirname "$(dirname "$(readlink -f "$0")")")/sdks/iPhoneOS26.5.sdk"
case "$1" in --sdk|-sdk) shift 2 ;; esac
[ "$1" = "--show-sdk-path" ] && { echo "$sdk"; exit 0; }
exec "$@"
EOF
# plain swiftc looks for the ios libraries in its linux folder; Theos passes their place itself
cat > theos/shims/swiftc <<'EOF'
#!/bin/sh
toolchain="$(dirname "$(dirname "$(readlink -f "$0")")")/toolchain/linux/iphone"
PATH="$toolchain/bin:$PATH" exec "$toolchain/bin/swiftc" -resource-dir "$toolchain/lib/swift" "$@"
EOF
chmod +x theos/shims/*

echo "$STAMP" > theos/.eevee-setup
rm -rf "$DIR"
mv theos "$DIR"
rm -rf "$NEW"
echo "theos is ready in $DIR"
