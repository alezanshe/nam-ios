#!/bin/bash
set -euo pipefail

app="${1:-build-app/Build/Products/Release-iphoneos/NamIOS.app}"
output="${2:-NamIOS.ipa}"

if [[ ! -d "$app" || ! -f "$app/Info.plist" ]]; then
    echo "Build NamIOS.app first: $app" >&2
    exit 1
fi

# Prevent shipping an app without its native-resolution launch interface.
launch=$(/usr/libexec/PlistBuddy -c 'Print :UILaunchStoryboardName' "$app/Info.plist")
if [[ "$launch" != "LaunchScreen" || ! -d "$app/LaunchScreen.storyboardc" ]]; then
    echo "Missing compiled LaunchScreen: regenerate the Xcode project and rebuild." >&2
    exit 1
fi

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
mkdir -p "$staging/Payload" "$(dirname "$output")"
/usr/bin/ditto "$app" "$staging/Payload/NamIOS.app"
(cd "$staging" && /usr/bin/zip -qry "$staging/NamIOS.ipa" Payload)
mv "$staging/NamIOS.ipa" "$output"
echo "Unsigned IPA: $output"
