-- lua/neo/plugins/lsp/health.lua
-- :checkhealth neo.plugins.lsp

local M = {}

function M.check()
    local health = vim.health
    local lsp = require("neo.plugins.lsp")

    health.start("neo lsp")
    local ok, err = pcall(lsp.get)
    if not ok then
        health.error(tostring(err))
        return
    end
    if not lsp.get().enabled then
        health.info("Off: enabled = false in the lsp section of overrides.lua")
        return
    end

    local names = vim.tbl_keys(lsp.get().servers)
    table.sort(names)
    for _, name in ipairs(names) do
        local s = lsp.get().servers[name]
        if s == false then
            health.info(name .. ": off")
        else
            local cmd, tried = lsp.resolve_cmd(s, name)
            local fts = table.concat(s.filetypes, ", ")
            if type(cmd) == "table" then
                health.ok(("%s (%s): %s"):format(name, fts, table.concat(cmd, " ")))
            elseif cmd then
                health.ok(("%s (%s): a function"):format(name, fts))
            else
                health.warn(("%s (%s): none of %s is installed"):format(name, fts, table.concat(tried, ", ")),
                    s.install and { s.install } or nil)
            end
        end
    end
end

return M
