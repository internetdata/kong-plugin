-- InternetData for Kong: it looks each visitor up before their request reaches your service, tells the service who they
-- are in request headers, and can refuse them by country, network, company and privacy signals.

local ipmatcher = require "resty.ipmatcher"
local internetdata = require "resty.internetdata"
local settings = require "kong.plugins.internetdata.settings"

local kong = kong
local ngx = ngx

local InternetData = {
    -- After authentication and ip-restriction, so a request they turn away costs no lookup and a consumer can have rules
    -- of their own. Before rate-limiting and request-transformer, which can use the headers.
    PRIORITY = 985,
    VERSION = settings.VERSION,
}

-- What the library made of each configuration, for as long as Kong keeps that configuration.
local compiled = setmetatable({}, { __mode = "k" })

local function settings_of(conf)
    local known = compiled[conf]
    -- A key kept in a vault changes inside the configuration when it's rotated.
    if not known or known.api_key ~= conf.api_key then
        local read, err = settings.read(conf)
        known = { api_key = conf.api_key, read = read, err = err }
        compiled[conf] = known
    end
    return known.read, known.err
end

-- Once plugins have run, Kong drops every request header the visitor's own Connection header names. One of ours named
-- there would never reach the service, so those names go first.
local function keep_our_headers()
    local connection = ngx.req.get_headers(0).connection
    if type(connection) == "table" then
        connection = table.concat(connection, ",")
    end
    if not connection or not connection:lower():find("internetdata", 1, true) then
        return
    end
    local kept = {}
    for name in connection:gmatch("[^,%s]+") do
        if not name:lower():gsub("[^%w]", "-"):find("^x%-internetdata") then
            kept[#kept + 1] = name
        end
    end
    local left = #kept > 0 and table.concat(kept, ", ") or "close"
    ngx.req.set_header("Connection", left)
    -- Newer Kongs read it from a copy of the headers they took before any plugin ran.
    local copy = ngx.ctx.cached_request_headers
    if copy then
        copy.connection = left
    end
end

-- Hands what is known of a visitor to the plugins that run later: in the shared context, and to the log plugins under
-- "internetdata".
local function share(seen)
    kong.ctx.shared.internetdata = seen
    local entry = { error = seen.error }
    if #seen.matched > 0 then
        entry.matched = seen.matched
    end
    if seen.found then
        entry.country, entry.asn, entry.as_name = seen.found.country, seen.found.asn, seen.found.as_name
        entry.company = seen.found.company and seen.found.company.name
        for _, signal in ipairs(internetdata.signals) do
            entry[signal] = seen.found.flags[signal]
        end
    end
    if next(entry) then
        kong.log.set_serialize_value("internetdata", entry)
    end
end

local function refuse(own, signals)
    local body, content_type = internetdata.refusal(own, signals)
    return kong.response.exit(403, body, { ["Content-Type"] = content_type, ["Cache-Control"] = "no-store" })
end

-- The addresses the library never looks up, beside the ones allow_ips names.
local PRIVATE = {
    "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16",
    "::1", "fc00::/7", "fe80::/10",
}

-- Whether the visitor would be let through without a lookup, for when there are no settings to ask the library with.
local function is_exempt(conf)
    local ip = ngx.var.remote_addr:gsub("^::[fF][fF][fF][fF]:", "")
    for _, ranges in ipairs({ PRIVATE, conf.allow_ips }) do
        local matcher = ipmatcher.new(ranges)
        if matcher and matcher:match(ip) then
            return true
        end
    end
    return false
end

-- Kong's default follows one certificate from a server's own, and the API's chain has more, so every lookup would fail.
function InternetData:init_worker()
    local depth = tonumber(kong.configuration.lua_ssl_verify_depth) or 0
    if depth < 2 and ngx.worker.id() == 0 then
        kong.log.err("no lookup can verify the API's certificate with lua_ssl_verify_depth at ", depth, ": set it to 3")
    end
end

function InternetData:access(conf)
    keep_our_headers()
    local own, err = settings_of(conf)
    if not own then
        -- A key's vault can fail after Kong took the configuration.
        internetdata.strip()
        ngx.req.set_header("X-InternetData-Error", "settings")
        share({ error = "settings", matched = {} })
        kong.log.err("no visitor is checked: ", err)
        if conf.fail_closed and conf.action == "block" and not is_exempt(conf) then
            return refuse(conf, { "unavailable" })
        end
        return nil
    end
    local refused = internetdata.check(own)
    share(ngx.ctx.internetdata)
    if refused then
        return refuse(own, refused)
    end
end

return InternetData
