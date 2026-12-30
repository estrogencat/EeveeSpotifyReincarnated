#!/usr/bin/env bash
# builds the rootless .deb on linux, into packages/. run it in the tweak's source folder, with cyan installed
# (its Orion.framework goes into the deb) and a <theos dir> made by setup-theos.sh.
#
#   build-deb.sh <theos dir>

set -euo pipefail

export THEOS="${1:?usage: build-deb.sh <theos dir>}"
export THEOS_PACKAGE_SCHEME=rootless
# the ios tools go last: swift also builds programs for this machine, and those need its own linker
export PATH="$THEOS/shims:$PATH:$THEOS/toolchain/linux/iphone/bin"
export LD_LIBRARY_PATH="$THEOS/compat"

# kept in the theos folder, so only the first build makes it
if [ ! -f "$THEOS/lib/iphone/rootless/EeveeSwiftProtobuf.framework/Info.plist" ]; then
    SRC_DIR="$THEOS/swiftprotobuf" Tools/SwiftProtobufBuild/build-eeveeswiftprotobuf.sh
fi

# the two extra libraries are explained in setup-theos.sh; the real UIKit has to come before them.
# the karaoke shader is compiled on the phone, so nothing is lost without Apple's metal compiler
rm -rf packages
make package FINALPACKAGE=1 SKIP_KARAOKE_SHADER=1 \
    ADDITIONAL_LDFLAGS="--ld-path=$THEOS/toolchain/linux/iphone/bin/ld -L$THEOS/lib -framework UIKit -lEeveeSwiftUIKit -lEeveeUIKit"
python3 Tools/check-deb.py packages/*.deb
