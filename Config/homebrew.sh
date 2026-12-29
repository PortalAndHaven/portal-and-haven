#!/bin/bash
# Gives a published release to Homebrew: it writes the two recipes and the README of Config/Homebrew
# and .github/SECURITY.md into the repository PortalAndHaven/homebrew-tap, with one signed commit.
# Config/release.sh runs it as its last step.
#
# Usage: Config/homebrew.sh <version> [--test]
# --test writes and checks the same files, signs a commit in a temporary folder and pushes nothing.
#
# This Mac needs:
# - the brew command
# - an SSH key for signed commits: user.signingkey in the settings of git for this repository

set -euo pipefail

VERSION="${1:?Give the version, for example: Config/homebrew.sh 0.8.0}"
MODE="${2:-}"
REPOSITORY="PortalAndHaven/portal-and-haven"
# Haven of this version and before does not know the removal of its recipe. It would open the app, and
# Homebrew would wait for the end of the app.
LAST_VERSION_WITHOUT_REMOVAL="0.7.2"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [ -n "$MODE" ] && [ "$MODE" != "--test" ]; then
    echo "Unknown option $MODE. The only option is --test."
    exit 1
fi

if [ "$MODE" != "--test" ] && [ "$(printf '%s\n' "$VERSION" "$LAST_VERSION_WITHOUT_REMOVAL" | sort -V | tail -1)" = "$LAST_VERSION_WITHOUT_REMOVAL" ]; then
    echo "Homebrew cannot remove Haven $VERSION. Use a version after $LAST_VERSION_WITHOUT_REMOVAL."
    exit 1
fi

NAME="$(git -C "$ROOT" config user.name)"
EMAIL="$(git -C "$ROOT" config user.email)"
SIGNING_KEY="$(git -C "$ROOT" config --type=path user.signingkey)" || {
    echo "This repository has no SSH key for signed commits. Set user.signingkey."
    exit 1
}

WORK="$(mktemp -d)"
TAP="$WORK/tap"
trap 'rm -rf "$WORK"' EXIT
echo "$EMAIL $(cat "$SIGNING_KEY")" > "$WORK/signers"

recipe() {
    local app="$1" name="$2" checksum
    local recipe="$TAP/Casks/$name.rb"

    # The checksum of the file that a user downloads, not of the file on this Mac.
    curl -fsSL --retry 5 --retry-delay 3 --retry-all-errors -o "$WORK/$app.dmg" "https://github.com/$REPOSITORY/releases/download/v$VERSION/$app.dmg"
    checksum="$(shasum -a 256 "$WORK/$app.dmg" | cut -d' ' -f1)"

    sed -e "s/^  version \"0\.0\.0\"$/  version \"$VERSION\"/" \
        -e "s/^  sha256 \"0*\"$/  sha256 \"$checksum\"/" \
        "$ROOT/Config/Homebrew/$name.rb" > "$recipe"
    grep -qx "  version \"$VERSION\"" "$recipe"
    grep -qx "  sha256 \"$checksum\"" "$recipe"
}

if [ "$MODE" = "--test" ]; then
    git init -q "$TAP"
else
    # The same SSH name of GitHub as this repository.
    git clone -q "$(git -C "$ROOT" remote get-url origin | sed 's|/portal-and-haven\.git$|/homebrew-tap.git|')" "$TAP"
fi

mkdir -p "$TAP/Casks" "$TAP/.github"
cp "$ROOT/Config/Homebrew/README.md" "$TAP/README.md"
cp "$ROOT/.github/SECURITY.md" "$TAP/.github/SECURITY.md"
recipe Haven haven-app
recipe Portal portal-app
brew style "$TAP/Casks/haven-app.rb" "$TAP/Casks/portal-app.rb"

git -C "$TAP" add -A

if git -C "$TAP" diff --cached --quiet; then
    echo "Homebrew has Portal and Haven $VERSION already."
    exit 0
fi

git -C "$TAP" \
    -c user.name="$NAME" \
    -c user.email="$EMAIL" \
    -c gpg.format=ssh \
    -c user.signingkey="$SIGNING_KEY" \
    commit -q -S -m "Portal and Haven $VERSION"
git -C "$TAP" -c gpg.ssh.allowedSignersFile="$WORK/signers" verify-commit HEAD

if [ "$MODE" = "--test" ]; then
    cat "$TAP/Casks/haven-app.rb" "$TAP/Casks/portal-app.rb"
    echo "Nothing is pushed."
    exit 0
fi

git -C "$TAP" push -q origin HEAD:main
echo "Homebrew has Portal and Haven $VERSION: brew install --cask portalandhaven/tap/haven-app portalandhaven/tap/portal-app"
