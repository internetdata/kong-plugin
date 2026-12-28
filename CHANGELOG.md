# Changelog

What each release changed for you, newest first. Each line is a commit's summary, linked to its full description and diff.

## 1.0.4 - 2026-12-28

It needs `lua-resty-internetdata` 1.3.2, which LuaRocks installs with it.

### Fixes

- Ask a person nobody could look up to try again in a minute, where `fail_closed` showed them your `block_message` ([`7d3baeb`](https://github.com/internetdata/kong-plugin/commit/7d3baebfdf1c3fb7c0234c16e00ac740dbfd613b))
- Set `X-InternetData-Error: settings` for private addresses and the ones in `allow_ips` too, while a vault can't hand over the key. It was missing with `fail_closed` on and `lua-resty-internetdata` 1.3.1 ([`10d0bc7`](https://github.com/internetdata/kong-plugin/commit/10d0bc7bc87fa8cbc8ccd421c97e7f2b13504d2c))

## 1.0.3 - 2026-12-26

It needs `lua-resty-internetdata` 1.3.0, which LuaRocks installs with it.

### Fixes

- Let private addresses and the ones in `allow_ips` through while a vault can't hand over the key, with `fail_closed` on too: they were turned away ([`9da5d2a`](https://github.com/internetdata/kong-plugin/commit/9da5d2ae30072c63d81382132301bd3431820873)), ([`2fb0b30`](https://github.com/internetdata/kong-plugin/commit/2fb0b3061e5e2adc887eeda1fd677a048bd531f0))
- In hybrid mode, take a `dict` that only the data planes declare, and warn of it in the control plane's log: the control plane refused it ([`9da5d2a`](https://github.com/internetdata/kong-plugin/commit/9da5d2ae30072c63d81382132301bd3431820873)), ([`2fb0b30`](https://github.com/internetdata/kong-plugin/commit/2fb0b3061e5e2adc887eeda1fd677a048bd531f0))

## 1.0.2 - 2026-12-26

It needs `lua-resty-internetdata` 1.2.0, which LuaRocks installs with it.

### Fixes

- Drop a header a visitor sends under one of the plugin's names whatever mark stands for each `-` in it ([`15dc29c`](https://github.com/internetdata/kong-plugin/commit/15dc29c0f8a98bb4b26f841d227158e121bfd752)), ([`f066acb`](https://github.com/internetdata/lua-resty-internetdata/commit/f066acb00d1ab61adc82775055875d4fe0c91866))

## 1.0.1 - 2026-12-26

It needs `lua-resty-internetdata` 1.1.1, which LuaRocks installs with it.

### Fixes

- Let requests through while a lookup can't be made where `action` is `log`, with `fail_closed` on too: they were all turned away ([`41d42d3`](https://github.com/internetdata/kong-plugin/commit/41d42d30d3f8a5d7b1f8c9554817324fc70a96fa)), ([`297a757`](https://github.com/internetdata/lua-resty-internetdata/commit/297a75732cb845f704867d68044a873e65912d57))

## 1.0.0 - 2026-12-24

### Features

- Look up every caller in Kong Gateway, tell your services who they are, and refuse the ones your rules match ([`9a0e8be`](https://github.com/internetdata/kong-plugin/commit/9a0e8becce395a81a7957a1506e7664a8635cb51))

### Fixes

- Keep answers when Kong takes a new configuration, and say so when your key can't be read ([`c1df3f1`](https://github.com/internetdata/kong-plugin/commit/c1df3f1237f70e20df665ec2fddfd7ab020fbaae))
