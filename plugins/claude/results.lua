-- lua/neo/plugins/claude/results.lua
-- What Claude did and found, as editor data.
--
--   changes   the hunks a turn changed, as a quickfix list: one entry per
--             hunk, at its first changed line
--   findings  what a review found, as diagnostics in a namespace of their
--             own and as a quickfix list
--
-- A review is its own short run of Claude Code, apart from the
-- conversation, allowed to read and to look at git and nothing else. It
-- answers as data (--json-schema); a CLI without that flag answers in
-- path:line: message lines, which are read the same way.
local client = require("neo.plugins.claude.client")

local M = {}

M.ns = vim.api.nvim_create_namespace("neo.claude.findings")

local CHANGES_TITLE = "Claude: changes"
local FINDINGS_TITLE = "Claude: review"

M.SCHEMA = {
    type = "object",
    properties = {
        findings = {
            type = "array",
            items = {
                type = "object",
                properties = {
                    path = { type = "string", description = "Relative to the repository root" },
                    line = { type = "integer", description = "1-based line in the file as it is now" },
                    severity = { type = "string", enum = { "error", "warning", "info" } },
                    message = { type = "string", description = "One or two sentences" },
                },
                required = { "path", "line", "severity", "message" },
            },
        },
    },
    required = { "findings" },
}

-- What a review may do without asking. Everything else is refused, since
-- nobody is there to ask.
M.REVIEW_TOOLS = "Read Grep Glob Bash(git diff:*) Bash(git log:*) Bash(git show:*) Bash(git status:*)"

local function notify(message, level)
    vim.notify("claude: " .. message, level or vim.log.levels.INFO)
end

local function absolute(root, path)
    path = vim.fs.normalize(path)
    if path:match("^/") or path:match("^%a:/") then return path end
    return vim.fs.joinpath(root, path)
end

local function list_nr(id)
    if not id then return nil end
    local info = vim.fn.getqflist({ id = id, nr = 0 })
    return info.id == id and info.nr or nil
end

-- Replaces the list with this id when it's still in the stack, else adds
-- one. A new list goes on top of the stack and yours stays under it
-- (:colder). Returns the list's id.
local function set_list(id, title, items)
    if list_nr(id) then
        vim.fn.setqflist({}, "r", { id = id, title = title, items = items })
        return id
    end
    vim.fn.setqflist({}, " ", { title = title, items = items })
    return vim.fn.getqflist({ id = 0 }).id
end

local function show_list(id)
    local nr = list_nr(id)
    if not nr then return false end
    pcall(vim.cmd, nr .. "chistory")
    local win = vim.api.nvim_get_current_win()
    vim.cmd("botright copen")
    if vim.api.nvim_win_is_valid(win) then vim.api.nvim_set_current_win(win) end
    return true
end

-- Changes -------------------------------------------------------------------

--- The quickfix items for a session's changes: one per hunk, at the first
--- line it changed.
function M.change_items(changes)
    local items = {}
    for _, change in ipairs(changes or {}) do
        for _, hunk in ipairs(change.hunks or {}) do
            local line, text = hunk.newStart or 1, nil
            local removed
            for _, row in ipairs(hunk.lines or {}) do
                local sign = row:sub(1, 1)
                if sign == "+" then
                    text = row:sub(2)
                    break
                elseif sign == "-" then
                    removed = removed or row:sub(2)
                else
                    if removed then break end
                    line = line + 1
                end
            end
            if not text then text = removed and ("(removed) " .. removed) or "" end
            items[#items + 1] = {
                filename = change.path,
                lnum = math.max(line, 1),
                text = ("%s: %s"):format(change.created and "new file" or (change.tool or "Edit"), vim.trim(text)),
            }
        end
        if #(change.hunks or {}) == 0 then
            -- (a new file has no hunks: there was nothing to compare with)
            items[#items + 1] = {
                filename = change.path, lnum = 1,
                text = (change.created and "new file" or (change.tool or "Edit")),
            }
        end
    end
    return items
end

--- Puts a finished turn's changes in a quickfix list. Returns how many
--- entries it has.
function M.set_changes(session)
    local items = M.change_items(session.changes)
    if #items == 0 then return 0 end
    session.changes_list = set_list(session.changes_list, CHANGES_TITLE, items)
    return #items
end

--- Opens the list of the last turn that changed something.
function M.show_changes(session)
    if not show_list(session.changes_list) then
        notify("Claude hasn't changed any files in this conversation")
    end
end

-- Findings ------------------------------------------------------------------

local SEVERITY = {
    error = vim.diagnostic.severity.ERROR,
    warning = vim.diagnostic.severity.WARN,
    info = vim.diagnostic.severity.INFO,
}
local QF_TYPE = { error = "E", warning = "W", info = "I" }

-- owner -> path -> diagnostics, kept for files that aren't loaded yet.
-- The review is one owner; each agent that sets diagnostics is another,
-- with a namespace of its own.
local REVIEW = "review"
local waiting = {}
local findings_list

local function namespace(owner)
    if owner == REVIEW then return M.ns end
    return vim.api.nvim_create_namespace("neo.claude.findings." .. owner)
end

local function place(buf)
    local name = vim.fs.normalize(vim.api.nvim_buf_get_name(buf))
    for owner, paths in pairs(waiting) do
        local list = paths[name]
        if list then
            local last = vim.api.nvim_buf_line_count(buf) - 1
            local out = {}
            for _, d in ipairs(list) do
                out[#out + 1] = vim.tbl_extend("force", d, { lnum = math.min(d.lnum, last) })
            end
            vim.diagnostic.set(namespace(owner), buf, out)
        end
    end
end

--- Findings out of a review's answer: the structured ones, or the
--- path:line: message lines of its text.
function M.parse(result)
    local out = {}
    local structured = type(result) == "table" and result.structured_output
    if type(structured) == "table" and type(structured.findings) == "table" then
        for _, f in ipairs(structured.findings) do
            if type(f) == "table" and type(f.path) == "string" and type(f.message) == "string" then
                out[#out + 1] = {
                    path = f.path,
                    line = math.max(tonumber(f.line) or 1, 1),
                    severity = SEVERITY[f.severity] and f.severity or "warning",
                    message = f.message,
                }
            end
        end
        return out
    end
    local text = type(result) == "table" and result.result or result
    for line in tostring(text or ""):gmatch("[^\n]+") do
        local path, row, message = line:match("^%s*[-*]?%s*`?([^:`%s][^:`]-)`?:(%d+):%s*(.+)$")
        if path then
            local severity, rest = message:match("^(%a+):%s*(.+)$")
            if not SEVERITY[severity] then severity, rest = "warning", message end
            out[#out + 1] = { path = path, line = tonumber(row), severity = severity, message = rest }
        end
    end
    return out
end

--- Shows findings ({ path, line, severity, message }) as diagnostics and
--- as a quickfix list, replacing the last ones.
function M.set_findings(root, findings)
    local items = M.set_diagnostics(REVIEW, root, findings)
    if #items > 0 then
        findings_list = set_list(findings_list, FINDINGS_TITLE, items)
    end
    return #items
end

--- Shows findings as diagnostics under `owner`, replacing that owner's
--- last ones. source: what the diagnostics say they're from. Returns the
--- same findings as quickfix items.
function M.set_diagnostics(owner, root, findings, source)
    M.clear_findings(owner)
    local paths, items = {}, {}
    for _, f in ipairs(findings) do
        local path = absolute(root, f.path)
        paths[path] = paths[path] or {}
        table.insert(paths[path], {
            lnum = math.max((tonumber(f.line) or 1) - 1, 0), col = 0, message = f.message,
            severity = SEVERITY[f.severity] or SEVERITY.warning, source = source or "Claude",
        })
        items[#items + 1] = {
            filename = path, lnum = math.max(tonumber(f.line) or 1, 1), text = f.message,
            type = QF_TYPE[f.severity] or "W",
        }
    end
    waiting[owner] = paths
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buf) then place(buf) end
    end
    return items
end

--- Adds or replaces a quickfix list of an owner's own. Returns its id.
function M.set_list(id, title, items)
    return set_list(id, title, items)
end

--- Removes an owner's diagnostics, or everyone's without one.
function M.clear_findings(owner)
    for name in pairs(waiting) do
        if not owner or name == owner then
            vim.diagnostic.reset(namespace(name))
            waiting[name] = nil
        end
    end
    if not owner or owner == REVIEW then vim.diagnostic.reset(M.ns) end
end

function M.show_findings()
    if not show_list(findings_list) then notify("there are no review findings") end
end

--- What to review, as the words of the prompt. opts: ref (changes against
--- it), path (a file), first and last (lines of it).
function M.target(opts)
    opts = opts or {}
    if opts.path and opts.first then
        return ("lines %d to %d of `%s`"):format(opts.first, opts.last, opts.path)
    elseif opts.path then
        return ("the file `%s`"):format(opts.path)
    elseif opts.ref then
        return ("the changes on this branch against `%s` (run `git diff %s...HEAD`)"):format(opts.ref, opts.ref)
    end
    return "the uncommitted changes in this repository (run `git diff HEAD`, and `git status` for new files)"
end

function M.review_prompt(opts)
    return table.concat({
        "Review " .. M.target(opts) .. ".",
        "",
        "Report only real problems: bugs, mistakes, and risks. Put each at the line it is on, in the file as it is now, with the path relative to the repository root. Don't report style, and don't report what is fine. If you find nothing, report no findings.",
        "",
        "If you can't answer as structured data, write one finding per line as `path:line: severity: message`, with severity one of error, warning, info, and nothing else.",
    }, "\n")
end

--- Runs a review in root. on_done(findings, result) gets the findings and
--- the CLI's answer, or nil and an error.
function M.review(root, opts, on_done)
    local options = require("neo.plugins.claude.config").get()
    if vim.fn.executable(options.cmd[1]) ~= 1 then
        on_done(nil, ("%s isn't installed, or isn't on PATH"):format(options.cmd[1]))
        return nil
    end
    local job, err = client.oneshot({
        argv = client.oneshot_argv(options, {
            "--json-schema", vim.json.encode(M.SCHEMA),
            "--allowedTools", M.REVIEW_TOOLS,
        }),
        cwd = root,
        stdin = M.review_prompt(opts),
        on_done = function(code, stdout, stderr)
            local result
            -- (the answer is the last JSON value on stdout: a list of
            -- messages with --verbose, else the result alone)
            local ok, decoded = pcall(vim.json.decode, stdout, { luanil = { object = true, array = true } })
            if ok and type(decoded) == "table" then
                result = decoded[1] and decoded[#decoded] or decoded
            end
            if not result or result.is_error then
                local detail = result and result.result or vim.trim(stderr ~= "" and stderr or stdout)
                on_done(nil, ("the review failed (exit %d)%s"):format(code, detail ~= "" and (": " .. tostring(detail)) or ""))
                return
            end
            on_done(M.parse(result), result)
        end,
    })
    if not job then on_done(nil, err) end
    return job
end

function M.setup()
    vim.api.nvim_create_autocmd("BufReadPost", {
        group = vim.api.nvim_create_augroup("neo.claude.results", { clear = true }),
        callback = function(ev) place(ev.buf) end,
    })
end

return M
