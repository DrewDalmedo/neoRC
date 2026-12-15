-- lua/neo/plugins/claude/loop.lua
-- The build loop: :Claude fix runs :make, sends what quickfix holds to
-- Claude, waits for the turn, and runs :make again, until the build is
-- clean or a set number of rounds have gone by.
--
-- "Build" is :make with your makeprg. The makeprg option overrides it,
-- for every project (a string) or per directory (a table of directory to
-- command).
local config = require("neo.plugins.claude.config")
local context = require("neo.plugins.claude.context")

local M = {}

-- session -> { round, max }
local running = setmetatable({}, { __mode = "k" })

local function notify(message, level)
    vim.notify("claude: " .. message, level or vim.log.levels.INFO)
end

-- Whether directories are compared without regard to case, as Windows
-- names them.
M.ignore_case = vim.fn.has("win32") == 1

local function plain(path)
    path = vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(path), ":p")):gsub("(.)/$", "%1")
    return M.ignore_case and path:lower() or path
end

--- The makeprg option's command for `root`, or nil for Neovim's own.
function M.makeprg(root)
    local option = config.get().makeprg
    if type(option) == "string" then return option end
    if type(option) ~= "table" then return nil end
    root = plain(root)
    local best, best_dir
    for dir, command in pairs(option) do
        dir = plain(dir)
        if (root == dir or vim.startswith(root, dir .. "/")) and (not best_dir or #dir > #best_dir) then
            best, best_dir = command, dir
        end
    end
    return best
end

--- Runs :make. Returns the number of errors quickfix now holds and the
--- command that ran, or nil and what went wrong.
function M.build(root)
    local command = M.makeprg(root)
    local buf = vim.api.nvim_get_current_buf()
    local saved = vim.bo[buf].makeprg
    if command then vim.bo[buf].makeprg = command end
    local used = vim.bo[buf].makeprg ~= "" and vim.bo[buf].makeprg or vim.go.makeprg
    local ok, err = pcall(vim.cmd, "silent make!")
    if command and vim.api.nvim_buf_is_valid(buf) then vim.bo[buf].makeprg = saved end
    if not ok then return nil, tostring(err) end
    local count = 0
    for _, item in ipairs(vim.fn.getqflist()) do
        if item.valid == 1 then count = count + 1 end
    end
    return count, used
end

local function finish(session, message)
    running[session] = nil
    session.after_turn = nil
    if message then
        session:notice(message)
        require("neo.plugins.claude.ui").refresh(session)
        notify(message)
    end
end

local function step(session, state)
    if running[session] ~= state then return end
    local count, used = M.build(session.cwd)
    if not count then
        finish(session, "The build didn't run: " .. used)
        return
    end
    if count == 0 then
        finish(session, state.round == 0 and "The build is clean: nothing to fix"
            or ("The build is clean after %d round%s"):format(state.round, state.round == 1 and "" or "s"))
        return
    end
    if state.round >= state.max then
        finish(session, ("Stopped after %d round%s: %d error%s left, in quickfix"):format(
            state.round, state.round == 1 and "" or "s", count, count == 1 and "" or "s"))
        return
    end
    state.round = state.round + 1
    local lines = context.get("quickfix", context.capture({ root = session.cwd })) or {}
    local text = ("The build (`%s`) fails. Fix these errors. This is round %d of %d: the build runs again when you're done.\n%s")
        :format(used, state.round, state.max, table.concat(lines, "\n"))
    session.after_turn = function(result)
        if running[session] ~= state then return end
        if not result or result.is_error then
            finish(session, "The build loop stopped: the turn didn't finish")
            return
        end
        vim.schedule(function() step(session, state) end)
    end
    if not require("neo.plugins.claude").send(text, session) then finish(session) end
end

--- Starts the loop in `session`, for at most `rounds` rounds.
function M.fix(session, rounds)
    if running[session] then
        notify("already fixing the build: :Claude fix stop ends it")
        return
    end
    if session.busy then
        notify("Claude is working: wait for the turn, or :Claude stop", vim.log.levels.WARN)
        return
    end
    local state = { round = 0, max = rounds or config.get().fix_rounds }
    running[session] = state
    step(session, state)
end

--- Ends the loop after the turn that's running. Returns whether one was.
function M.stop(session)
    if not running[session] then
        notify("no build loop is running")
        return false
    end
    finish(session, "The build loop was stopped")
    return true
end

function M.running(session)
    return running[session] ~= nil
end

return M
