# [<img src="https://s3.internetdata.io/internetdata-public/brand/mark.svg" alt="InternetData" height="28"/>](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=kong-plugin) InternetData Kong Plugin

[![release](https://img.shields.io/github/v/release/internetdata/kong-plugin)](CHANGELOG.md)
[![license](https://img.shields.io/github/license/internetdata/kong-plugin)](LICENSE)

The official [InternetData](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=kong-plugin) plugin for [Kong Gateway](https://konghq.com/products/kong-gateway). It looks up the IP address behind every request, and gives your services the country, network and company it belongs to in request headers. It can turn requests away by any of those, or because they come through a VPN, a proxy or Tor, for one route, one service, one consumer or the whole gateway.

It runs on Kong 3.4 and later, open source or Enterprise.

## Getting Started

1. Create a free API key, with no card, in the [InternetData console](https://app.internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=kong-plugin).
2. Build a Kong image that has the plugin and [the library it runs on](https://github.com/internetdata/lua-resty-internetdata):

```dockerfile
FROM kong:3.9.5
ADD https://github.com/internetdata/lua-resty-internetdata.git#v1.3.2 /src/library
ADD https://github.com/internetdata/kong-plugin.git#v1.0.4 /src/plugin
USER root
RUN cd /src/library && luarocks make && cd /src/plugin && luarocks make
USER kong
```

   On a server where Kong is installed as a package, `luarocks install kong-plugin-internetdata` installs both from [LuaRocks](https://luarocks.org/modules/internetdata/kong-plugin-internetdata). It needs `curl` and `unzip` there.

3. Turn it on where you want it, such as for one service in `kong.yml`:

```yaml
_format_version: "3.0"
services:
  - name: shop
    url: http://shop.internal:3000
    routes:
      - name: shop
        hosts: [shop.example.com]
    plugins:
      - name: internetdata
        config:
          api_key: "{vault://env/internetdata-api-key}"
          block: [tor]
          block_countries: [CU, IR, KP]
          dict: internetdata
```

4. Start Kong with the plugin among the ones it loads, and your key in its environment:

```bash
docker build -t kong-internetdata .
docker run -d -p 8000:8000 \
  -e KONG_DATABASE=off \
  -e KONG_DECLARATIVE_CONFIG=/kong.yml \
  -e KONG_PLUGINS=bundled,internetdata \
  -e KONG_LUA_SSL_VERIFY_DEPTH=3 \
  -e KONG_NGINX_HTTP_LUA_SHARED_DICT="internetdata 16m" \
  -e INTERNETDATA_API_KEY=YOUR_API_KEY \
  -v "$PWD/kong.yml:/kong.yml:ro" \
  kong-internetdata
```

`KONG_LUA_SSL_VERIFY_DEPTH` lets Kong verify the API's certificate, which open source Kong's default of `1` is too short for. `KONG_NGINX_HTTP_LUA_SHARED_DICT` makes the memory that keeps the answers. In hybrid mode it goes on every data plane. One without it refuses the configuration it's sent, and the control plane's log warns of that. With a database, the Admin API takes the same `config`. For a Kong that isn't in a container, clone the two repositories on each node and run `luarocks make` in both. Kong refuses a setting that's wrong and says which one. With no rules, the plugin turns nobody away and only tells your services who is calling.

### Behind a load balancer or CDN

Kong takes the caller's address from the proxy in front once it's told to trust that proxy, and the plugin looks up the address Kong settles on. Trust that proxy's ranges alone, since anyone can write the header:

```bash
KONG_TRUSTED_IPS=10.0.0.0/8
KONG_REAL_IP_HEADER=X-Forwarded-For
KONG_REAL_IP_RECURSIVE=on
```

An address from a private range is never looked up. If every request seems to come from one, Kong hasn't been told of the proxy.

## Read the caller

Your service gets a header for each thing that is known, and none for what isn't.

| Header | Example | What it holds |
| --- | --- | --- |
| `X-InternetData-Country` | `NL` | Where the address is, as a two-letter code |
| `X-InternetData-City` | `Amsterdam` | The city, in UTF-8 |
| `X-InternetData-ASN` | `39351` | The AS number of the network |
| `X-InternetData-AS-Name` | `31173 Services AB` | Who runs that network |
| `X-InternetData-Network-Type` | `hosting` | `isp`, `hosting`, `business`, `education` or `government` |
| `X-InternetData-Company` | `31173 Services Netherlands` | The company behind the address |
| `X-InternetData-Company-Domain` | `31173.se` | Its domain |
| `X-InternetData-Company-Type` | `business` | What kind of organization it is |
| `X-InternetData-VPN` | `1` | `1` for a VPN server, else `0` |
| `X-InternetData-VPN-Provider` | `mullvad` | Whose VPN it is, where that's known |
| `X-InternetData-Proxy` | `0` | `1` for a public, residential, mobile, datacenter or ISP proxy |
| `X-InternetData-Tor` | `0` | `1` for a Tor node |
| `X-InternetData-Relay` | `0` | `1` for a privacy relay, such as iCloud Private Relay |
| `X-InternetData-Hosting` | `1` | `1` for a server at a hosting or cloud provider |
| `X-InternetData-Matched` | `vpn,country` | The rules this request matched |
| `X-InternetData-Error` | `quota_exceeded` | Why a lookup failed |

On a route with the plugin, whatever a caller sends under these names is dropped first, so your service can trust them. A route without it passes a caller's own copy through, so turn the plugin on for every route that leads to a service that reads them.

Kong's log plugins, such as `file-log` and `http-log`, write the same under `internetdata`: the country, the network, the company, each signal, and what matched. A plugin of your own that runs after this one finds the answer in `kong.ctx.shared.internetdata`.

## Settings

| Setting | Default | What it does |
| --- | --- | --- |
| `api_key` | | Your API key, or a reference to one in a Kong vault |
| `block` | | Signals to act on, from the table below |
| `block_countries` | | Countries to act on, as two-letter codes |
| `allow_countries` | | The only countries to let through; set this or `block_countries` |
| `block_asns` | | Networks to act on by AS number, such as `AS9009` |
| `block_companies` | | Companies to act on by domain or full name |
| `allow_ips` | | Addresses and ranges never looked up |
| `action` | `block` | `block` answers a request that matches with a `403`; `log` lets it through marked |
| `block_message` | | The sentence a person your rules turn away reads, in place of one naming what was found |
| `fail_closed` | `false` | `true` turns requests away while a lookup can't be made, or marks them where `action` is `log` |
| `forward` | `true` | `false` leaves everything but the match and the error out of the headers |
| `timeout_ms` | `2500` | How long a lookup may hold a request before it is let through |
| `cache_ttl` | `3600` | How long an answer is kept, in seconds |
| `dict` | `kong_db_cache` | The shared dictionary that keeps the answers |

The plugin runs after Kong's authentication plugins and `ip-restriction`, so a request they turn away costs no lookup. That also means a consumer can have rules of its own, which stand in for the route's: a partner who works through a VPN can be let in where the public isn't.

Without `dict`, answers are kept in `kong_db_cache`, which every Kong has. Kong empties it each time it takes a new configuration in DB-less or hybrid mode, and every caller is then looked up again, so give the plugin a dictionary of its own there, as above. Its size is yours to pick: a full one drops the answers nobody has asked for in a while.

## Signals

| Signal | Matches | Answered on |
| --- | --- | --- |
| `tor` | Any Tor node | a free key |
| `relay` | iCloud Private Relay and company web gateways, mostly ordinary people | a free key |
| `vpn` | Commercial and self-hosted VPN servers | a paid plan |
| `pubproxy` | Open proxies anyone can connect through | a paid plan that includes it |
| `resproxy` | Home connections rented out as proxies | a paid plan that includes it |
| `mobproxy` | Phone connections rented out as proxies | a paid plan that includes it |
| `dcproxy` | Proxies running in datacenters | a paid plan that includes it |
| `ispproxy` | Datacenter proxies on an internet provider's address space | a paid plan that includes it |
| `hosting` | Servers at hosting and cloud providers | a paid plan |
| `smtp` | Addresses that run a mail server | a paid plan that includes it |

Country and network rules work on a free key, and company rules on a paid plan that includes the company, at the volume you need. The [pricing page](https://internetdata.io/pricing?utm_source=readme&utm_medium=referral&utm_campaign=kong-plugin) says which plan answers what. A rule on something your plan doesn't answer never matches, and Kong's error log says so once an hour.

Think twice about `hosting` on an API: the servers of your own customers call you from hosting networks. A crawler whose operator vouches for its address, such as Googlebot, is never turned away, where your plan answers `bot`. Without that, list the ranges your search engines publish in `allow_ips` before you act on `hosting` or let in only some countries.

A privacy relay never matches `hosting` or a proxy signal, though many of its addresses are both. Most people on one have an iPhone or a company laptop, and `relay` alone decides about them.

## Costs and failures

An address is looked up once and its answer kept for an hour, shared by every worker of a node, and by every route whose `api_key`, `cache_ttl` and `timeout_ms` are the same. Requests that arrive together from one address share a lookup.

If the API doesn't answer within `timeout_ms`, or your quota is used up, the request goes through with the reason in `X-InternetData-Error`, unless `fail_closed` is `true`. The same goes for a key your vault can't produce, which reads `settings` there. Private addresses and the ones in `allow_ips` go through either way, since nobody would have looked them up. After three failures in a row, lookups rest for half a minute, so an outage holds up a few callers and not all of them.

## What it sends

The caller's IP address, with your API key, to `https://api.internetdata.io`. Nothing else about the request leaves your gateway.

## Development

`bash scripts/e2e.sh` runs the plugin in three releases of Kong, in Docker.

## Other Libraries

There are official InternetData client libraries available for many languages including PHP, Python, Go, Java, and Ruby. See our GitHub at https://github.com/internetdata for more.

## About InternetData

Geolocation, anonymity, ownership, network, service and domain data for any IP address, AS or domain, by API or as databases you download.

[<picture><source media="(prefers-color-scheme: dark)" srcset="https://s3.internetdata.io/internetdata-public/brand/logo-dark.svg"><img src="https://s3.internetdata.io/internetdata-public/brand/logo.svg" alt="InternetData" height="40"/></picture>](https://internetdata.io/?utm_source=readme&utm_medium=referral&utm_campaign=kong-plugin)

## License

This project is licensed under the [MIT License](LICENSE).
