-- lua/neo/plugins/claude/config.lua
-- Options: the defaults, then the claude section of overrides.lua, then
-- require("neo.plugins.claude").setup(opts).
local M = {}

M.defaults = {
    -- The Claude Code command: a string, or a list for one with arguments.
    -- A leading "~/" expands to the home directory.
    cmd = "claude",
    -- Extra arguments for every start, e.g. { "--add-dir", "../lib" }.
    args = {},
    -- --model for new processes, or nil for Claude Code's own default.
    model = nil,
    -- The permission mode to start in: "default", "acceptEdits", "plan",
    -- ... or nil for Claude Code's own default. :Claude mode changes it.
    permission_mode = nil,
    -- How the transcript opens: an Ex command that splits the window.
    split = "botright vsplit",
    -- The height of the prompt window under it.
    prompt_height = 8,
    -- Where your prompt files for every project live (see prompts.lua).
    -- nil: prompts/ in Neovim's config directory.
    prompts = nil,
    -- Start every conversation with the project's anchored files, as
    -- paths at the top of its first prompt.
    anchors = false,
    -- Let Claude ask this Neovim about open files, diagnostics, the
    -- language server and quickfix (see mcp.lua). false turns it off.
    tools = true,
    -- Where the list of agents is kept between Neovims (see registry.lua).
    -- nil: neo/claude.json in Neovim's data directory.
    agents_file = nil,
    -- The permission mode agents started from the board begin in. They
    -- work in a worktree of their own, so "acceptEdits" lets them edit
    -- there freely and still ask before running commands.
    board_mode = "acceptEdits",
    -- How many agents may be working at once before the board refuses to
    -- start another.
    max_agents = 4,
}

M.options = nil

local function overrides()
    local ok, cfg = pcall(require, "neo.overrides")
    if not ok then
        if not tostring(cfg):find("not found", 1, true) then
            vim.notify("claude: failed to load overrides.lua:\n" .. tostring(cfg), vim.log.levels.ERROR)
        end
        return {}
    end
    if type(cfg) ~= "table" or type(cfg.claude) ~= "table" then
        return {}
    end
    return cfg.claude
end

local function expand(path)
    if type(path) == "string" and path:match("^~[/\\]") then
        return vim.fs.normalize(path)
    end
    return path
end

local function check(opts)
    local ok, err = pcall(function()
        local cmd = opts.cmd
        assert(type(cmd) == "string" or (type(cmd) == "table" and #cmd > 0),
            "cmd: a string or a non-empty list")
        assert(type(opts.args) == "table", "args: a list")
        assert(opts.model == nil or type(opts.model) == "string", "model: a string")
        assert(opts.permission_mode == nil or type(opts.permission_mode) == "string",
            "permission_mode: a string")
        assert(type(opts.split) == "string", "split: an Ex command")
        assert(type(opts.prompt_height) == "number" and opts.prompt_height >= 1,
            "prompt_height: a number")
        assert(type(opts.prompts) == "string", "prompts: a directory")
        assert(type(opts.anchors) == "boolean", "anchors: true or false")
        assert(type(opts.tools) == "boolean", "tools: true or false")
        assert(type(opts.board_mode) == "string", "board_mode: a string")
        assert(type(opts.max_agents) == "number" and opts.max_agents >= 1, "max_agents: a number")
    end)
    if not ok then
        error("claude: bad option " .. tostring(err):gsub("^.-:%d+: ", ""), 0)
    end
end

function M.setup(opts)
    local merged = vim.deepcopy(M.defaults)
    for _, layer in ipairs({ overrides(), opts or {} }) do
        merged = vim.tbl_deep_extend("force", merged, layer)
        -- Lists replace the default rather than being merged into it.
        if layer.cmd ~= nil then merged.cmd = vim.deepcopy(layer.cmd) end
        if layer.args ~= nil then merged.args = vim.deepcopy(layer.args) end
    end
    if type(merged.cmd) == "table" then
        merged.cmd[1] = expand(merged.cmd[1])
    else
        merged.cmd = { expand(merged.cmd) }
    end
    merged.prompts = vim.fs.normalize(merged.prompts or vim.fs.joinpath(vim.fn.stdpath("config"), "prompts"))
    merged.agents_file = vim.fs.normalize(merged.agents_file
        or vim.fs.joinpath(vim.fn.stdpath("data"), "neo", "claude.json"))
    check(merged)
    M.options = merged
    return merged
end

function M.get()
    return M.options or M.setup()
end

return M
