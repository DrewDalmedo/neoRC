-- lua/neo/plugins/claude/queue.lua
-- The permission queue: one buffer listing every tool call that is
-- waiting for an answer, across all agents. a, A and d answer the one
-- under the cursor, or every one in a Visual selection; <CR> goes to its
-- transcript, where the whole call is shown.
local malleable = require("neo.plugins.malleable")
local registry = require("neo.plugins.claude.registry")
local render = require("neo.plugins.claude.render")

local M = {}

local EMPTY = "Nothing is waiting."

local view
-- row -> { agent, tool }
local rows = {}

local function valid()
    return view and vim.api.nvim_buf_is_valid(view.buf)
end

local function claude()
    return require("neo.plugins.claude")
end

--- The queue's lines and what each stands for.
function M.render()
    local waiting = registry.waiting()
    local width = 0
    for _, entry in ipairs(waiting) do
        width = math.max(width, vim.fn.strdisplaywidth(entry.agent.name))
    end
    local lines, map = {}, {}
    for i, entry in ipairs(waiting) do
        local name = entry.tool.name:gsub("^mcp__neovim__", "Neovim "):gsub("^mcp__(.-)__", "%1 ")
        local summary = render.summary(entry.agent.session, entry.tool)
        local pad = (" "):rep(width - vim.fn.strdisplaywidth(entry.agent.name))
        lines[i] = ("%s%s  %s%s"):format(entry.agent.name, pad, name, summary ~= "" and ("  " .. summary) or "")
        map[i] = entry
    end
    if #lines == 0 then lines[1] = EMPTY end
    return lines, map, width
end

local function draw()
    if not valid() then return end
    view:when_stable(function()
        local lines, map, width = M.render()
        rows = map
        view:replace(lines)
        for row in pairs(map) do
            pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, row - 1, 0, { end_col = #map[row].agent.name, hl_group = "ClaudeUser" })
            local line = lines[row]
            local start = #map[row].agent.name + (width - vim.fn.strdisplaywidth(map[row].agent.name)) + 2
            local stop = line:find("  ", start + 1, true) or (#line + 1)
            pcall(vim.api.nvim_buf_set_extmark, view.buf, view.ns, row - 1, start, { end_col = stop - 1, hl_group = "ClaudeAsk" })
        end
    end)
end

-- The entries under the cursor, or under a Visual selection.
local function selected()
    local first, last = vim.fn.line("."), vim.fn.line(".")
    local mode = vim.fn.mode()
    if mode == "v" or mode == "V" or mode == "\22" then
        first, last = vim.fn.line("v"), vim.fn.line(".")
        if first > last then first, last = last, first end
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    end
    local list = {}
    for row = first, last do
        if rows[row] then list[#list + 1] = rows[row] end
    end
    return list
end

local function answer(how)
    local list = selected()
    if #list == 0 then
        vim.notify("claude: nothing is waiting on this line")
        return
    end
    for _, entry in ipairs(list) do
        claude().answer(how, entry.tool, entry.agent.session)
    end
    draw()
end

local function open_transcript()
    local entry = rows[vim.fn.line(".")]
    if not entry then return end
    entry.tool.open = true
    claude().open_agent(entry.agent)
end

local function keys()
    return {
        { "a", function() answer("allow") end, mode = { "n", "x" }, desc = "Allow" },
        { "A", function() answer("always") end, mode = { "n", "x" }, desc = "Allow, and don't ask again" },
        { "d", function() answer("deny") end, mode = { "n", "x" }, desc = "Deny" },
        { "D", function() answer("reason") end, mode = { "n", "x" }, desc = "Deny, and say why" },
        { "<CR>", open_transcript, desc = "Go to the agent's transcript" },
        { "q", function() pcall(vim.cmd, "close") end, desc = "Close" },
        { "g?", function(v) v:help() end, desc = "Show these keys" },
    }
end

--- Opens the queue in a window along the bottom, or goes to it.
function M.open()
    if not valid() then
        view = malleable.open({
            name = "claude://queue",
            filetype = "claude_queue",
            keys = keys(),
            on_reload = draw,
            on_wipe = function() view = nil end,
        })
    end
    local win = vim.fn.bufwinid(view.buf)
    if win == -1 then
        local lines = M.render()
        vim.cmd(("botright %dsplit"):format(math.max(3, math.min(#lines + 1, 12))))
        win = vim.api.nvim_get_current_win()
        vim.api.nvim_win_set_buf(win, view.buf)
        vim.wo[win][0].number, vim.wo[win][0].relativenumber = false, false
        vim.wo[win][0].wrap = false
        vim.wo[win].winfixheight = true
    else
        vim.api.nvim_set_current_win(win)
    end
    draw()
end

function M.setup()
    vim.api.nvim_create_autocmd("User", {
        group = vim.api.nvim_create_augroup("neo.claude.queue", { clear = true }),
        pattern = "ClaudeAgents",
        callback = draw,
    })
end

return M
