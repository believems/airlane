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

# Signing identity resolution, in priority order:
#   1. SIGNING_IDENTITY env var — explicit override (e.g. a Developer ID
#      Application identity, which additionally gets hardened runtime).
#      The value must be the exact quoted display name from
#      `security find-identity -v -p codesigning` (including the "(TEAMID)"
#      suffix); a mismatch falls back to ad-hoc silently (see the warning
#      below). For distribution builds, verify the Authority with
#      `codesign -dv` afterwards — see docs/DISTRIBUTION.md.
#   2. "Apple Development: …" — a real Apple team identity in the login
#      keychain. Preferred over self-signed for local development and
#      personal use: the signature carries a verifiable Authority chain and
#      TeamIdentifier. Cross-machine distribution is NOT covered by this
#      identity — set SIGNING_IDENTITY explicitly to a "Developer ID
#      Application" identity (path 1) for distribution builds. When several
#      team identities exist the first listed one wins; name a different
#      one explicitly via SIGNING_IDENTITY.
#   3. "AirLane Development" — self-signed codesigning certificate in the
#      login keychain. A named identity stays stable across launches, so the
#      system keeps granting notification authorization to the same app;
#      ad-hoc ("-") re-signs every build into a different identity and the
#      notification permission is denied on each launch.
#   4. "-" — ad-hoc fallback when no env var and no keychain certificate is
#      available.
resolve_codesign_args() {
    local identity="${SIGNING_IDENTITY:-}"

    # Capture the listing before matching: piping into `grep -q` races with
    # SIGPIPE under pipefail (grep exits on the first match while security
    # keeps writing, so the pipeline fails and a present identity is misread
    # as missing), and a regex metacharacter in an identity name would skew
    # the pattern. Literal substring matching on the captured text avoids
    # both. A failed listing (no keychain, no identities) reads as empty and
    # falls through to the ad-hoc path.
    local identity_listing
    identity_listing="$(security find-identity -v -p codesigning)" || identity_listing=""

    if [[ -z "$identity" ]]; then
        # Apple Development team identity first: single-process awk extraction
        # (no pipe/SIGPIPE under pipefail), first match wins.
        identity="$(awk 'match($0, /"Apple Development:[^"]+"/) { print substr($0, RSTART+1, RLENGTH-2); exit }' <<<"$identity_listing")"
        if [[ -z "$identity" ]] && [[ "$identity_listing" == *'"AirLane Development"'* ]]; then
            identity="AirLane Development"
        fi
        if [[ -z "$identity" ]]; then
            identity="-"
            echo "⚠️  No 'Apple Development' or 'AirLane Development' identity in the keychain, using ad-hoc signing"
        fi
    fi

    if [[ "$identity" == "-" ]] || [[ "$identity_listing" == *"\"$identity\""* ]]; then
        CODESIGN_ARGS=(--force --sign "$identity")
        if [[ "$identity" == Developer\ ID\ Application:* ]]; then
            CODESIGN_ARGS+=(--timestamp --options runtime)
        fi
    else
        echo "⚠️  Certificate '$identity' not found, using ad-hoc signing"
        CODESIGN_ARGS=(--force --sign -)
    fi
}

echo "🚀 Building $APP_NAME ($BUILD_CONFIGURATION mode, universal x86_64+arm64)..."
# Universal 构建：--arch 双架构使产物为 x86_64+arm64 胖二进制（macOS 13 Intel 实机可跑）。
# SwiftPM 多架构构建的产物目录与单架构不同（随工具链布局而异，本工具链为
# .build/out/Products/<Config>/），故下方 --show-bin-path 查询必须带同样的
# --arch 参数才能取到多架构产物路径；两处参数保持同步。
swift build -c "$BUILD_CONFIGURATION" --arch x86_64 --arch arm64
BUILD_DIR="${BUILD_DIR:-$(swift build -c "$BUILD_CONFIGURATION" --arch x86_64 --arch arm64 --show-bin-path)}"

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

# Copy localizations: per-language lproj directories carrying InfoPlist.strings
# (permission-prompt localization). English stays in the base Info.plist
# (CFBundleDevelopmentRegion); zh-Hans carries its own translation.
for lproj in *.lproj; do
    [ -d "$lproj" ] || continue
    mkdir -p "$APP_BUNDLE/Contents/Resources/$lproj"
    cp -X "$lproj"/*.strings "$APP_BUNDLE/Contents/Resources/$lproj/" 2>/dev/null || true
done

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
    # 等待旧实例退出后再 open：App 经 signal(SIG_IGN)+DispatchSource 处置
    # SIGTERM（处置走主 runloop），主线程死锁时信号无人处置、旧实例对
    # SIGTERM 免疫而冻死不退——open 在旧实例仍存活时无法可靠唤起新包。
    # 故轮询等待（0.2s 步进、上限约 5s），超时仍存活则 SIGKILL 兜底强杀
    # （SIGKILL 不可捕获，不依赖 App 内任何存活路径），短等其退尽后再
    # open。
    for _ in $(seq 1 25); do
        pgrep -x "$APP_NAME" >/dev/null 2>&1 || break
        sleep 0.2
    done
    if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
        echo "⚠️  $APP_NAME did not exit on SIGTERM within 5s, falling back to SIGKILL..."
        pkill -9 -x "$APP_NAME" || true
        for _ in $(seq 1 10); do
            pgrep -x "$APP_NAME" >/dev/null 2>&1 || break
            sleep 0.2
        done
    fi
    open "$DIST_BUNDLE"
    echo "✨ $APP_NAME restarted successfully."
fi
