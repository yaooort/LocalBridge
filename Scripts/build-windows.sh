#!/bin/bash
# Builds LocalBridge for Windows. Runs on macOS, Linux, or Git Bash on Windows.
# Usage: ./Scripts/build-windows.sh [amd64 arm64]
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(sed -n 's/.*<key>CFBundleShortVersionString<\/key><string>\([^<]*\)<.*/\1/p' Resources/Info.plist)"
ARCHITECTURES=("$@")
if [ ${#ARCHITECTURES[@]} -eq 0 ]; then ARCHITECTURES=(amd64 arm64); fi
mkdir -p dist
cd windows
trap 'for ARCH in "${ARCHITECTURES[@]}"; do rm -f "rsrc_windows_$ARCH.syso"; done' EXIT
for ARCH in "${ARCHITECTURES[@]}"; do
    # Embed the icon, manifest and version information.
    go run github.com/tc-hib/go-winres@v0.3.3 make --in winres.json --arch "$ARCH" \
        --product-version "$VERSION.0" --file-version "$VERSION.0"
    OUTPUT="LocalBridge-$VERSION-windows-$ARCH.exe"
    CGO_ENABLED=0 GOOS=windows GOARCH="$ARCH" go build -tags desktop,production -trimpath \
        -ldflags "-s -w -H windowsgui" -o "../dist/$OUTPUT" .
    if command -v sha256sum >/dev/null; then
        (cd ../dist && sha256sum "$OUTPUT" > "$OUTPUT.sha256")
    else
        (cd ../dist && shasum -a 256 "$OUTPUT" > "$OUTPUT.sha256")
    fi
    printf 'Built: dist/%s\n' "$OUTPUT"
done
