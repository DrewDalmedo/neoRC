-- lua/neo/plugins/claude/registry.lua
-- The agents: every Claude session this Neovim has, and what each is for.
--
-- An agent is { id, name, dir, session, worktree, task }. The agent of a
-- plain :Claude in a directory is that directory's main agent, with the
-- directory as its id.
--
-- An agent's state is worked out when asked, never stored:
--
--   needs you   a tool call or a question is waiting for an answer
--   working     a turn is running
--   failed      Claude Code exited with an error
--   done        a turn ended while its transcript wasn't on screen
--   idle        nothing running, nothing unread
--   stopped     known from an earlier Neovim; not running here
--
-- Any change of state fires the User autocommand ClaudeAgents, once, a
-- moment later. Everything that shows agents redraws from that and never
-- polls.
--
-- The list is saved to the `agents_file` option's JSON file (name,
-- directory, task, and Claude's session id), so a later Neovim can list
-- them and pick one up. Processes never outlive Neovim.
local Session = require("neo.plugins.claude.session")

local M = {}

M.VERSION = 1

-- id -> agent, and the ids in the order the agents were made.
local agents, order = {}, {}
-- id -> record, from the file: agents of an earlier Neovim.
local saved = nil
local last_states = {}
local event_queued = false

local function file()
    return require("neo.plugins.claude.config").get().agents_file
end

local function read()
    local f = io.open(file(), "r")
    if not f then return {} end
    local text = f:read("*a")
    f:close()
    local ok, doc = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
    local out = {}
    if ok and type(doc) == "table" and type(doc.agents) == "table" then
        for _, record in ipairs(doc.agents) do
            if type(record) == "table" and type(record.id) == "string" and type(record.dir) == "string" then
                out[record.id] = record
            end
        end
    end
    return out
end

local function record_of(agent)
    return {
        id = agent.id,
        name = agent.name,
        dir = agent.dir,
        worktree = agent.worktree,
        branch = agent.branch,
        repo = agent.repo,
        task = agent.task,
        wiki = agent.wiki,
        session_id = agent.session.id,
    }
end

-- Rewrites the file with this Neovim's agents over what is there, so
-- another Neovim's agents in other directories are kept.
local function write()
    local records = read()
    for id, agent in pairs(agents) do
        if agent.session.id or agent.task then
            records[id] = record_of(agent)
        end
    end
    for id in pairs(M.removed or {}) do records[id] = nil end
    local list = vim.tbl_values(records)
    table.sort(list, function(a, b) return a.id < b.id end)
    local path = file()
    local ok = pcall(function()
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local tmp = path .. ".tmp"
        vim.fn.writefile({ vim.json.encode({ version = M.VERSION, agents = list }) }, tmp)
        assert(vim.uv.fs_rename(tmp, path))
    end)
    saved = records
    return ok
end

local function load()
    if not saved then saved = read() end
    return saved
end

--- The state of an agent (see the top of this file).
function M.state(agent)
    local session = agent.session
    if not session then return "stopped" end
    if #session.pending > 0 then return "needs you" end
    if session.busy then return "working" end
    if session.failed then return "failed" end
    if session.unread then return "done" end
    return "idle"
end

local function fire()
    event_queued = false
    local changed = false
    local seen = {}
    for id, agent in pairs(agents) do
        local state = M.state(agent) .. "|" .. tostring(agent.session.id) .. "|" .. tostring(agent.task)
        seen[id] = true
        if last_states[id] ~= state then
            last_states[id] = state
            changed = true
        end
    end
    for id in pairs(last_states) do
        if not seen[id] then
            last_states[id] = nil
            changed = true
        end
    end
    if not changed then return end
    write()
    pcall(vim.api.nvim_exec_autocmds, "User", { pattern = "ClaudeAgents", modeline = false })
end

--- Says that something about an agent may have changed. Cheap, and safe
--- to call for every message.
function M.touch()
    if event_queued then return end
    event_queued = true
    vim.schedule(fire)
end

--- Adds an agent. opts: id, dir, and optionally name, task, worktree,
--- branch, mode, session_id (a conversation to pick up).
function M.add(opts)
    local session = Session.new({ cwd = opts.dir, mode = opts.mode })
    local agent = {
        id = opts.id,
        name = opts.name or vim.fs.basename(opts.dir),
        dir = opts.dir,
        worktree = opts.worktree,
        branch = opts.branch,
        repo = opts.repo,
        task = opts.task,
        -- The wiki checkbox the task came from (see tasks.lua).
        wiki = opts.wiki,
        session = session,
        main = opts.main or nil,
    }
    session.agent = agent
    session.id = opts.session_id
    agents[agent.id] = agent
    order[#order + 1] = agent.id
    if M.removed then M.removed[agent.id] = nil end
    M.touch()
    return agent
end

--- dir's main agent, made the first time.
function M.main(dir)
    return agents[dir] or M.add({ id = dir, dir = dir, main = true })
end

function M.get(id)
    return agents[id]
end

--- Every agent: this Neovim's in the order they were made, then the ones
--- only the file knows, as { id, name, dir, task, session_id, saved = true }.
function M.list()
    local list = {}
    for _, id in ipairs(order) do
        if agents[id] then list[#list + 1] = agents[id] end
    end
    local rest = {}
    for id, record in pairs(load()) do
        if not agents[id] then
            rest[#rest + 1] = vim.tbl_extend("force", record, { saved = true })
        end
    end
    table.sort(rest, function(a, b) return a.id < b.id end)
    return vim.list_extend(list, rest)
end

--- Every waiting tool call, across agents: { agent, tool }.
function M.waiting()
    local list = {}
    for _, id in ipairs(order) do
        local agent = agents[id]
        for _, tool in ipairs(agent and agent.session.pending or {}) do
            list[#list + 1] = { agent = agent, tool = tool }
        end
    end
    return list
end

--- How many agents are in `state`.
function M.count(state)
    local n = 0
    for _, agent in pairs(agents) do
        if M.state(agent) == state then n = n + 1 end
    end
    return n
end

--- Forgets an agent here. keep: leave it in the file, to pick up later.
function M.remove(id, keep)
    agents[id] = nil
    for i, other in ipairs(order) do
        if other == id then
            table.remove(order, i)
            break
        end
    end
    if not keep then
        M.removed = M.removed or {}
        M.removed[id] = true
        if saved then saved[id] = nil end
        write()
    end
    M.touch()
end

--- Starts over: for the tests, and for a changed agents_file.
function M.reset()
    agents, order, saved, last_states = {}, {}, nil, {}
    M.removed = nil
end

return M
