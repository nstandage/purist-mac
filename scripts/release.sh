#!/bin/sh
# Releases a new version to GitHub, where installed copies of Purist find it through Sparkle.
#   scripts/release.sh 0.2
# Run on the Mac that has the signing certificate and Sparkle's private key (in the login Keychain).
# With `gh` installed it commits the version bump, pushes and publishes. Without it, it says what to upload.
set -eu
cd "$(dirname "$0")/.."
version=${1:?usage: scripts/release.sh <version, such as 0.2>}
repo=nstandage/purist-mac
project=App/Purist.xcodeproj/project.pbxproj

[ -z "$(git status --porcelain)" ] || { echo "Commit or stash your changes first."; exit 1; }
[ "$(git branch --show-current)" = main ] || { echo "Releases are made from main."; exit 1; }
git fetch -q --tags origin # publishing makes the tag on GitHub
! git rev-parse -q --verify "refs/tags/v$version" >/dev/null || { echo "v$version already exists."; exit 1; }

# Sparkle compares the build number, so it goes up with every release.
build=$(($(sed -n 's/.*CURRENT_PROJECT_VERSION = \([0-9]*\);.*/\1/p' "$project" | head -1) + 1))
sed -i '' -e "s/CURRENT_PROJECT_VERSION = [0-9]*;/CURRENT_PROJECT_VERSION = $build;/g" -e "s/MARKETING_VERSION = [0-9.]*;/MARKETING_VERSION = $version;/g" "$project"
trap 'git checkout -q -- "$project"' EXIT

scripts/b.sh Release
app=.build/xcode/Build/Products/Release/Purist.app

# Sparkle's helpers come without a team signature, and Xcode signs only the framework around them.
# Sign them inside out with the app's own identity, then the app again.
identity=$(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=//p' | head -1)
framework=$app/Contents/Frameworks/Sparkle.framework
sign() { codesign --force --sign "$identity" --options runtime "$@"; }
sign "$framework/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$framework/Versions/B/XPCServices/Downloader.xpc"
sign "$framework/Versions/B/Autoupdate"
sign "$framework/Versions/B/Updater.app"
sign "$framework"
sign --preserve-metadata=entitlements "$app"
codesign --verify --deep --strict "$app"

out=.build/release/$version
rm -rf "$out"; mkdir -p "$out"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/Purist-$version.zip"
.build/xcode/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast \
	--download-url-prefix "https://github.com/$repo/releases/download/v$version/" "$out"
grep -q 'sparkle:edSignature' "$out/appcast.xml" || { echo "The appcast is not signed."; exit 1; }

trap - EXIT
git commit -qm "Release $version" "$project"
if command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
	git push -q origin main
	gh release create "v$version" "$out/Purist-$version.zip" "$out/appcast.xml" --repo "$repo" --target "$(git rev-parse HEAD)" --title "Purist $version" --generate-notes --latest
	echo "Released $version."
else
	echo
	echo "Built and signed. To publish:"
	echo "  1. git push"
	echo "  2. Open https://github.com/$repo/releases/new?tag=v$version"
	echo "  3. Attach both files in $PWD/$out and press Publish release."
	open "$out"
fi
