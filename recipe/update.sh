#!/bin/bash
# Update recipe/recipe.yaml to a git-annex release from Hackage.
# Usage: update.sh [VERSION]   (default: latest preferred version on Hackage)

export PS4='> '

set -eu
set -x

recipedir=$(dirname "$0" | xargs readlink -f)
recipe="$recipedir/recipe.yaml"

workdir=$(mktemp -d "${TMPDIR:-/tmp}/annex-update-XXXXXXX")
trap 'rm -rf "$workdir"' EXIT
cd "$workdir"

if [ $# -ge 1 ] && [ -n "$1" ]; then
    ver="$1"
else
    ver=$(curl --silent --fail -H 'Accept: application/json' \
            https://hackage.haskell.org/package/git-annex/preferred \
        | sed -n -e 's/.*"normal-version" *: *\[\([^]]*\)\].*/\1/p' \
        | tr ',' '\n' | tr -d '" ' | sort -V | tail -n 1)
fi
[ -n "$ver" ] || { echo "could not determine version" >&2; exit 1; }

curl --silent --show-error --fail -L -o "git-annex-$ver.tar.gz" \
    "https://hackage.haskell.org/package/git-annex-$ver/git-annex-$ver.tar.gz"

if command -v sha256sum >/dev/null 2>&1; then
    sha=$(sha256sum "git-annex-$ver.tar.gz" | awk '{print $1;}')
else
    sha=$(shasum -a 256 "git-annex-$ver.tar.gz" | awk '{print $1;}')
fi

old_ver=$(sed -n -e 's/^ *version: *"\(.*\)" *$/\1/p' "$recipe" | head -n 1)
old_sha=$(awk '
    /url:.*hackage\.haskell\.org\/package\/git-annex/ {f=1; next}
    f && /^ *sha256:/ {gsub(/^ *sha256: *"?|"? *$/, ""); print; exit}
' "$recipe")

set +x

# version line under context (first match only), sha256 of the git-annex source
awk -v ver="$ver" -v sha="$sha" -v changed="$([ "$ver" != "$old_ver" ] && echo 1 || echo 0)" '
    !vdone && /^ *version: *"/ {
        sub(/"[^"]*"/, "\"" ver "\""); vdone=1
    }
    /url:.*hackage\.haskell\.org\/package\/git-annex/ {f=1}
    f && /^ *sha256:/ {
        sub(/sha256:.*/, "sha256: \"" sha "\""); f=0
    }
    /^build:/ {inbuild=1; print; next}
    inbuild && /^ *number:/ && changed == 1 {
        sub(/number:.*/, "number: 0"); inbuild=0
    }
    {print}
' "$recipe" > "$workdir/recipe.yaml.new"

cat "$workdir/recipe.yaml.new" > "$recipe"

echo "version: $old_ver -> $ver"
echo "sha256:  $old_sha -> $sha"
