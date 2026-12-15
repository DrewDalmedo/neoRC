-- lua/neo/plugins/claude/worktree.lua
-- Git worktrees for agents, so several can work on one repository without
-- touching each other's files or yours. Each agent gets
--
--   <parent>/<repo>-claude/<name>     on the branch claude/<name>
--
-- beside the repository, not inside it, so searching the repository
-- doesn't find every agent's copy of every file.
--
-- Everything runs through Keel's git module. Removing never throws work
-- away quietly: a worktree with uncommitted changes is only removed when
-- asked to with force.
local git = require("neo.plugins.keel.git")

local M = {}

M.BRANCH_PREFIX = "claude/"

--- A name that is safe as a directory and a branch: lower case, with
--- anything else as "-". nil when nothing is left.
function M.slug(text)
    local slug = tostring(text or ""):lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
    if slug == "" then return nil end
    return slug
end

--- Where the worktree called name lives for the repository at root.
function M.path(root, name)
    root = vim.fs.normalize(root)
    return vim.fs.joinpath(vim.fs.dirname(root), vim.fs.basename(root) .. "-claude", name)
end

function M.branch(name)
    return M.BRANCH_PREFIX .. name
end

-- Every git call here and in take.lua allows paths over 260 characters
-- on Windows, where a worktree's paths are longer than the repository's
-- own and Git for Windows refuses them unless core.longpaths is set.
-- Elsewhere the setting does nothing.
local LONG = { "-c", "core.longpaths=true" }

local function long(args)
    return vim.list_extend(vim.deepcopy(LONG), args)
end

--- Keel's git.run and git.mutate, with long paths allowed.
M.git = {
    run = function(root, args, opts, callback) return git.run(root, long(args), opts, callback) end,
    mutate = function(root, args, opts, callback) return git.mutate(root, long(args), opts, callback) end,
}

--- Whether path is what a removal that failed half way leaves: a
--- directory that is no worktree any more (it has no .git).
function M.leftover(path)
    return vim.fn.isdirectory(path) == 1 and vim.uv.fs_stat(vim.fs.joinpath(path, ".git")) == nil
end

-- How many times a removal Windows refuses is tried again, and how long
-- between: a process that has just exited can hold its directory a moment.
M.RETRIES, M.RETRY_MS = 3, 300

local function detail(result)
    local text = vim.trim(result.stderr or "")
    if text == "" then text = vim.trim(result.stdout or "") end
    return text
end

--- Makes the worktree called name from root's HEAD, on a new branch.
--- callback({ path, branch }) or callback(nil, error).
function M.create(root, name, callback)
    local path, branch = M.path(root, name), M.branch(name)
    if vim.uv.fs_stat(path) then
        callback(nil, path .. " already exists")
        return
    end
    pcall(vim.fn.mkdir, vim.fs.dirname(path), "p")
    M.git.run(root, { "show-ref", "--verify", "--quiet", "refs/heads/" .. branch }, {}, function(ref)
        local had_branch = ref.code == 0
        M.git.mutate(root, { "worktree", "add", "-b", branch, path }, {}, function(result)
            if result.code == 0 then
                callback({ path = path, branch = branch })
                return
            end
            local why = detail(result)
            if why:lower():find("filename too long", 1, true) then
                why = why .. "\n(a path in the worktree is too long for Windows: "
                    .. "git config --global core.longpaths true lets Git make it)"
            elseif had_branch then
                why = why .. ("\n(git branch -D %s removes a branch an earlier agent left)"):format(branch)
            end
            -- A failed add can leave the branch it made, and part of the
            -- directory: without them gone, trying again fails too.
            if had_branch then
                callback(nil, why)
                return
            end
            pcall(vim.fn.delete, path, "rf")
            M.git.mutate(root, { "worktree", "prune" }, {}, function()
                M.git.mutate(root, { "branch", "-D", branch }, {}, function()
                    callback(nil, why)
                end)
            end)
        end)
    end)
end

--- root's worktrees: { path, branch, head, main }, the repository's own
--- first. Read from git, so ones made by hand or on another day are there.
function M.list(root, callback)
    M.git.run(root, { "worktree", "list", "--porcelain" }, {}, function(result)
        if result.code ~= 0 then
            callback(nil, detail(result))
            return
        end
        callback(M.parse(result.stdout))
    end)
end

--- The entries of `git worktree list --porcelain`.
function M.parse(text)
    local list, entry = {}, nil
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        line = line:gsub("\r$", "")
        local key, value = line:match("^(%S+)%s*(.*)$")
        if key == "worktree" then
            entry = { path = vim.fs.normalize(value), main = #list == 0 or nil }
            list[#list + 1] = entry
        elseif entry and key == "HEAD" then
            entry.head = value
        elseif entry and key == "branch" then
            entry.branch = value:gsub("^refs/heads/", "")
        elseif entry and key == "detached" then
            entry.detached = true
        end
    end
    return list
end

--- Whether the worktree at path has changes that aren't committed.
--- callback(dirty, error).
function M.dirty(path, callback)
    M.git.run(path, { "status", "--porcelain" }, {}, function(result)
        if result.code ~= 0 then
            callback(nil, detail(result))
        else
            callback(vim.trim(result.stdout) ~= "")
        end
    end)
end

--- Removes a worktree, and its branch when that is fully merged. opts:
--- path, branch, and force to remove one with uncommitted changes.
--- callback(true, { branch_kept }) or callback(nil, error, dirty).
function M.remove(root, opts, callback)
    local function branch_too()
        if not opts.branch then
            callback(true, {})
            return
        end
        -- (-d refuses a branch that isn't merged, which is the point)
        M.git.mutate(root, { "branch", "-d", opts.branch }, {}, function(deleted)
            callback(true, { branch_kept = deleted.code ~= 0 or nil })
        end)
    end
    -- What an earlier removal left when it failed half way: the files
    -- are gone already, so the directory and git's record of it go.
    if M.leftover(opts.path) then
        if #vim.fn.readdir(opts.path) > 0 and not opts.force then
            callback(nil, opts.path .. " isn't a worktree any more, but has files in it")
            return
        end
        pcall(vim.fn.delete, opts.path, "rf")
        if vim.uv.fs_stat(opts.path) then
            callback(nil, "couldn't delete " .. opts.path)
            return
        end
        M.git.mutate(root, { "worktree", "prune" }, {}, branch_too)
        return
    end
    M.dirty(opts.path, function(dirty, err)
        if dirty == nil and vim.uv.fs_stat(opts.path) then
            callback(nil, err)
            return
        end
        if dirty and not opts.force then
            callback(nil, "it has uncommitted changes", true)
            return
        end
        local args = { "worktree", "remove" }
        if opts.force then args[#args + 1] = "--force" end
        args[#args + 1] = opts.path
        local tries = 0
        local function try()
            tries = tries + 1
            M.git.mutate(root, args, {}, function(result)
                if result.code == 0 then
                    branch_too()
                elseif M.leftover(opts.path) then
                    -- git removed the files and then couldn't remove the
                    -- directory: finish the job.
                    opts = vim.tbl_extend("force", opts, { force = true })
                    vim.defer_fn(function() M.remove(root, opts, callback) end, M.RETRY_MS)
                elseif tries <= M.RETRIES and vim.uv.fs_stat(opts.path) then
                    vim.defer_fn(try, M.RETRY_MS)
                else
                    callback(nil, detail(result))
                end
            end)
        end
        try()
    end)
end

return M
