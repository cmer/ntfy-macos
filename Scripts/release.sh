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
#                  a .dmg, a .zip and SHA256SUMS.txt.
#   all            Both (default).
#   --draft        Create the GitHub release as a draft.
#   --no-upload    Build and sign locally only: no upload, notarization, tag or release.
#   --allow-dirty  Skip the clean working tree check.
#
# Signing is automatic and cloud-managed through the App Store Connect API key in
# Scripts/release.env, so no certificates or profiles are installed by hand. The build
# number is a UTC timestamp (YYYYMMDDHHMM); override it with BUILD=....
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="ntfy Client"
SLUG=ntfy-Client
PROJECT=NtfyClient.xcodeproj
SCHEME=NtfyClient
BUNDLE_ID=org.bloomworks.ntfy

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
    -h|--help) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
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
ARCHIVE=$OUT/$SCHEME.xcarchive

TAG_EXISTS=0
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  TAG_EXISTS=1
  [[ $(git rev-list -n1 "$TAG") == $(git rev-parse HEAD) ]] || die "$TAG already exists on a different commit."
fi

# --- Preflight ------------------------------------------------------------------------------
if [[ $ALLOW_DIRTY == 0 && -n $(git status --porcelain) ]]; then
  die "Working tree has uncommitted changes. Commit them or pass --allow-dirty."
fi
command -v xcodegen >/dev/null || die "xcodegen is missing: brew install xcodegen"
if wants github && [[ $UPLOAD == 1 ]]; then
  command -v gh >/dev/null || die "gh is missing: brew install gh"
  gh auth status >/dev/null 2>&1 || die "gh isn't signed in: gh auth login"
  if gh release view "$TAG" >/dev/null 2>&1; then die "GitHub release $TAG already exists."; fi
fi

echo "$APP_NAME $VERSION ($BUILD) · targets: $TARGETS · upload: $([[ $UPLOAD == 1 ]] && echo yes || echo no)"
mkdir -p "$OUT"

step "Generating Xcode project"
xcodegen generate --quiet

step "Running tests"
if ! xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -derivedDataPath build/DerivedData \
     -destination 'platform=macOS' >"$OUT/tests.log" 2>&1; then
  grep -E "error:|✘|failed" "$OUT/tests.log" | tail -n 30 >&2 || true
  die "Tests failed. Full log: $OUT/tests.log"
fi
grep -E "^✔ Test run" "$OUT/tests.log" || true

# --- Archive (once, shared by both destinations) --------------------------------------------
# Distribution builds get extra entitlements (time-sensitive notifications) that local
# ad-hoc builds can't have.
step "Archiving"
xcodebuild archive -quiet \
  -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" \
  CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM="$TEAM_ID" \
  CODE_SIGN_ENTITLEMENTS=NtfyClient/NtfyClient-Distribution.entitlements \
  "${XCODE_AUTH[@]}"

# export_archive METHOD DESTINATION(upload|export) DIR [extra plist XML]
export_archive() {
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
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$options" -exportPath "$dir" \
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
  if [[ $UPLOAD == 1 ]]; then
    step "Signing and uploading to App Store Connect"
    export_archive app-store-connect upload "$OUT/AppStore"
  else
    step "Signing App Store build"
    export_archive app-store-connect export "$OUT/AppStore"
  fi
fi

# --- GitHub (Developer ID) ------------------------------------------------------------------
if wants github; then
  # Cloud-managed Developer ID certificates need Account Holder approval, so Developer ID
  # builds are signed with the certificate in the local keychain and a profile made
  # through the API (needed for the time-sensitive notifications entitlement).
  step "Preparing the Developer ID profile"
  CERT_SHA1=$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/ {print $2; exit}')
  [[ -n $CERT_SHA1 ]] || die "No Developer ID Application certificate in the keychain."
  PROFILE=$(ASC_KEY_ID=$ASC_KEY_ID ASC_ISSUER_ID=$ASC_ISSUER_ID ASC_KEY_PATH=$ASC_KEY_PATH \
    swift Scripts/asc-profile.swift "$BUNDLE_ID" "$BUNDLE_ID Developer ID" "$CERT_SHA1" USERNOTIFICATIONS_TIMESENSITIVE)

  step "Signing with Developer ID"
  export_archive developer-id export "$OUT/DeveloperID" "<key>signingStyle</key><string>manual</string>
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
fi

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
  step "Publishing GitHub release $TAG"
  RELEASE_FLAGS=(--title "$APP_NAME $VERSION" --generate-notes --verify-tag)
  [[ $DRAFT == 1 ]] && RELEASE_FLAGS+=(--draft)
  gh release create "$TAG" "$DMG" "$ZIP" "$OUT/SHA256SUMS.txt" "${RELEASE_FLAGS[@]}"
fi

step "Released $APP_NAME $VERSION ($BUILD)"
if wants appstore; then
  echo "App Store: the build shows up in TestFlight once processing finishes (usually 5-30 minutes)."
  echo "           Submit it for review from App Store Connect."
fi
