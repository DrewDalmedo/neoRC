-- lua/neo/plugins/claude/prompts.lua
-- Prompt files: prompts you keep, one per file, put into the prompt buffer
-- by name. A project's live in <project>/.claude/prompts/, and yours for
-- every project in the `prompts` option's directory (default: prompts/ in
-- Neovim's config directory). A project's file wins over a global one of
-- the same name. The name is the file's, without its extension.
local M = {}

--- The directories searched for root, the project's first.
function M.dirs(root)
    local options = require("neo.plugins.claude.config").get()
    return {
        { path = vim.fs.joinpath(root, ".claude", "prompts"), scope = "project" },
        { path = options.prompts, scope = "global" },
    }
end

--- The prompt files for root: { name, path, scope }, by name.
function M.list(root)
    local items, seen = {}, {}
    for _, dir in ipairs(M.dirs(root)) do
        local names = {}
        for name, kind in vim.fs.dir(dir.path) do
            if kind ~= "directory" and name:sub(1, 1) ~= "." then names[#names + 1] = name end
        end
        table.sort(names)
        for _, file in ipairs(names) do
            local name = file:match("^(.+)%.[^.]+$") or file
            if not seen[name] then
                seen[name] = true
                items[#items + 1] = { name = name, path = vim.fs.joinpath(dir.path, file), scope = dir.scope }
            end
        end
    end
    table.sort(items, function(a, b) return a.name < b.name end)
    return items
end

--- The lines of the prompt file called name, or nil and why not.
function M.get(root, name)
    for _, item in ipairs(M.list(root)) do
        if item.name == name then
            local ok, lines = pcall(vim.fn.readfile, item.path)
            if not ok then return nil, "can't read " .. item.path end
            while #lines > 0 and vim.trim(lines[#lines]) == "" do lines[#lines] = nil end
            if #lines == 0 then return nil, name .. " is empty" end
            lines[#lines + 1] = ""
            return lines
        end
    end
    return nil, "no prompt file called " .. tostring(name)
end

return M
