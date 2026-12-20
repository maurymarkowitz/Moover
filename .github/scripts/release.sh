#!/bin/bash

set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RELEASE_TAG="${1:?Pass a release tag such as v1.2.3}"

if [[ ! "$RELEASE_TAG" =~ ^v[0-9]+(\.[0-9]+){1,3}$ ]]; then
    echo "Release tag must look like v1.2.3; got: $RELEASE_TAG" >&2
    exit 2
fi

VERSION="${RELEASE_TAG#v}"
TEAM_ID="${APPLE_TEAM_ID:?Set APPLE_TEAM_ID in the GitHub release environment}"
P12_BASE64="${DEVELOPER_ID_P12_BASE64:?Set DEVELOPER_ID_P12_BASE64 in the GitHub release environment}"
P12_PASSWORD="${DEVELOPER_ID_P12_PASSWORD:?Set DEVELOPER_ID_P12_PASSWORD in the GitHub release environment}"
NOTARY_KEY_ID="${APP_STORE_CONNECT_KEY_ID:?Set APP_STORE_CONNECT_KEY_ID in the GitHub release environment}"
NOTARY_ISSUER_ID="${APP_STORE_CONNECT_ISSUER_ID:?Set APP_STORE_CONNECT_ISSUER_ID in the GitHub release environment}"
NOTARY_PRIVATE_KEY="${APP_STORE_CONNECT_PRIVATE_KEY:?Set APP_STORE_CONNECT_PRIVATE_KEY in the GitHub release environment}"
SPARKLE_PRIVATE_KEY="${SPARKLE_EDDSA_PRIVATE_KEY:?Set SPARKLE_EDDSA_PRIVATE_KEY in the GitHub release environment}"

DIST_DIR="${ROOT_DIR}/dist/release"
DERIVED_DATA_DIR="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/MooverDerivedData"
ARCHIVE_PATH="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/Moover-${VERSION}.xcarchive"
KEYCHAIN_PATH="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/moover-release.keychain-db"
P12_PATH="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/developer-id.p12"
NOTARY_KEY_PATH="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/AuthKey.p8"
KEYCHAIN_PASSWORD="$(/usr/bin/openssl rand -hex 24)"

APP_BUNDLE="${ARCHIVE_PATH}/Products/Applications/Moover.app"
APP_ZIP="${DIST_DIR}/Moover-${VERSION}.zip"
NOTARY_ZIP="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/Moover-${VERSION}-notary.zip"
UPDATE_DIR="${DIST_DIR}/updates"
SITE_DIR="${DIST_DIR}/site"
APPCAST_PATH="${SITE_DIR}/appcast.xml"
CASK_PATH="${DIST_DIR}/Casks/moover.rb"

mkdir -p "$DIST_DIR/Casks" "$UPDATE_DIR" "$SITE_DIR"
rm -rf "$ARCHIVE_PATH" "$DERIVED_DATA_DIR" "$DIST_DIR/Casks" "$UPDATE_DIR" "$SITE_DIR"
mkdir -p "$DIST_DIR/Casks" "$UPDATE_DIR" "$SITE_DIR"

cleanup() {
    /usr/bin/security delete-keychain "$KEYCHAIN_PATH" >/dev/null 2>&1 || true
    /bin/rm -f "$P12_PATH" "$NOTARY_KEY_PATH" "$NOTARY_ZIP"
}
trap cleanup EXIT

printf '%s' "$P12_BASE64" | /usr/bin/base64 -D -o "$P12_PATH"
printf '%s' "$NOTARY_PRIVATE_KEY" > "$NOTARY_KEY_PATH"
chmod 600 "$P12_PATH" "$NOTARY_KEY_PATH"

/usr/bin/security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"
/usr/bin/security set-keychain-settings -lut 21600 "$KEYCHAIN_PATH"
/usr/bin/security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"
/usr/bin/security import "$P12_PATH" -k "$KEYCHAIN_PATH" -P "$P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
/usr/bin/security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"
/usr/bin/security list-keychains -d user -s "$KEYCHAIN_PATH"

if ! /usr/bin/security find-identity -v -p codesigning "$KEYCHAIN_PATH" | /usr/bin/grep 'Developer ID Application' >/dev/null; then
    echo "The imported certificate does not contain a Developer ID Application identity." >&2
    exit 1
fi

cd "$ROOT_DIR"

/usr/bin/xcodebuild \
    -resolvePackageDependencies \
    -project Moover.xcodeproj \
    -scheme Moover \
    -derivedDataPath "$DERIVED_DATA_DIR"

/usr/bin/xcodebuild \
    -project Moover.xcodeproj \
    -scheme Moover \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE_PATH" \
    -derivedDataPath "$DERIVED_DATA_DIR" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY='Developer ID Application' \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    CODE_SIGNING_REQUIRED=YES \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$VERSION" \
    archive

if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "The archive did not contain Moover.app: $APP_BUNDLE" >&2
    exit 1
fi

/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$NOTARY_ZIP"

/usr/bin/xcrun notarytool submit "$NOTARY_ZIP" \
    --key "$NOTARY_KEY_PATH" \
    --key-id "$NOTARY_KEY_ID" \
    --issuer "$NOTARY_ISSUER_ID" \
    --wait

/usr/bin/xcrun stapler staple "$APP_BUNDLE"
/usr/bin/xcrun stapler validate "$APP_BUNDLE"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$APP_ZIP"
SHA256="$(/usr/bin/shasum -a 256 "$APP_ZIP" | /usr/bin/awk '{print $1}')"

cat > "$CASK_PATH" <<CASK
cask "moover" do
  version "$VERSION"
  sha256 "$SHA256"

  url "https://github.com/maurymarkowitz/Moover/releases/download/$RELEASE_TAG/Moover-$VERSION.zip"
  name "Moover"
  desc "Convert video files for QuickTime and Home Sharing"
  homepage "https://github.com/maurymarkowitz/Moover"

  app "Moover.app"
end
CASK

cp -R "$ROOT_DIR/docs/." "$SITE_DIR/"

# Preserve the published feed so each release appends to the existing update history.
FEED_URL="https://maurymarkowitz.github.io/Moover/appcast.xml"
if ! /usr/bin/curl --fail --silent --show-error --location "$FEED_URL" -o "$UPDATE_DIR/appcast.xml"; then
    cp "$ROOT_DIR/docs/appcast.xml" "$UPDATE_DIR/appcast.xml"
fi

mv "$APP_ZIP" "$UPDATE_DIR/"
SPARKLE_TOOLS_DIR="$DERIVED_DATA_DIR/SourcePackages/artifacts/sparkle/Sparkle/bin"
GENERATE_APPCAST="$SPARKLE_TOOLS_DIR/generate_appcast"
if [[ ! -x "$GENERATE_APPCAST" ]]; then
    echo "Sparkle's generate_appcast tool was not found at $GENERATE_APPCAST" >&2
    exit 1
fi

DOWNLOAD_PREFIX="https://github.com/maurymarkowitz/Moover/releases/download/$RELEASE_TAG/"
printf '%s' "$SPARKLE_PRIVATE_KEY" | "$GENERATE_APPCAST" \
    --ed-key-file - \
    --download-url-prefix "$DOWNLOAD_PREFIX" \
    --link 'https://github.com/maurymarkowitz/Moover' \
    --maximum-versions 0 \
    --maximum-deltas 0 \
    -o "$APPCAST_PATH" \
    "$UPDATE_DIR"

cp "$APPCAST_PATH" "$DIST_DIR/appcast.xml"
cp "$CASK_PATH" "$DIST_DIR/moover.rb"
printf 'VERSION=%s\nRELEASE_TAG=%s\nAPP_ZIP=%s\nCASK_PATH=%s\nAPPCAST_PATH=%s\nSITE_DIR=%s\n' \
    "$VERSION" "$RELEASE_TAG" "$UPDATE_DIR/Moover-${VERSION}.zip" "$CASK_PATH" "$APPCAST_PATH" "$SITE_DIR" \
    > "$DIST_DIR/release.env"

echo "Prepared notarized release artifacts in $DIST_DIR"
