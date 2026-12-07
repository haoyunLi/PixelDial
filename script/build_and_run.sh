#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-run}"
app="$PWD/dist/PixelDial.app"
contents="$app/Contents"
mkdir -p .build/clang-cache "$contents/MacOS" "$contents/Resources"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
swift build -debug-info-format none --scratch-path "$PWD/.build/release-build" --disable-sandbox --cache-path "$PWD/.build/spm-cache" --manifest-cache local -c release --product PixelDial
bin="$(swift build -debug-info-format none --scratch-path "$PWD/.build/release-build" --disable-sandbox --cache-path "$PWD/.build/spm-cache" --manifest-cache local -c release --show-bin-path)"
cp "$bin/PixelDial" "$contents/MacOS/PixelDial"
xcrun clang -O2 -mmacosx-version-min=14.0 -fmodules -fmodules-cache-path="$CLANG_MODULE_CACHE_PATH" -IVendor/m1ddc/headers Vendor/m1ddc/sources/*.m -F"$(xcrun --show-sdk-path)/System/Library/PrivateFrameworks" -framework CoreDisplay -o "$contents/MacOS/m1ddc"
cp -R Sources/PixelDial/Localization/*.lproj "$contents/Resources/"
cp Resources/Info.plist "$contents/Info.plist"
cp Resources/PixelDial.icns Vendor/m1ddc/LICENSE "$contents/Resources/"
codesign --force -s - "$contents/MacOS/m1ddc"
codesign --force -s - "$app"
if [[ "$mode" == --build ]]; then exit 0; fi
if pgrep -x PixelDial >/dev/null; then
    osascript -e 'tell application id "local.pixeldial.menu" to quit'
    for i in {1..30}; do pgrep -x PixelDial >/dev/null || break; sleep 0.1; done
fi
case "$mode" in
    run) open -n "$app" ;;
    --verify) open -n "$app"; sleep 1; pgrep -x PixelDial ;;
    --debug) lldb -- "$contents/MacOS/PixelDial" ;;
    --logs|--telemetry) open -n "$app"; /usr/bin/log stream --info --predicate 'process == "PixelDial"' ;;
    *) echo "Unknown build option $mode" >&2; exit 2 ;;
esac

