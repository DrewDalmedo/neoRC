-- lua/neo/plugins/claude/client.lua
-- Runs Claude Code headless and speaks its stream-json protocol: one JSON
-- object per line, both ways, for as long as the process lives.
--
--   local proc = client.start({
--       argv = client.argv(options, { resume = id }),
--       cwd = dir,
--       on_message = function(msg) ... end,   -- one decoded line of stdout
--       on_exit = function(code, stderr) ... end,
--   })
--   proc.send({ type = "user", ... })
--   proc.stop()
--
-- This is the transport the Agent SDK wraps. With --permission-prompt-tool
-- stdio, a tool that needs permission arrives as a control_request line and
-- is answered with a control_response line (see session.lua).
local M = {}

local STDERR_KEPT = 20

-- What makes `claude -p` a long-lived, two-way process.
local BASE = {
    "-p",
    "--input-format", "stream-json",
    "--output-format", "stream-json",
    "--verbose",
    "--include-partial-messages",
    "--permission-prompt-tool", "stdio",
}

-- npm installs Claude Code on Windows as claude.cmd, which can't be
-- spawned directly: it needs cmd.exe in front.
local function resolve(cmd)
    cmd = vim.deepcopy(cmd)
    if vim.fn.has("win32") == 1 then
        local path = vim.fn.exepath(cmd[1])
        if path ~= "" then
            cmd[1] = path
            local lower = path:lower()
            if lower:match("%.cmd$") or lower:match("%.bat$") then
                table.insert(cmd, 1, "/c")
                table.insert(cmd, 1, "cmd.exe")
            end
        end
    end
    return cmd
end

--- The command line for a process. session: resume (a session id) or
--- continue (true for the directory's most recent conversation), and mode.
function M.argv(options, session)
    session = session or {}
    local argv = resolve(options.cmd)
    vim.list_extend(argv, BASE)
    if session.mcp then
        vim.list_extend(argv, { "--mcp-config", session.mcp })
        if session.allowed and #session.allowed > 0 then
            vim.list_extend(argv, { "--allowedTools", table.concat(session.allowed, ",") })
        end
    end
    if options.model then
        vim.list_extend(argv, { "--model", options.model })
    end
    local mode = session.mode or options.permission_mode
    if mode then
        vim.list_extend(argv, { "--permission-mode", mode })
    end
    if session.budget then
        vim.list_extend(argv, { "--max-budget-usd", tostring(session.budget) })
    end
    if session.resume then
        vim.list_extend(argv, { "--resume", session.resume })
        -- A conversation that goes on from an earlier message, as a new
        -- one, so the original is still there to resume.
        if session.at then
            vim.list_extend(argv, { "--resume-session-at", session.at, "--fork-session" })
        end
    elseif session.continue then
        argv[#argv + 1] = "--continue"
    end
    vim.list_extend(argv, options.args or {})
    return argv
end

--- The command line for one answer and no conversation: the prompt goes
--- in on stdin and one JSON result comes out. extra: more arguments.
function M.oneshot_argv(options, extra)
    local argv = resolve(options.cmd)
    vim.list_extend(argv, { "-p", "--output-format", "json" })
    if options.model then
        vim.list_extend(argv, { "--model", options.model })
    end
    vim.list_extend(argv, extra or {})
    vim.list_extend(argv, options.args or {})
    return argv
end

--- Runs argv with stdin, and calls on_done(code, stdout, stderr) with
--- both as text. Returns the job, or nil and an error.
function M.oneshot(opts)
    local out, err = {}, {}
    local ok, id = pcall(vim.fn.jobstart, opts.argv, {
        cwd = opts.cwd,
        stdout_buffered = true,
        stderr_buffered = true,
        on_stdout = function(_, data) out = data end,
        on_stderr = function(_, data) err = data end,
        on_exit = function(_, code)
            opts.on_done(code, table.concat(out or {}, "\n"), table.concat(err or {}, "\n"))
        end,
    })
    if not ok or type(id) ~= "number" or id <= 0 then
        return nil, ok and ("can't run " .. tostring(opts.argv[1])) or tostring(id)
    end
    pcall(vim.fn.chansend, id, opts.stdin or "")
    pcall(vim.fn.chanclose, id, "stdin")
    return id
end

--- Returns feed(data) for a job's on_stdout: calls on_line for each whole
--- line, however the bytes were split into chunks.
function M.splitter(on_line)
    local partial = ""
    return function(data)
        if not data or #data == 0 then return end
        -- The first item continues the last chunk's unfinished line, and
        -- the last item is this chunk's own unfinished line.
        data = vim.list_extend({}, data)
        data[1] = partial .. data[1]
        partial = table.remove(data)
        for _, line in ipairs(data) do
            line = line:gsub("\r$", "")
            if line ~= "" then on_line(line) end
        end
    end
end

--- A line of stdout as a table, or nil for anything that isn't one.
function M.decode(line)
    local ok, msg = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
    if ok and type(msg) == "table" then return msg end
    return nil
end

--- env with what makes Git for Windows accept paths over 260 characters
--- added, for every git the process runs: an agent in a worktree has
--- paths longer than the repository's own. Git reads GIT_CONFIG_COUNT
--- and the numbered keys and values after it; ones already set are kept.
function M.long_path_env(env)
    local out = vim.deepcopy(env or {})
    local count = tonumber(out.GIT_CONFIG_COUNT or vim.env.GIT_CONFIG_COUNT) or 0
    out["GIT_CONFIG_KEY_" .. count] = "core.longpaths"
    out["GIT_CONFIG_VALUE_" .. count] = "true"
    out.GIT_CONFIG_COUNT = tostring(count + 1)
    return out
end

-- How long proc.stop(callback) waits for the process to go before it
-- calls back anyway.
M.STOP_TIMEOUT = 5000

--- opts: argv, cwd, env, on_message, on_exit. Returns the process, or
--- nil and an error.
function M.start(opts)
    local proc = { running = true }
    local stopped = {}
    local stderr = {}
    local feed = M.splitter(function(line)
        local msg = M.decode(line)
        if not msg then return end
        local ok, err = pcall(opts.on_message, msg)
        if not ok then
            vim.schedule(function()
                vim.notify("claude: " .. tostring(err), vim.log.levels.ERROR)
            end)
        end
    end)
    local keep_stderr = M.splitter(function(line)
        stderr[#stderr + 1] = line
        if #stderr > STDERR_KEPT then table.remove(stderr, 1) end
    end)

    local ok, id = pcall(vim.fn.jobstart, opts.argv, {
        cwd = opts.cwd,
        env = opts.env,
        on_stdout = function(_, data) feed(data) end,
        on_stderr = function(_, data) keep_stderr(data) end,
        on_exit = function(_, code)
            proc.running = false
            opts.on_exit(code, stderr)
            local waiting = stopped
            stopped = {}
            for _, callback in ipairs(waiting) do callback() end
        end,
    })
    if not ok or type(id) ~= "number" or id <= 0 then
        return nil, ok and ("can't run " .. tostring(opts.argv[1])) or tostring(id)
    end
    proc.id = id

    function proc.send(msg)
        if not proc.running then return false end
        return pcall(vim.fn.chansend, id, vim.json.encode(msg) .. "\n")
    end

    -- callback, when given, is called once the process has gone (or
    -- after M.STOP_TIMEOUT if it won't): on Windows nothing can remove
    -- the directory a running process is in.
    function proc.stop(callback)
        if not proc.running then
            if callback then vim.schedule(callback) end
            return
        end
        if callback then
            local called = false
            local function once()
                if called then return end
                called = true
                callback()
            end
            stopped[#stopped + 1] = once
            vim.defer_fn(once, M.STOP_TIMEOUT)
        end
        pcall(vim.fn.chanclose, id, "stdin")
        pcall(vim.fn.jobstop, id)
    end

    return proc
end

return M
