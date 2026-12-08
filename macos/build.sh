#!/bin/bash
set -euo pipefail
export COPYFILE_DISABLE=1

APP_NAME="AirLane"
EXECUTABLE_NAME="AirLane"
ICON_PATH="AppIcon.icns"
DIST_DIR="dist"
CODESIGN_ARGS=()
ARTIFACT_ZIP="${AIRLANE_ARTIFACT_ZIP:-}"
BUILD_CONFIGURATION="${AIRLANE_BUILD_CONFIGURATION:-release}"

clean_bundle_xattrs() {
    local bundle_path="$1"
    xattr -cr "$bundle_path" 2>/dev/null || true
    xattr -d -r com.apple.FinderInfo "$bundle_path" 2>/dev/null || true
    xattr -d -r com.apple.fileprovider.fpfs#P "$bundle_path" 2>/dev/null || true
    xattr -d -r com.apple.macl "$bundle_path" 2>/dev/null || true
    xattr -d -r com.apple.provenance "$bundle_path" 2>/dev/null || true
    xattr -d -r com.apple.ResourceFork "$bundle_path" 2>/dev/null || true
    while IFS= read -r -d '' item; do
        xattr -c "$item" 2>/dev/null || true
    done < <(find -H "$bundle_path" -xattr -print0 2>/dev/null)
}

resolve_codesign_args() {
    local identity="${SIGNING_IDENTITY:-GetBackMyWindowsCert}"

    if security find-identity -v -p codesigning | grep -q "$identity"; then
        CODESIGN_ARGS=(--force --sign "$identity")
        if [[ "$identity" == Developer\ ID\ Application:* ]]; then
            CODESIGN_ARGS+=(--timestamp --options runtime)
        fi
    else
        echo "⚠️  Certificate '$identity' not found, using ad-hoc signing"
        CODESIGN_ARGS=(--force --sign -)
    fi
}

echo "🚀 Building $APP_NAME ($BUILD_CONFIGURATION mode)..."
swift build -c "$BUILD_CONFIGURATION"
BUILD_DIR="${BUILD_DIR:-$(swift build -c "$BUILD_CONFIGURATION" --show-bin-path)}"

TMP_ROOT=$(mktemp -d /tmp/airlane-build.XXXXXX)
APP_BUNDLE="$TMP_ROOT/$APP_NAME.app"
DIST_BUNDLE="$DIST_DIR/$APP_NAME.app"

cleanup() {
    rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

echo "📦 Packaging $APP_NAME.app..."
rm -rf "$APP_NAME.app" "$DIST_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

# Copy Executable (Rename to match Info.plist CFBundleExecutable)
cp -X "$BUILD_DIR/$EXECUTABLE_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Copy Info.plist
cp -X Info.plist "$APP_BUNDLE/Contents/Info.plist"

# Copy Icon
if [ ! -f "$ICON_PATH" ]; then
    echo "❌ Missing required app icon: $ICON_PATH" >&2
    exit 1
fi
cp -X "$ICON_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

clean_bundle_xattrs "$APP_BUNDLE"

resolve_codesign_args
codesign "${CODESIGN_ARGS[@]}" --deep "$APP_BUNDLE"
clean_bundle_xattrs "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

if [ -n "$ARTIFACT_ZIP" ]; then
    rm -f "$ARTIFACT_ZIP"
    /usr/bin/ditto -c -k --keepParent --norsrc "$APP_BUNDLE" "$ARTIFACT_ZIP"
fi

mkdir -p "$DIST_DIR"
/usr/bin/ditto --norsrc "$APP_BUNDLE" "$DIST_BUNDLE"
clean_bundle_xattrs "$DIST_BUNDLE"

# Keep a repo-local copy for convenience.
/usr/bin/ditto --norsrc "$APP_BUNDLE" "$APP_NAME.app"
clean_bundle_xattrs "$APP_NAME.app"

echo "✅ Build Complete!"
echo "📂 Location: $(pwd)/$DIST_BUNDLE"
if [ -n "$ARTIFACT_ZIP" ]; then
    echo "📦 Artifact: $(pwd)/$ARTIFACT_ZIP"
fi

if [ "${CI:-}" = "true" ] || [ "${SKIP_LAUNCH:-}" = "1" ]; then
    echo "🤖 CI mode detected, skipping app restart."
else
    # 🚀 Kill existing process and restart (as per user instruction)
    echo "🔄 Restarting $APP_NAME..."
    pkill -x "$APP_NAME" || true
    open "$DIST_BUNDLE"
    echo "✨ $APP_NAME restarted successfully."
fi
