local typedefs = require "kong.db.schema.typedefs"
local settings = require "kong.plugins.internetdata.settings"

return {
    name = "internetdata",
    fields = {
        { protocols = typedefs.protocols_http },
        { config = { type = "record", required = true, fields = settings.fields } },
    },
    entity_checks = {
        -- Kong refuses a configuration with a wrong setting, and names it, in place of failing on a visitor.
        { custom_entity_check = {
            field_sources = { "config" },
            fn = function(entity)
                local read, err = settings.read(entity.config)
                return read and true or nil, err
            end,
        } },
    },
}
