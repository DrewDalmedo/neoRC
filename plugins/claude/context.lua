-- lua/neo/plugins/claude/context.lua
-- Context sources: named ways of turning what the editor knows into lines
-- for a prompt. Each returns the lines, or nil and why it has nothing.
--
--   selection    the lines of a range, with their file
--   file         the file's path
--   diagnostics  the file's diagnostics
--   workspace    every loaded buffer's diagnostics
--   quickfix     the quickfix list
--   anchors      the project's anchored files
--   harbor       the files under the cursor or a range in a Harbor listing
--   diff         git diff of the working tree
--   staged       git diff of what's staged
--
-- Paths are sent rather than contents wherever Claude can read the file
-- itself. The lines go into the prompt buffer, where you can read and trim
-- them before sending: nothing is attached out of sight.
local M = {}

-- A diff or a list longer than this is cut, and says so.
M.MAX_LINES = 400

local SEVERITY = { "error", "warning", "info", "hint" }

--- path as Claude should see it: relative to root when inside it.
function M.relative(root, path)
    path = vim.fs.normalize(path)
    if root and path:sub(1, #root + 1) == root .. "/" then
        return path:sub(#root + 2)
    end
    return path
end

local function is_file(buf)
    return vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == ""
        and vim.api.nvim_buf_get_name(buf) ~= ""
end

--- What the sources read from: a buffer, the working directory, and a
--- line range when there is one. Taken before the prompt gets the focus.
function M.capture(opts)
    opts = opts or {}
    local buf = opts.buf or vim.api.nvim_get_current_buf()
    return {
        buf = buf,
        root = opts.root or vim.fs.normalize(vim.fn.getcwd()),
        first = opts.first,
        last = opts.last,
    }
end

local function cut(lines, what)
    if #lines <= M.MAX_LINES then return lines end
    local out = vim.list_slice(lines, 1, M.MAX_LINES)
    out[#out + 1] = ("... (%d more %s not shown)"):format(#lines - M.MAX_LINES, what)
    return out
end

local function one_line(text)
    return (vim.trim(tostring(text or "")):gsub("%s*\n%s*", " "))
end

local function diagnostic_lines(ctx, list)
    table.sort(list, function(a, b)
        local an, bn = vim.api.nvim_buf_get_name(a.bufnr), vim.api.nvim_buf_get_name(b.bufnr)
        if an ~= bn then return an < bn end
        if a.lnum ~= b.lnum then return a.lnum < b.lnum end
        return a.col < b.col
    end)
    local lines = {}
    for _, d in ipairs(list) do
        if is_file(d.bufnr) then
            local source = d.source and (" (" .. one_line(d.source):gsub("%.$", "") .. ")") or ""
            lines[#lines + 1] = ("%s:%d: %s: %s%s"):format(
                M.relative(ctx.root, vim.api.nvim_buf_get_name(d.bufnr)), d.lnum + 1,
                SEVERITY[d.severity] or "error", one_line(d.message), source)
        end
    end
    return lines
end

local function fenced(title, lines, lang)
    local out = { title, "", "```" .. (lang or "") }
    vim.list_extend(out, lines)
    vim.list_extend(out, { "```", "" })
    return out
end

local function git_diff(ctx, staged)
    local git = require("neo.plugins.keel.git")
    local repo = git.find(ctx.root)
    if not repo then return nil, "this isn't a Git repository" end
    local root = repo.root
    local args = { "diff", "--no-color", "--no-ext-diff" }
    if staged then args[#args + 1] = "--cached" end
    local result = git.run_sync(root, args)
    if result.code ~= 0 then return nil, vim.trim(result.stderr) end
    local text = result.stdout:gsub("\n+$", "")
    if text == "" then
        return nil, staged and "nothing is staged" or "the working tree has no changes"
    end
    return fenced(staged and "The staged changes:" or "The changes in the working tree:",
        cut(vim.split(text, "\n"), "lines"), "diff")
end

M.sources = {
    selection = {
        desc = "The selected lines, with their file",
        get = function(ctx)
            if not is_file(ctx.buf) then return nil, "this buffer isn't a file" end
            if not ctx.first then return nil, "select some lines first" end
            local path = M.relative(ctx.root, vim.api.nvim_buf_get_name(ctx.buf))
            return fenced(("`%s` lines %d-%d:"):format(path, ctx.first, ctx.last),
                vim.api.nvim_buf_get_lines(ctx.buf, ctx.first - 1, ctx.last, false), vim.bo[ctx.buf].filetype)
        end,
    },
    file = {
        desc = "The file's path",
        get = function(ctx)
            if not is_file(ctx.buf) then return nil, "this buffer isn't a file" end
            return { ("`%s`"):format(M.relative(ctx.root, vim.api.nvim_buf_get_name(ctx.buf))), "" }
        end,
    },
    diagnostics = {
        desc = "The file's diagnostics",
        get = function(ctx)
            if not is_file(ctx.buf) then return nil, "this buffer isn't a file" end
            local lines = diagnostic_lines(ctx, vim.diagnostic.get(ctx.buf))
            if #lines == 0 then return nil, "this file has no diagnostics" end
            return fenced("Diagnostics:", cut(lines, "diagnostics"))
        end,
    },
    workspace = {
        desc = "Every open file's diagnostics",
        get = function(ctx)
            local lines = diagnostic_lines(ctx, vim.diagnostic.get(nil))
            if #lines == 0 then return nil, "there are no diagnostics" end
            return fenced("Diagnostics:", cut(lines, "diagnostics"))
        end,
    },
    quickfix = {
        desc = "The quickfix list",
        get = function(ctx)
            local list = vim.fn.getqflist({ items = 1, title = 1 })
            local lines = {}
            for _, item in ipairs(list.items or {}) do
                local name = item.bufnr and item.bufnr > 0 and vim.api.nvim_buf_get_name(item.bufnr) or ""
                if name ~= "" and item.valid == 1 then
                    lines[#lines + 1] = ("%s:%d: %s"):format(M.relative(ctx.root, name), item.lnum, one_line(item.text))
                elseif vim.trim(item.text or "") ~= "" then
                    lines[#lines + 1] = one_line(item.text)
                end
            end
            if #lines == 0 then return nil, "the quickfix list is empty" end
            local title = vim.trim(list.title or "")
            return fenced(title ~= "" and ("The quickfix list (%s):"):format(title) or "The quickfix list:",
                cut(lines, "entries"))
        end,
    },
    anchors = {
        desc = "The project's anchored files",
        get = function(ctx)
            local ok, store = pcall(require, "neo.plugins.anchor.store")
            if not ok then return nil, "the anchor plugin isn't here" end
            local lines = {}
            for _, slot in ipairs(store.get(store.real(ctx.root))) do
                if slot ~= "" then lines[#lines + 1] = ("`%s`"):format(slot) end
            end
            if #lines == 0 then return nil, "this project has no anchors" end
            lines[#lines + 1] = ""
            return lines
        end,
    },
    wiki = {
        desc = "The project's wiki page",
        get = function(ctx)
            local ok, pages = pcall(require, "neo.plugins.wiki.projects")
            local found, page = pcall(function() return ok and pages.at(ctx.root) end)
            if not ok or not found then return nil, "the wiki plugin isn't here" end
            if not page then return nil, "this directory isn't one of your projects" end
            if vim.fn.filereadable(page.path) == 0 then return nil, ("%s has no wiki page yet"):format(page.label) end
            local buf = require("neo.plugins.wiki.paths").buffer(page.path)
            local lines = buf and vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_lines(buf, 0, -1, false)
                or vim.fn.readfile(page.path)
            if #lines == 0 then return nil, ("%s's wiki page is empty"):format(page.label) end
            return fenced(("The wiki page of the project %s:"):format(page.label), cut(lines, "lines"), "markdown")
        end,
    },
    harbor = {
        desc = "The files under the cursor or selection in a Harbor listing",
        get = function(ctx)
            local ok, harbor = pcall(require, "neo.plugins.harbor")
            local dir = ok and harbor.dir(ctx.buf)
            if not dir then return nil, "this isn't a Harbor listing" end
            local entry = require("neo.plugins.harbor.view").entry
            local parse = require("neo.plugins.harbor.diff").parse_line
            local first = ctx.first or vim.api.nvim_win_get_cursor(0)[1]
            local lines = {}
            for _, line in ipairs(vim.api.nvim_buf_get_lines(ctx.buf, first - 1, ctx.last or first, false)) do
                local id = parse(line)
                local found = id and entry(id)
                if found then
                    local path = M.relative(ctx.root, found.path)
                    if found.type == "directory" and path:sub(-1) ~= "/" then path = path .. "/" end
                    lines[#lines + 1] = ("`%s`"):format(path)
                end
            end
            if #lines == 0 then return nil, "no saved file is on those lines" end
            lines[#lines + 1] = ""
            return lines
        end,
    },
    diff = {
        desc = "git diff of the working tree",
        get = function(ctx) return git_diff(ctx, false) end,
    },
    staged = {
        desc = "git diff of what's staged",
        get = function(ctx) return git_diff(ctx, true) end,
    },
}

--- The sources' names, in the order the picker lists them.
M.order = { "selection", "file", "diagnostics", "workspace", "quickfix", "anchors", "wiki", "harbor", "diff", "staged" }

--- The lines of source `name` for ctx, or nil and why not.
function M.get(name, ctx)
    local source = M.sources[name]
    if not source then return nil, "no such context: " .. tostring(name) end
    local ok, lines, why = pcall(source.get, ctx)
    if not ok then return nil, tostring(lines) end
    return lines, why
end

--- The source a bare `:Claude add` means for ctx.
function M.default(ctx)
    local ok, harbor = pcall(require, "neo.plugins.harbor")
    if ok and harbor.dir(ctx.buf) then return "harbor" end
    return ctx.first and "selection" or "file"
end

return M
