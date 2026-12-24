#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
D=$(xcode-select -p)
F="$D/Library/Developer/Frameworks"
if [[ -d "$F/Testing.framework" ]]; then
  swift test -j 3 --disable-xctest --enable-swift-testing -Xswiftc "-F$F" -Xswiftc -plugin-path -Xswiftc "$D/usr/lib/swift/host/plugins/testing" -Xlinker "-F$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$D/Library/Developer/usr/lib"
else
  swift test -j 3 --disable-xctest --enable-swift-testing
fi
