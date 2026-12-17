#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-release}"
signing_identity="${SPLITBAR_DEVELOPER_ID:-}"
local_cert="${SPLITBAR_SIGNING_CERT_SHA1:-}"
local_keychain="${SPLITBAR_SIGNING_KEYCHAIN:-}"
local_signing_config="$HOME/Library/Application Support/SplitBar Signing/identity.sha1"
if [[ -z "$signing_identity" && -z "$local_cert" && -r "$local_signing_config" ]]; then
  read -r local_cert < "$local_signing_config"
  if [[ -z "$local_keychain" ]]; then
    local_keychain="$(security login-keychain | sed 's/^[[:space:]]*"\(.*\)"$/\1/')"
  fi
fi
signing_args=(--sign -)
if [[ -n "$local_cert" ]]; then
  if [[ -n "$signing_identity" || ! "$local_cert" =~ ^[0-9a-fA-F]{40}$ ]]; then
    echo 'Select one signing identity. SPLITBAR_SIGNING_CERT_SHA1 must be a certificate fingerprint.' >&2
    exit 1
  fi
  signing_args=(--sign "$local_cert")
  if [[ -n "$local_keychain" ]]; then
    signing_args+=(--keychain "$local_keychain")
  fi
fi
if [[ -n "$signing_identity" ]]; then
  if [[ "$signing_identity" != "Developer ID Application: "* ]] ||
     ! security find-identity -v -p codesigning | grep -F "\"$signing_identity\"" >/dev/null; then
    printf '%s\n' 'Install a valid Developer ID Application certificate and its private key, then set SPLITBAR_DEVELOPER_ID to the full identity name.' >&2
    exit 1
  fi
  signing_args=(--sign "$signing_identity" --options runtime --timestamp)
fi
swift build -c "$configuration" --arch arm64
binary_dir="$(swift build -c "$configuration" --arch arm64 --show-bin-path)"
app=".build/package/SplitBar.app"
if [[ "${SPLITBAR_DESIGN_PREVIEW:-0}" == 1 ]]; then
  app="dist/design-preview/SplitBar Design Preview.app"
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_dir/SplitBar" "$app/Contents/MacOS/SplitBar"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ "${SPLITBAR_DESIGN_PREVIEW:-0}" == 1 ]]; then
  preview_plist="$app/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.splitbar.design-preview' "$preview_plist"
  /usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName SplitBar Design Preview' "$preview_plist"
  /usr/libexec/PlistBuddy -c 'Set :CFBundleName SplitBar Design Preview' "$preview_plist"
  /usr/libexec/PlistBuddy -c 'Set :CFBundleVersion 55' "$preview_plist"
  /usr/libexec/PlistBuddy -c 'Add :SplitBarDesignPreview bool true' "$preview_plist"
  /usr/libexec/PlistBuddy -c 'Set :SUEnableAutomaticChecks false' "$preview_plist"
fi
sparkle_artifacts=(.build/artifacts/*/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework)
framework="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/Frameworks"
ditto "${sparkle_artifacts[0]}" "$framework"
cp "$(dirname "$(dirname "$(dirname "${sparkle_artifacts[0]}")")")/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/SplitBar"
if [[ -n "$signing_identity" ]]; then
  version_dir="$framework/Versions/Current"
  for component in "$version_dir"/XPCServices/*.xpc "$version_dir/Autoupdate" "$version_dir/Updater.app" "$framework"; do
    codesign --force --preserve-metadata=entitlements "${signing_args[@]}" "$component"
  done
fi
icon=".build/SplitBar-AppIcon.icns"
icon_source="Resources/AppIcon.png"
if [ ! -f "$icon" ] || [ "$icon_source" -nt "$icon" ]; then
  mkdir -p .build/AppIcon.iconset
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$icon_source" --out ".build/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    doubled=$((size*2))
    sips -z "$doubled" "$doubled" "$icon_source" --out ".build/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns .build/AppIcon.iconset -o "$icon"
fi
cp -X "$icon" "$app/Contents/Resources/AppIcon.icns"
cp Resources/Localizations.json "$app/Contents/Resources/"
swift Scripts/MakeDMGBackground.swift .build/Install-1x.tiff .build/Install-2x.tiff
tiffutil -cathidpicheck .build/Install-1x.tiff .build/Install-2x.tiff -out "$app/Contents/Resources/Install.tiff"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")"
printf '%s:%s\n' "$bundle_id" "$build" > "$app/Contents/Resources/InstallerStamp"
helper="$app/Contents/Resources/SplitBarDemo.app"
mkdir -p "$helper/Contents/MacOS"
mkdir -p "$helper/Contents/Resources"
cp Resources/Localizations.json "$helper/Contents/Resources/"
cp -X "$icon" "$helper/Contents/Resources/AppIcon.icns"
cp "$binary_dir/SplitBar" "$helper/Contents/MacOS/SplitBar"
install_name_tool -add_rpath @executable_path/../../../../Frameworks "$helper/Contents/MacOS/SplitBar"
cp Resources/Info.plist "$helper/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.splitbar.practice' "$helper/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName SplitBar Practice' "$helper/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName SplitBar Practice' "$helper/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :LSUIElement false' "$helper/Contents/Info.plist"
xattr -dr com.apple.FinderInfo "$app" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$app" 2>/dev/null || true
sign_bundle() {
  local bundle="$1" identifier="$2"
  if [[ -n "$local_cert" ]]; then
    local requirement="identifier \"$identifier\" and certificate leaf = H\"$local_cert\""
    codesign --force "${signing_args[@]}" -r="designated => $requirement" "$bundle"
    codesign --verify -R="$requirement" "$bundle"
  else
    codesign --force "${signing_args[@]}" "$bundle"
  fi
}
sign_bundle "$helper" dev.splitbar.practice
sign_bundle "$app" "$bundle_id"
codesign --verify --deep --strict --verbose=2 "$app"
printf '\nBuilt: %s/%s\n' "$PWD" "$app"
