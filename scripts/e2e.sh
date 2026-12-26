#!/bin/bash
# The plugin in real Kong, each release beside the others:
#   bash scripts/e2e.sh [<kong image>...]
# It installs lua-resty-internetdata from the release the rockspec asks for, or from LIBRARY=<a checkout of it>.
set -euo pipefail

node="${NODE_IMAGE:-node:24-slim}"
images=("$@")
[ "${#images[@]}" -gt 0 ] || images=(kong:3.9.5 kong:3.4.2 kong/kong-gateway:3.16.0.5)

here="$(cd "$(dirname "$0")/.." && pwd)"
network="internetdata-kong-$$"
work="$(mktemp -d)"
trap 'docker ps -aq --filter "network=$network" | xargs -r docker rm -f > /dev/null; docker network rm "$network" > /dev/null
    docker images -q "$network" | sort -u | xargs -r docker rmi -f > /dev/null; rm -rf "$work"' EXIT
docker network create "$network" > /dev/null
subnet="$(docker network inspect -f '{{(index .IPAM.Config 0).Subnet}}' "$network")"
mkdir -p "$work/image/plugin" "$work/image/library"
cp -r "$here/kong" "$here"/*.rockspec "$work/image/plugin/"
if [ -n "${LIBRARY:-}" ]; then
    cp -r "$LIBRARY/lib" "$LIBRARY"/*.rockspec "$work/image/library/"
else
    version="$(sed -nE 's/.*lua-resty-internetdata >= ([0-9.]+).*/\1/p' "$here"/*.rockspec)"
    curl -fsSL "https://github.com/internetdata/lua-resty-internetdata/archive/refs/tags/v$version.tar.gz" |
        tar -xz -C "$work/image/library" --strip-components=1
fi

# One declarative configuration: <host>.
config() {
    local host="$1"
    cat <<CONF
_format_version: "3.0"
consumers:
  - username: visitor
    keyauth_credentials: [{ key: visitor }]
  - username: partner
    keyauth_credentials: [{ key: partner }]
plugins:
  - { name: file-log, config: { path: /dev/stdout } }
services:
  - name: app
    url: http://stand-in:9002
    routes:
      - { name: plain, hosts: [plain.test], protocols: [http] }
$(route tag "$host" '')
$(route refuse "$host" 'block: [vpn, tor, resproxy, hosting], block_countries: [KP, se], block_asns: [AS15169], allow_ips: [185.65.134.128/25]')
$(route log "$host" 'action: log, block: [vpn], allow_countries: [US, CA], block_asns: ["39351"], block_companies: ["Example, Inc.", "31173.SE"]')
$(route quiet "$host" 'action: log, block: [vpn], forward: false, dict: internetdata')
$(route closed "$host" 'fail_closed: true')
$(route trial "$host" 'fail_closed: true, action: log')
$(route vault "$host" '' '"{vault://env/internetdata-key}"')
$(route no-vault "$host" '' '"{vault://env/no-such-key}"')
$(route no-vault-closed "$host" 'fail_closed: true, allow_ips: ["185.65.134.128/25", " 81.2.69.142 "]' '"{vault://env/no-such-key}"')
$(route no-vault-trial "$host" 'fail_closed: true, action: log' '"{vault://env/no-such-key}"')
$(route consumer "$host" 'block: [vpn]' other-key)
          - { name: key-auth }
          - name: internetdata
            consumer: partner
            config: { api_key: other-key, base_url: "http://api-$host:9001", timeout_ms: 1000, block: [tor] }
CONF
}

# route <name> <host> <settings> [<key>]
route() {
    printf '      - name: %s\n        hosts: [%s.test]\n        protocols: [http]\n        plugins:\n' "$1" "$1"
    printf '          - { name: internetdata, config: { api_key: %s, base_url: "http://api-%s:9001", timeout_ms: 1000%s } }\n' \
        "${4:-test-key}" "$2" "${3:+, $3}"
}

run() {
    local image="$1" host="$2" said
    printf 'FROM %s\nUSER root\nCOPY library /library\nCOPY plugin /plugin\n%s\nUSER kong\n' "$image" \
        'RUN cd /library && luarocks make && cd /plugin && luarocks make' > "$work/$host.docker"
    docker build -q -t "$network:$host" -f "$work/$host.docker" "$work/image" > /dev/null || return 1
    config "$host" > "$work/$host.yml"
    local settings=(-e KONG_DATABASE=off -e KONG_PLUGINS=bundled,internetdata -e KONG_LOG_LEVEL=warn -e KONG_NGINX_WORKER_PROCESSES=2
        -e KONG_PROXY_ERROR_LOG=/dev/stderr -e KONG_NGINX_HTTP_LUA_SHARED_DICT="internetdata 16m" -e INTERNETDATA_KEY=vault-key -e KONG_LUA_SSL_VERIFY_DEPTH=1
        -e KONG_NGINX_PROXY_UNDERSCORES_IN_HEADERS=on -e KONG_NGINX_PROXY_IGNORE_INVALID_HEADERS=off
        -e KONG_TRUSTED_IPS="$subnet" -e KONG_REAL_IP_HEADER=X-Forwarded-For -e KONG_REAL_IP_RECURSIVE=on)
    docker run --detach --name "$network-$host" --network "$network" --network-alias "$host" "${settings[@]}" \
        -e KONG_DECLARATIVE_CONFIG=/kong.yml -e KONG_ADMIN_LISTEN=0.0.0.0:8001 -v "$work/$host.yml:/kong.yml:ro" "$network:$host" > /dev/null
    docker run --rm --network "$network" -v "$here/scripts/visit.mjs:/visit.mjs:ro" \
        -v "$work/$host.yml:/kong.yml:ro" "$node" node /visit.mjs "$host" || return 1
    said="$(docker logs "$network-$host" 2>&1)"
    grep -qF "no lookup can verify the API's certificate with lua_ssl_verify_depth at 1" <<< "$said" ||
        { echo "the log says nothing of a certificate depth that is too low"; return 1; }
    # What the log plugins write of a visitor.
    grep -qE '"internetdata":\{[^}]*"country":"NL"' <<< "$said" && grep -qE '"matched":\["vpn","country","asn","company"\]' <<< "$said" ||
        { echo "the log has nothing of the visitor"; return 1; }
    grep -qF 'no visitor is checked: api_key is not set' <<< "$said" || { echo "the log says nothing of a missing key"; return 1; }
    # A control plane takes a dictionary that only its data planes have, and any other node refuses it.
    said="$(docker exec "$network-$host" resty --shdict 'kong_db_cache 1m' -e '
        local settings = require "kong.plugins.internetdata.settings"
        for _, role in ipairs({ "control_plane", "data_plane" }) do
            kong = { configuration = { role = role }, log = { warn = print } }
            local read, err = settings.read({ api_key = "x", dict = "elsewhere", base_url = "https://api.internetdata.io" })
            print(role, " ", read and "takes it" or err)
        end' 2>&1)"
    grep -qF 'which each data plane has to declare' <<< "$said" && grep -qF 'control_plane takes it' <<< "$said" && grep -qF 'data_plane dict is "elsewhere"' <<< "$said" ||
        { echo "a dictionary that a node does not have: $said"; return 1; }
    # Kong's own check of a file, which runs outside nginx.
    docker exec "$network-$host" kong config parse /kong.yml > "$work/$host-parse.log" 2>&1 ||
        { echo "kong config parse refuses the configuration:"; tail -5 "$work/$host-parse.log"; return 1; }
}

hosts=()
aliases=()
for image in "${images[@]}" ; do
    host="$(sed 's#.*/##; s#[^a-z0-9]#-#g' <<< "$image")"
    hosts+=("$host")
    aliases+=(--network-alias "api-$host")
done
docker run --rm --detach --network "$network" --network-alias stand-in "${aliases[@]}" \
    -v "$here/scripts/stand-in.mjs:/stand-in.mjs:ro" "$node" node /stand-in.mjs > /dev/null
runs=()
for i in "${!images[@]}" ; do
    run "${images[$i]}" "${hosts[$i]}" > "$work/${hosts[$i]}.log" 2>&1 &
    runs+=($!)
done
failed=0
for i in "${!images[@]}" ; do
    if wait "${runs[$i]}"; then
        echo "ok: ${images[$i]} runs the plugin ($(tail -1 "$work/${hosts[$i]}.log"))"
        continue
    fi
    failed=1
    { echo "${images[$i]}:"; tail -40 "$work/${hosts[$i]}.log"; docker logs "$network-${hosts[$i]}" 2>&1 | grep -v '^{' | tail -15 | cut -c1-600; } >&2
done
exit "$failed"
