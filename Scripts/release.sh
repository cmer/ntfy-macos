#!/bin/bash
# Builds, signs and releases ntfy Client to the Mac App Store and GitHub Releases.
#
#   Scripts/release.sh [VERSION] [appstore|github|all] [--draft] [--no-upload] [--allow-dirty]
#
#   VERSION        e.g. 1.2.0. Defaults to the v<version> tag on HEAD, so the usual flow is
#                  `git tag v1.2.0 && Scripts/release.sh`. If the tag doesn't exist yet, it's
#                  created on HEAD and pushed once the uploads succeed.
#   appstore       Upload to App Store Connect. The build lands in TestFlight; submit it for
#                  review in App Store Connect.
#   github         Developer ID sign, notarize and staple, then publish a GitHub release with
#                  a .dmg, a .zip, SHA256SUMS.txt and the Sparkle appcast.xml, and bump the
#                  Homebrew cask in cmer/homebrew-tap.
#   all            Both (default).
#   --draft        Create the GitHub release as a draft.
#   --no-upload    Build and sign locally only: no upload, notarization, tag or release.
#   --allow-dirty  Skip the clean working tree check.
#
# Publishing needs a "## VERSION" section in CHANGELOG.md (the GitHub release notes) and, for
# GitHub, release/notes/VERSION.md (Markdown, shown in Sparkle's update window).
#
# Signing is automatic and cloud-managed through the App Store Connect API key in
# Scripts/release.env, so no certificates or profiles are installed by hand. The build
# number is a UTC timestamp (YYYYMMDDHHMM); override it with BUILD=....
#
# The App Store build comes from the NtfyClient target. The GitHub build comes from
# NtfyClientDirect, which adds Sparkle; its updates are signed with the EdDSA key in the
# login keychain (Sparkle account org.bloomworks.ntfy).
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="ntfy Client"
SLUG=ntfy-Client
PROJECT=NtfyClient.xcodeproj
SCHEME=NtfyClient
DIRECT_SCHEME=NtfyClientDirect
BUNDLE_ID=org.bloomworks.ntfy
GH_REPO=cmer/ntfy-macos
TAP_REPO=cmer/homebrew-tap
CASK=ntfy-client
SPARKLE_KEY_ACCOUNT=org.bloomworks.ntfy
DERIVED=build/DerivedData
SPARKLE_BIN=$DERIVED/SourcePackages/artifacts/sparkle/Sparkle/bin

VERSION=""
TARGETS=all
DRAFT=0
UPLOAD=1
ALLOW_DIRTY=0
for arg in "$@"; do
  case "$arg" in
    appstore|github|all) TARGETS=$arg ;;
    --draft) DRAFT=1 ;;
    --no-upload) UPLOAD=0 ;;
    --allow-dirty) ALLOW_DIRTY=1 ;;
    -h|--help) sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    v[0-9]*|[0-9]*) VERSION=${arg#v} ;;
    *) echo "Unknown argument: $arg (see --help)" >&2; exit 2 ;;
  esac
done

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
die() { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }
wants() { [[ $TARGETS == "$1" || $TARGETS == all ]]; }

# --- Configuration --------------------------------------------------------------------------
ENV_FILE=Scripts/release.env
# shellcheck disable=SC1090
[[ -f $ENV_FILE ]] && source "$ENV_FILE"
: "${ASC_KEY_ID:?Set ASC_KEY_ID in $ENV_FILE (see Scripts/release.env.example)}"
: "${ASC_ISSUER_ID:?Set ASC_ISSUER_ID in $ENV_FILE}"
: "${ASC_KEY_PATH:?Set ASC_KEY_PATH in $ENV_FILE}"
: "${TEAM_ID:?Set TEAM_ID in $ENV_FILE}"
ASC_KEY_PATH=${ASC_KEY_PATH/#\~/$HOME}
[[ -f $ASC_KEY_PATH ]] || die "API key not found at $ASC_KEY_PATH"

XCODE_AUTH=(-allowProvisioningUpdates
            -authenticationKeyPath "$ASC_KEY_PATH"
            -authenticationKeyID "$ASC_KEY_ID"
            -authenticationKeyIssuerID "$ASC_ISSUER_ID")
NOTARY_AUTH=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")

# --- Version and tag ------------------------------------------------------------------------
if [[ -z $VERSION ]]; then
  HEAD_TAG=$(git tag --points-at HEAD --list 'v[0-9]*' | sort -V | tail -n1)
  [[ -n $HEAD_TAG ]] || die "Pass a version (Scripts/release.sh 1.2.0) or tag HEAD first (git tag v1.2.0)."
  VERSION=${HEAD_TAG#v}
fi
[[ $VERSION =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "Version must look like 1.2 or 1.2.3 (got '$VERSION')."
TAG=v$VERSION
BUILD=${BUILD:-$(date -u +%Y%m%d%H%M)}
OUT=build/release/$VERSION-$BUILD

TAG_EXISTS=0
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  TAG_EXISTS=1
  [[ $(git rev-list -n1 "$TAG") == $(git rev-parse HEAD) ]] || die "$TAG already exists on a different commit."
fi

# --- Preflight ------------------------------------------------------------------------------
if [[ $ALLOW_DIRTY == 0 && -n $(git status --porcelain) ]]; then
  die "Working tree has uncommitted changes. Commit them or pass --allow-dirty."
fi
# The "## VERSION" section of the changelog, without its heading.
CHANGES=$(awk -v version="$VERSION" '/^## / { found = ($2 == version); next } found' CHANGELOG.md | sed '/./,$!d')
NOTES=release/notes/$VERSION.md
if [[ $UPLOAD == 1 ]]; then
  [[ -n $CHANGES ]] || die "CHANGELOG.md has no '## $VERSION' section, or it's empty."
  if wants github; then [[ -s $NOTES ]] || die "Release notes missing: $NOTES"; fi
fi
command -v xcodegen >/dev/null || die "xcodegen is missing: brew install xcodegen"
if wants github && [[ $UPLOAD == 1 ]]; then
  command -v gh >/dev/null || die "gh is missing: brew install gh"
  gh auth status >/dev/null 2>&1 || die "gh isn't signed in: gh auth login"
  if gh release view "$TAG" >/dev/null 2>&1; then die "GitHub release $TAG already exists."; fi
fi
if wants github; then
  security find-generic-password -s https://sparkle-project.org -a "$SPARKLE_KEY_ACCOUNT" >/dev/null 2>&1 \
    || die "Sparkle key '$SPARKLE_KEY_ACCOUNT' isn't in the login keychain (generate_keys --account $SPARKLE_KEY_ACCOUNT)."
fi

echo "$APP_NAME $VERSION ($BUILD) · targets: $TARGETS · upload: $([[ $UPLOAD == 1 ]] && echo yes || echo no)"
mkdir -p "$OUT"

step "Generating Xcode project"
xcodegen generate --quiet

step "Running tests"
if ! xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -derivedDataPath "$DERIVED" \
     -destination 'platform=macOS' >"$OUT/tests.log" 2>&1; then
  grep -E "error:|✘|failed" "$OUT/tests.log" | tail -n 30 >&2 || true
  die "Tests failed. Full log: $OUT/tests.log"
fi
grep -E "^✔ Test run" "$OUT/tests.log" || true

# --- Archive --------------------------------------------------------------------------------
# archive SCHEME ENTITLEMENTS: archives to $OUT/SCHEME.xcarchive. Distribution builds get
# extra entitlements (time-sensitive notifications, iCloud) that local ad-hoc builds can't have.
archive() {
  local scheme=$1 entitlements=$2
  step "Archiving $scheme"
  xcodebuild archive -quiet \
    -project "$PROJECT" -scheme "$scheme" -configuration Release -derivedDataPath "$DERIVED" \
    -destination 'generic/platform=macOS' -archivePath "$OUT/$scheme.xcarchive" \
    MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
    CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM="$TEAM_ID" \
    CODE_SIGN_ENTITLEMENTS="$entitlements" \
    "${XCODE_AUTH[@]}"
}

# export_archive SCHEME METHOD DESTINATION(upload|export) DIR [extra plist XML]
export_archive() {
  local archive=$OUT/$1.xcarchive; shift
  local method=$1 destination=$2 dir=$3 extra=${4:-}
  local options=$OUT/ExportOptions-$method.plist
  [[ -n $extra ]] || extra="<key>signingStyle</key><string>automatic</string>"
  cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>$method</string>
	<key>destination</key><string>$destination</string>
	<key>teamID</key><string>$TEAM_ID</string>
	$extra
	<key>uploadSymbols</key><true/>
	<key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
  xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" -exportPath "$dir" \
    "${XCODE_AUTH[@]}"
}

# notarize FILE: submits to Apple's notary service and waits for the verdict.
notarize() {
  local file=$1 result id status
  result=$(xcrun notarytool submit "$file" "${NOTARY_AUTH[@]}" --wait --output-format json)
  id=$(plutil -extract id raw - <<<"$result")
  status=$(plutil -extract status raw - <<<"$result")
  if [[ $status != Accepted ]]; then
    xcrun notarytool log "$id" "${NOTARY_AUTH[@]}" >&2 || true
    die "Notarization of $(basename "$file") returned '$status' (submission $id)."
  fi
  echo "Notarized $(basename "$file") ($id)"
}

# --- App Store ------------------------------------------------------------------------------
if wants appstore; then
  archive "$SCHEME" NtfyClient/NtfyClient-Distribution.entitlements
  if [[ $UPLOAD == 1 ]]; then
    step "Signing and uploading to App Store Connect"
    export_archive "$SCHEME" app-store-connect upload "$OUT/AppStore"
  else
    step "Signing App Store build"
    export_archive "$SCHEME" app-store-connect export "$OUT/AppStore"
  fi
fi

# --- GitHub (Developer ID) ------------------------------------------------------------------
if wants github; then
  archive "$DIRECT_SCHEME" NtfyClient/NtfyClient-Direct-Distribution.entitlements
  # Cloud-managed Developer ID certificates need Account Holder approval, so Developer ID
  # builds are signed with the certificate in the local keychain and a profile made
  # through the API (needed for the time-sensitive notifications and iCloud entitlements).
  step "Preparing the Developer ID profile"
  CERT_SHA1=$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/ {print $2; exit}')
  [[ -n $CERT_SHA1 ]] || die "No Developer ID Application certificate in the keychain."
  PROFILE=$(ASC_KEY_ID=$ASC_KEY_ID ASC_ISSUER_ID=$ASC_ISSUER_ID ASC_KEY_PATH=$ASC_KEY_PATH \
    swift Scripts/asc-profile.swift "$BUNDLE_ID" "$BUNDLE_ID Developer ID" "$CERT_SHA1" USERNOTIFICATIONS_TIMESENSITIVE ICLOUD)

  step "Signing with Developer ID"
  export_archive "$DIRECT_SCHEME" developer-id export "$OUT/DeveloperID" "<key>signingStyle</key><string>manual</string>
	<key>signingCertificate</key><string>$CERT_SHA1</string>
	<key>provisioningProfiles</key><dict><key>$BUNDLE_ID</key><string>$PROFILE</string></dict>"
  APP="$OUT/DeveloperID/$APP_NAME.app"
  [[ -d $APP ]] || die "Export didn't produce $APP"
  ZIP=$OUT/$SLUG-$VERSION.zip
  DMG=$OUT/$SLUG-$VERSION.dmg

  if [[ $UPLOAD == 1 ]]; then
    step "Notarizing the app"
    ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
    notarize "$OUT/notarize.zip"
    rm "$OUT/notarize.zip"
    xcrun stapler staple -q "$APP"
  fi

  step "Packaging"
  ditto -c -k --keepParent "$APP" "$ZIP"
  STAGING=$OUT/dmg
  rm -rf "$STAGING" && mkdir -p "$STAGING"
  cp -R "$APP" "$STAGING/"
  ln -s /Applications "$STAGING/Applications"
  hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG"
  rm -rf "$STAGING"
  IDENTITY=$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application:.*\)$/\1/p' | head -n1)
  [[ -n $IDENTITY ]] || die "The exported app isn't signed with a Developer ID Application certificate."
  codesign --sign "$IDENTITY" --timestamp "$DMG"

  if [[ $UPLOAD == 1 ]]; then
    step "Notarizing the disk image"
    notarize "$DMG"
    xcrun stapler staple -q "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
    spctl --assess --type execute -v "$APP"
  fi
  (cd "$OUT" && shasum -a 256 "$(basename "$DMG")" "$(basename "$ZIP")" > SHA256SUMS.txt)
  [[ -d $APP/Contents/Frameworks/Sparkle.framework ]] || die "The GitHub build doesn't include Sparkle."
  [[ $("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -p) == \
     $(defaults read "$PWD/$APP/Contents/Info.plist" SUPublicEDKey) ]] \
    || die "SUPublicEDKey in the app doesn't match the Sparkle key '$SPARKLE_KEY_ACCOUNT'."
  # Sparkle installs the .zip; it checks the EdDSA signature against SUPublicEDKey first.
  # sign_update reading the keychain itself triggers an access prompt; generate_keys (which
  # created the item) doesn't, so export the key to a private temp file for the signing.
  KEY_DIR=$(mktemp -d)
  trap 'rm -rf "$KEY_DIR"' EXIT
  "$SPARKLE_BIN/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -x "$KEY_DIR/key" >/dev/null
  SPARKLE_SIGNATURE=$("$SPARKLE_BIN/sign_update" --ed-key-file - -p "$ZIP" < "$KEY_DIR/key")
  rm -rf "$KEY_DIR"
  [[ -n $SPARKLE_SIGNATURE ]] || die "sign_update didn't produce a signature."
fi
if wants appstore && [[ -d $OUT/AppStore ]]; then
  [[ ! -e $OUT/$SCHEME.xcarchive/Products/Applications/$APP_NAME.app/Contents/Frameworks/Sparkle.framework ]] \
    || die "The App Store build includes Sparkle."
fi

# write_appcast NOTES: the feed Sparkle reads from the latest GitHub release.
write_appcast() {
  local notes=$1
  cat > "$OUT/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>$APP_NAME</title>
    <item>
      <title>$VERSION</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>https://github.com/$GH_REPO/releases/tag/$TAG</sparkle:fullReleaseNotesLink>
      <description sparkle:format="markdown"><![CDATA[${notes//]]>/]] >}]]></description>
      <enclosure url="https://github.com/$GH_REPO/releases/download/$TAG/$(basename "$ZIP")"
        length="$(stat -f %z "$ZIP")" type="application/octet-stream"
        sparkle:edSignature="$SPARKLE_SIGNATURE" />
    </item>
  </channel>
</rss>
XML
}

# bump_cask: points the Homebrew cask at this release.
bump_cask() {
  local tap sha
  tap=$(mktemp -d)
  gh repo clone "$TAP_REPO" "$tap" -- -q --depth 1
  sha=$(shasum -a 256 "$ZIP" | awk '{print $1}')
  sed -i '' -E -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$sha\"/" \
    "$tap/Casks/$CASK.rb"
  if git -C "$tap" diff --quiet; then
    echo "Cask $CASK is already at $VERSION"
  else
    git -C "$tap" commit -qam "$CASK $VERSION"
    git -C "$tap" push -q
    echo "Cask $CASK updated to $VERSION"
  fi
  rm -rf "$tap"
}

if [[ $UPLOAD == 0 ]]; then
  step "Done. Signed builds are in $OUT (not uploaded or notarized)"
  exit 0
fi

# --- Tag and publish ------------------------------------------------------------------------
if [[ $TAG_EXISTS == 0 ]]; then
  step "Tagging $TAG"
  git tag -a "$TAG" -m "$APP_NAME $VERSION ($BUILD)"
fi
git push -q origin "$TAG"

if wants github; then
  # Created as a draft so the release never becomes "latest" without its appcast.
  step "Publishing GitHub release $TAG"
  gh release create "$TAG" "$DMG" "$ZIP" "$OUT/SHA256SUMS.txt" \
    --title "$APP_NAME $VERSION" --notes "$CHANGES" --generate-notes --verify-tag --draft >/dev/null
  write_appcast "$(cat "$NOTES")"
  gh release upload "$TAG" "$OUT/appcast.xml"
  if [[ $DRAFT == 0 ]]; then
    gh release edit "$TAG" --draft=false --latest >/dev/null
    step "Updating the Homebrew cask"
    bump_cask
  fi
  gh release view "$TAG" --json url -q .url
fi

step "Released $APP_NAME $VERSION ($BUILD)"
if wants appstore; then
  echo "App Store: the build shows up in TestFlight once processing finishes (usually 5-30 minutes)."
  echo "           Submit it for review from App Store Connect."
fi
