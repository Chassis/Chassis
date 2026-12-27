#!/bin/bash
# Publish a Chassis base box to GitHub Releases and add it to boxes/chassis.json, the
# catalog Vagrant reads to find boxes. Run this on the host computer and not
# inside the virtual machine.
#
# Usage: bash release-box.sh [--dry-run] VERSION ARCHITECTURE BOX_FILE
#   e.g. bash release-box.sh 6.1.0 amd64 chassis.box
#
# Run it once per architecture. The second run adds its box to the same release.
# If it fails part way through, it's safe to run the same command again.
#
# Requires the GitHub CLI (https://cli.github.com), logged in, and jq.

set -euo pipefail

REPO="${CHASSIS_REPO:-Chassis/Chassis}"
BOX="chassis/chassis"
PROVIDER="virtualbox"
CATALOG="$(cd "$(dirname "$0")" && pwd)/boxes/chassis.json"
# GitHub requires each release file to be under 2 GiB.
MAX_SIZE=2147483648

fail() {
	echo "Error: $*" >&2
	exit 1
}

DRY_RUN=false
if [ "${1:-}" = "--dry-run" ]; then
	DRY_RUN=true
	shift
fi

[ $# -eq 3 ] || fail "usage: bash release-box.sh [--dry-run] VERSION ARCHITECTURE BOX_FILE"
VERSION="$1"
ARCHITECTURE="$2"
BOX_FILE="$3"

# Check everything we can before changing anything.
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "'$VERSION' isn't a MAJOR.MINOR.PATCH version."
case "$ARCHITECTURE" in
	amd64|arm64) ;;
	*) fail "the architecture must be amd64 or arm64." ;;
esac
[ -f "$BOX_FILE" ] || fail "$BOX_FILE doesn't exist."
for COMMAND in gh jq shasum tar; do
	command -v "$COMMAND" > /dev/null || fail "$COMMAND isn't installed."
done
gh auth status > /dev/null 2>&1 || fail "the GitHub CLI isn't logged in. Run: gh auth login"

SIZE=$(wc -c < "$BOX_FILE" | tr -d ' ')
[ "$SIZE" -lt "$MAX_SIZE" ] || fail "$BOX_FILE is $SIZE bytes. GitHub's limit is 2 GiB."

echo "Checking $BOX_FILE..."
CONTENTS=$(tar -tf "$BOX_FILE") || fail "$BOX_FILE isn't a readable box."
METADATA=$(grep -E '^(\./)?metadata\.json$' <<< "$CONTENTS") || fail "$BOX_FILE has no metadata.json."
BOX_PROVIDER=$(tar -xOf "$BOX_FILE" "$METADATA" | jq -r .provider)
[ "$BOX_PROVIDER" = "$PROVIDER" ] || fail "$BOX_FILE is for $BOX_PROVIDER, not $PROVIDER."
CHECKSUM=$(shasum -a 256 "$BOX_FILE" | cut -d ' ' -f 1)

if [ -f "$CATALOG" ]; then
	jq -e '.versions | type == "array"' "$CATALOG" > /dev/null || fail "$CATALOG isn't a valid catalog."
fi

# Boxes get their own tags so they don't clash with Chassis release tags.
TAG="box-$VERSION"
ASSET="chassis-$VERSION-$PROVIDER-$ARCHITECTURE.box"
URL="https://github.com/$REPO/releases/download/$TAG/$ASSET"

echo "Box:      $BOX $VERSION ($PROVIDER, $ARCHITECTURE)"
echo "Size:     $SIZE bytes"
echo "SHA-256:  $CHECKSUM"
echo "URL:      $URL"

if $DRY_RUN; then
	echo "Dry run: nothing was published and boxes/chassis.json wasn't changed."
	exit 0
fi

# Start as a draft so nobody can see the release until its first box is uploaded.
EXISTING=$(gh release list -R "$REPO" --limit 1000 --json tagName --jq '.[].tagName')
if ! grep -qxF "$TAG" <<< "$EXISTING"; then
	gh release create "$TAG" -R "$REPO" --draft --latest=false \
		--title "Base box $VERSION" \
		--notes "Vagrant base box $VERSION for Chassis. Chassis downloads this for you when you run \`vagrant up\`."
fi

asset_digest() {
	gh release view "$TAG" -R "$REPO" --json assets \
		--jq ".assets[] | select(.name == \"$ASSET\") | .digest"
}

# Never replace a published box, as its checksum may already be in use.
DIGEST=$(asset_digest)
if [ -z "$DIGEST" ]; then
	echo "Uploading $ASSET..."
	# Upload through a link, as GitHub names the file after its local filename.
	UPLOAD_DIR=$(mktemp -d)
	trap 'rm -rf "$UPLOAD_DIR"' EXIT
	ln -s "$(cd "$(dirname "$BOX_FILE")" && pwd)/$(basename "$BOX_FILE")" "$UPLOAD_DIR/$ASSET"
	gh release upload "$TAG" "$UPLOAD_DIR/$ASSET" -R "$REPO"
	DIGEST=$(asset_digest)
fi
[ "$DIGEST" = "sha256:$CHECKSUM" ] || fail "$ASSET on GitHub doesn't match $BOX_FILE (GitHub has '$DIGEST'). Release a new version, or delete that file from the release if it was never used."

gh release edit "$TAG" -R "$REPO" --draft=false --latest=false > /dev/null

# Add the box to the catalog, newest version first.
[ -f "$CATALOG" ] || jq -n --arg name "$BOX" \
	'{name: $name, description: "Official Ubuntu base box for Chassis", versions: []}' > "$CATALOG"
jq --arg version "$VERSION" --arg provider "$PROVIDER" --arg arch "$ARCHITECTURE" \
	--arg url "$URL" --arg checksum "$CHECKSUM" '
	{
		name: $provider,
		architecture: $arch,
		default_architecture: ($arch == "amd64"),
		url: $url,
		checksum_type: "sha256",
		checksum: $checksum
	} as $new
	| ([.versions[] | select(.version == $version) | .providers[]
		| select(.name != $provider or .architecture != $arch)] + [$new]
		| sort_by(.name, .architecture)) as $providers
	| .versions = ([.versions[] | select(.version != $version)]
		+ [{version: $version, providers: $providers}]
		| sort_by(.version | split(".") | map(tonumber)) | reverse)
' "$CATALOG" > "$CATALOG.tmp"
mv "$CATALOG.tmp" "$CATALOG"

echo "Published: https://github.com/$REPO/releases/tag/$TAG"
echo "Now commit boxes/chassis.json so Chassis can find the new box."
