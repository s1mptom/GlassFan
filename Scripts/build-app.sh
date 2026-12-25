#!/bin/bash
# Assembles GlassFan.app from the SwiftPM build. No Xcode project needed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# In a hidden folder, or Spotlight offers it beside the installed one.
APP="$ROOT/.build/GlassFan.app"
CONFIG="${1:-release}"

# Version and build number go into Info.plist. A release sets them from its tag;
# a local build gets the last tag, or 0.1.0 before there is one.
VERSION="${GLASSFAN_VERSION:-$(git -C "$ROOT" describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-0.1.0}"
BUILD="${GLASSFAN_BUILD:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)}"

# A Developer ID identity signs for distribution, with the hardened runtime and a
# timestamp, which notarisation requires. Without one the app is signed ad hoc:
# enough to run, but a downloaded copy has to be let through Gatekeeper by hand.
IDENTITY="${GLASSFAN_SIGN_IDENTITY:-}"

cd "$ROOT"
echo "==> Building ($CONFIG)"
swift build -c "$CONFIG" --product GlassFan
swift build -c "$CONFIG" --product fanctld

BIN="$ROOT/.build/$CONFIG/GlassFan"
[[ -x "$BIN" ]] || { echo "no binary produced"; exit 1; }

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/GlassFan"

# Everything the app needs to install the daemon itself, so there is no separate
# download and no terminal step.
cp "$ROOT/.build/$CONFIG/fanctld"                    "$APP/Contents/Resources/fanctld"
cp "$ROOT/Scripts/install-daemon.sh"                 "$APP/Contents/Resources/"
cp "$ROOT/Scripts/uninstall-daemon.sh"               "$APP/Contents/Resources/"
cp "$ROOT/Scripts/com.glassfan.fanctld.plist"         "$APP/Contents/Resources/"

# An Icon Composer document, so the system lights the layers itself and recolours them
# for the dark, clear and tinted appearances. actool also writes an .icns beside it.
echo "==> Icon"
PARTIAL="$(mktemp)"
xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$APP/Contents/Resources" --app-icon AppIcon \
    --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist "$PARTIAL" \
    --errors --output-format human-readable-text >/dev/null
rm -f "$PARTIAL"
[[ -s "$APP/Contents/Resources/Assets.car" ]] || { echo "the icon was not built"; exit 1; }

# The interface's resources: the glass lens shader, compiled here rather than
# taken from SwiftPM. Xcode 27's build system compiles the package's .metal files
# into a library; Xcode 26's copies the source across uncompiled, and an app built
# with it had no shader at all. Laid out the way the newer build system lays it out.
echo "==> Shaders"
UIBUNDLE="$APP/Contents/Resources/GlassFan_GlassFanUI.bundle"
AIR="$(mktemp -d)"
mkdir -p "$UIBUNDLE/Contents/Resources"
for shader in "$ROOT"/Sources/GlassFanUI/Shaders/*.metal; do
    xcrun -sdk macosx metal -c -target air64-apple-macos26.0 -o "$AIR/$(basename "$shader" .metal).air" "$shader"
done
xcrun -sdk macosx metallib -o "$UIBUNDLE/Contents/Resources/default.metallib" "$AIR"/*.air
rm -rf "$AIR"
cat > "$UIBUNDLE/Contents/Info.plist" <<BUNDLEPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.glassfan.app.resources</string>
    <key>CFBundleName</key><string>GlassFan_GlassFanUI</string>
    <key>CFBundlePackageType</key><string>BNDL</string>
</dict>
</plist>
BUNDLEPLIST
[[ -s "$UIBUNDLE/Contents/Resources/default.metallib" ]] || { echo "the shader library was not built"; exit 1; }
chmod 755 "$APP/Contents/Resources/fanctld" "$APP/Contents/Resources/"*.sh

# The languages are declared because there are no .lproj folders to tell macOS: without
# them the menus, error messages and VoiceOver words it supplies are English in a
# Russian app.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>GlassFan</string>
    <key>CFBundleDisplayName</key><string>GlassFan</string>
    <key>CFBundleIdentifier</key><string>com.glassfan.app</string>
    <key>CFBundleExecutable</key><string>GlassFan</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
</dict>
</plist>
PLIST

if [[ -n "$IDENTITY" ]]; then
    echo "==> Signing with $IDENTITY"
    # Inside out: the daemon is a separate executable in Resources, and a bundle's
    # signature only seals it, it does not sign it.
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/Resources/fanctld"
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
    codesign --verify --strict --verbose=1 "$APP"
else
    # Ad-hoc signature: enough to run without a Developer ID.
    codesign --force --sign - --timestamp=none "$APP/Contents/Resources/fanctld" >/dev/null 2>&1 || true
    codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || {
        echo "codesign failed (app may still run)"; }
fi

echo "Built $APP ($VERSION, build $BUILD)"
