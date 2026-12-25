#!/bin/zsh
# Checks the app without Xcode: type-checks all iOS code against Apple's real interfaces
# (through Mac Catalyst) and runs the core checks on the Mac, both at the same time.
set -u
cd "${0:A:h}/.."
SDK=${HOUSESCAN_SDK:-$(xcrun --sdk macosx --show-sdk-path)}
# The Command Line Tools can ship an SDK that is newer than their compiler; MacOSX.sdk is the matching one.
[[ $SDK == /Library/Developer/CommandLineTools/* ]] && SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk
CACHE=${TMPDIR:-/tmp}/housescan-modules
IOS=$SDK/System/iOSSupport
OUT=$(mktemp -d)
swiftc -typecheck -module-cache-path $CACHE-ios -sdk $SDK -target arm64-apple-ios17.0-macabi -Fsystem $IOS/System/Library/Frameworks \
  -I $IOS/usr/lib/swift HouseScan/**/*.swift > $OUT/ios.log 2>&1 &
ios=$!
(swiftc -O -module-cache-path $CACHE-mac -sdk $SDK -target arm64-apple-macosx14.0 -o $OUT/checks HouseScan/Core/*.swift HouseScan/Rendering/*.swift Tests/*.swift \
  && $OUT/checks ${1:-$OUT}) > $OUT/core.log 2>&1 &
core=$!
wait $ios; a=$?
wait $core; b=$?
echo "== iOS type check: exit $a"; grep -E "error|warning" $OUT/ios.log
echo "== Core checks: exit $b"; cat $OUT/core.log
exit $((a + b))
