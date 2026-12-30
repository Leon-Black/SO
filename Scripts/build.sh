#!/bin/zsh
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$project_dir"
mkdir -p Build

xcodebuild -project SonosController.xcodeproj -scheme SonosController -configuration Release \
  -destination 'platform=macOS' -derivedDataPath Build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build > Build/build.log 2>&1 || {
  tail -80 Build/build.log
  exit 1
}

rm -rf "Build/SO!.app"
ditto "Build/DerivedData/Build/Products/Release/SO!.app" "Build/SO!.app"

cli_sign_identity="${SO_SIGN_IDENTITY-}"
cli_team_id="${SO_TEAM_ID-}"
cli_bundle_id="${SO_BUNDLE_ID-}"
cli_notary_profile="${SO_NOTARY_PROFILE-}"

local_release_config="$project_dir/Config/LocalRelease.env"
if [[ -f "$local_release_config" ]]; then
  source "$local_release_config"
fi

sign_identity="${cli_sign_identity:-${SO_SIGN_IDENTITY:--}}"
team_id="${cli_team_id:-${SO_TEAM_ID:-}}"
bundle_id="${cli_bundle_id:-${SO_BUNDLE_ID:-com.leon.sonoscontroller}}"
notary_profile="${cli_notary_profile:-${SO_NOTARY_PROFILE:-}}"
entitlements="$project_dir/Config/SonosController.entitlements"
sparkle_version="Build/SO!.app/Contents/Frameworks/Sparkle.framework/Versions/B"

if [[ "$sign_identity" == "-" ]]; then
  if [[ -d "$sparkle_version" ]]; then
    for item in \
      "$sparkle_version/Autoupdate" \
      "$sparkle_version/Updater.app" \
      "$sparkle_version/XPCServices/Installer.xpc" \
      "$sparkle_version/XPCServices/Downloader.xpc"; do
      [[ -e "$item" ]] && codesign --force -s - "$item"
    done
    codesign --force -s - "Build/SO!.app/Contents/Frameworks/Sparkle.framework"
  fi
  codesign --force --entitlements "$entitlements" -s - "Build/SO!.app"
  codesign --verify --deep --strict "Build/SO!.app"
else
  if [[ -d "$sparkle_version" ]]; then
    for item in \
      "$sparkle_version/Autoupdate" \
      "$sparkle_version/Updater.app" \
      "$sparkle_version/XPCServices/Installer.xpc" \
      "$sparkle_version/XPCServices/Downloader.xpc"; do
      [[ -e "$item" ]] && codesign --force --options runtime --timestamp --preserve-metadata=entitlements -s "$sign_identity" "$item"
    done
    codesign --force --options runtime --timestamp -s "$sign_identity" \
      "Build/SO!.app/Contents/Frameworks/Sparkle.framework"
  fi
  codesign --force --options runtime --timestamp --entitlements "$entitlements" -s "$sign_identity" "Build/SO!.app"
  if [[ -n "$team_id" ]]; then
    codesign --verify --deep --strict \
      -R "=anchor apple generic and identifier \"$bundle_id\" and certificate leaf[subject.OU] = \"$team_id\"" \
      "Build/SO!.app"
  else
    codesign --verify --deep --strict "Build/SO!.app"
  fi
fi

version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "Build/SO!.app/Contents/Info.plist")"
archive="Build/SO-v${version}.zip"
rm -f "$archive"
ditto -c -k --sequesterRsrc --keepParent "Build/SO!.app" "$archive"

print "Built: $project_dir/Build/SO!.app"
print "Archived: $project_dir/$archive"

if [[ "${1:-}" == "--notarize" ]]; then
  if [[ "$sign_identity" == "-" ]]; then
    print -u2 "Error: --notarize requires SO_SIGN_IDENTITY to be set in Config/LocalRelease.env or the environment."
    exit 1
  fi
  if [[ -z "$notary_profile" ]]; then
    print -u2 "Error: --notarize requires SO_NOTARY_PROFILE to be set in Config/LocalRelease.env or the environment."
    exit 1
  fi
  xcrun notarytool submit "$archive" --keychain-profile "$notary_profile" --wait
  xcrun stapler staple "Build/SO!.app"
  spctl --assess --type execute -vv "Build/SO!.app"
  rm -f "$archive"
  ditto -c -k --sequesterRsrc --keepParent "Build/SO!.app" "$archive"
  print "Notarized: $project_dir/$archive"
fi
