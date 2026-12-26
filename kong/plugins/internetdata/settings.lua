-- The plugin's settings: what Kong shows and checks of each, and what lua-resty-internetdata makes of them together.

local internetdata = require "resty.internetdata"

local ngx = ngx

local _M = { VERSION = "1.0.2" }

-- The dictionary Kong keeps its own cache in, which is there in every Kong.
local KONG_CACHE = "kong_db_cache"

local function list(description, elements)
    return { type = "array", required = true, default = {}, elements = elements or { type = "string" }, description = description }
end

_M.fields = {
    { api_key = { type = "string", required = true, referenceable = true, encrypted = true,
        description = "Your InternetData API key." } },
    { block = list("Signals to act on.", { type = "string", one_of = internetdata.signals }) },
    { block_countries = list("Countries to act on, as two-letter codes.") },
    { allow_countries = list("The only countries to let through. Set this or block_countries.") },
    { block_asns = list("Networks to act on by AS number, such as AS9009.") },
    { block_companies = list("Companies to act on by domain or full name.") },
    { allow_ips = list("Addresses and ranges never looked up.") },
    { action = { type = "string", required = true, default = "block", one_of = { "block", "log" },
        description = "Whether a visitor who matches is refused, or let through marked." } },
    { block_message = { type = "string",
        description = "The sentence a refused visitor reads, in place of one naming what was found." } },
    { fail_closed = { type = "boolean", required = true, default = false,
        description = "Whether visitors are refused while a lookup can't be made." } },
    { forward = { type = "boolean", required = true, default = true,
        description = "Whether the service gets what was found in request headers. The match and an error always go." } },
    { timeout_ms = { type = "integer", required = true, default = 2500, gt = 0,
        description = "How long a lookup may hold a request before the visitor is let through, in milliseconds." } },
    { cache_ttl = { type = "integer", required = true, default = 3600, between = { 0, 86400 },
        description = "How long an answer is kept, in seconds." } },
    { dict = { type = "string", required = true, default = KONG_CACHE,
        description = "The nginx shared dictionary that keeps the answers." } },
    { base_url = { type = "string", required = true, default = "https://api.internetdata.io",
        description = "Where the InternetData API is." } },
}

--- The settings as the library reads them, or nil and which one is wrong.
function _M.read(conf)
    -- A hybrid cluster's control plane checks the settings and serves nobody, so it needs no dictionary of its own.
    local kong = rawget(_G, "kong")
    local role = kong and kong.configuration and kong.configuration.role
    local dict = conf.dict
    if role == "control_plane" and not ngx.shared[dict] then
        kong.log.warn("dict is \"", dict, "\", which each data plane has to declare: one without it refuses this configuration")
        dict = KONG_CACHE
    end
    if not ngx.shared[dict] then
        return nil, ('dict is "%s", which this Kong has none of: set nginx_http_lua_shared_dict = %s 64m'):format(conf.dict, conf.dict)
    end
    local options = {}
    for _, field in ipairs(_M.fields) do
        local name = next(field)
        if conf[name] ~= nil and conf[name] ~= ngx.null then
            options[name] = conf[name]
        end
    end
    options.dict = dict
    local ok, read = pcall(internetdata.compile, options, "internetdata-kong/" .. _M.VERSION)
    if not ok then
        return nil, (tostring(read):gsub("^internetdata: ", ""))
    end
    return read
end

return _M
