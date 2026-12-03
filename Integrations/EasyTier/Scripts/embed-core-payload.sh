#!/bin/bash
set -euo pipefail

# Wrap the existing Rust archive; this does not compile Rust. Keep it out of
# the app's load commands so iOS 14 never resolves its iOS 15+ system symbols.
case "$PLATFORM_NAME" in
    iphoneos) slice=ios-arm64; supported_platform=iPhoneOS; triple=arm64-apple-ios15.0 ;;
    iphonesimulator) slice=ios-arm64-simulator; supported_platform=iPhoneSimulator; triple=arm64-apple-ios15.0-simulator ;;
    *) echo "Unsupported ET payload platform: $PLATFORM_NAME" >&2; exit 1 ;;
esac

integration_dir="$SRCROOT/Integrations/EasyTier"
archive="$integration_dir/Artifacts/VoidLinkEasyTier.xcframework/$slice/libvoidlink_easytier.a"
framework="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/VoidLinkEasyTierPayload.framework"
mkdir -p "$framework"

exports="$DERIVED_FILE_DIR/easytier-payload-exports.txt"
cat > "$exports" <<'EOF'
_vl_et_abi_version
_vl_et_start
_vl_et_status
_vl_et_import_config
_vl_et_set_forwards
_vl_et_stop
_vl_et_free_string
EOF

xcrun --sdk "$PLATFORM_NAME" clang -target "$triple" -isysroot "$SDKROOT" \
    -dynamiclib -Wl,-force_load,"$archive" -Wl,-dead_strip \
    -Wl,-exported_symbols_list,"$exports" \
    -install_name @rpath/VoidLinkEasyTierPayload.framework/VoidLinkEasyTierPayload \
    -framework Security -framework CoreFoundation -framework SystemConfiguration \
    -framework Foundation -framework Network -lresolv -liconv -lc++ \
    -o "$framework/VoidLinkEasyTierPayload"
xcrun strip -S -x "$framework/VoidLinkEasyTierPayload"

cat > "$framework/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>VoidLinkEasyTierPayload</string>
<key>CFBundleIdentifier</key><string>com.voidlink.easytier.payload</string>
<key>CFBundleName</key><string>VoidLinkEasyTierPayload</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>15.0</string>
<key>CFBundleSupportedPlatforms</key><array><string>$supported_platform</string></array>
</dict></plist>
EOF

if [[ "${CODE_SIGNING_ALLOWED:-NO}" == YES ]]; then
    /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" \
        ${OTHER_CODE_SIGN_FLAGS:-} "$framework"
fi
