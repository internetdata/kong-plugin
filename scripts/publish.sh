#!/bin/bash
# Publishes the version checked out to LuaRocks, with the LuaRocks in OpenResty's own image:
#   LUAROCKS_API_KEY=... bash scripts/publish.sh
# With DRY_RUN=1 it needs no key: it checks the rockspec, installs the rock into an empty tree and compiles what is there.
set -euo pipefail

image="${OPENRESTY_IMAGE:-openresty/openresty:1.31.9.1-bookworm-fat}"

here="$(cd "$(dirname "$0")/.." && pwd)"
version="$(sed -nE 's/^local _M = \{ VERSION = "([0-9.]+)" \}$/\1/p' "$here/kong/plugins/internetdata/settings.lua")"
rockspec="kong-plugin-internetdata-$version-1.rockspec"
[ -f "$here/$rockspec" ] || { echo "no $rockspec" >&2; exit 1; }

if [ "${DRY_RUN:-}" = 1 ]; then
    docker run --rm -v "$here:/w:ro" -w /w -e ROCKSPEC="$rockspec" "$image" bash -ec '
        cp -r /w /tmp/w && cd /tmp/w
        luarocks lint "$ROCKSPEC"
        luarocks make --tree=/tmp/rocks --deps-mode=none "$ROCKSPEC" > /tmp/rocks.out 2>&1 || { cat /tmp/rocks.out >&2; exit 1; }
        for file in handler schema settings ; do
            /usr/local/openresty/luajit/bin/luajit -bl "/tmp/rocks/share/lua/5.1/kong/plugins/internetdata/$file.lua" > /dev/null
        done
        luarocks list --tree=/tmp/rocks --porcelain | cut -f1,2'
    exit
fi

[ -n "${LUAROCKS_API_KEY:-}" ] || { echo "set LUAROCKS_API_KEY" >&2; exit 1; }
git -C "$here" describe --exact-match --tags HEAD | grep -qx "v$version" || { echo "HEAD is not v$version" >&2; exit 1; }
[ -z "$(git -C "$here" status --porcelain)" ] || { echo "the checkout has changes v$version doesn't" >&2; exit 1; }
docker run --rm -v "$here:/w:ro" -w /tmp -e ROCKSPEC="$rockspec" -e LUAROCKS_API_KEY "$image" bash -ec '
    export HOME=/tmp/home
    mkdir -p "$HOME"
    cp "/w/$ROCKSPEC" .
    curl -sS -o /dev/null -w "%{http_code}" "https://luarocks.org/$ROCKSPEC" | grep -qE "^(200|302)$" ||
        luarocks upload --api-key="$LUAROCKS_API_KEY" "$ROCKSPEC"'
