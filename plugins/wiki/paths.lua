-- lua/neo/plugins/wiki/paths.lua
-- Where the wiki is, which files are in it, and the names it gives things.
--
-- M.dir is the wiki directory, absolute and normalized; setup() sets it.
-- Paths are compared in their real form (symlinks resolved, so macOS's
-- /var -> /private/var or a linked data directory give one name), and
-- without regard to case on Windows.

local M = {}

local uv = vim.uv
local windows = vim.fn.has("win32") == 1

-- The wiki directory. init.lua's setup() sets it (the tests repoint it).
M.dir = nil

M.INDEX = "index.md"
-- The directory project pages live in, under the wiki directory.
M.PROJECTS = "projects"

--- path as compared with others: case-insensitively on Windows.
function M.key(path)
    return windows and path:lower() or path
end

--- path (absolute) normalized, with symlinks resolved as far as it exists:
--- a page that isn't written yet still gets its directory's real name.
function M.real(path)
    path = vim.fs.normalize(path, { expand_env = false })
    local rest, cur = {}, path
    while true do
        local real = uv.fs_realpath(cur)
        if real then
            real = vim.fs.normalize(real, { expand_env = false })
            for i = #rest, 1, -1 do
                real = (real:sub(-1) == "/" and real or real .. "/") .. rest[i]
            end
            return real
        end
        local parent = vim.fs.dirname(cur)
        if not parent or parent == cur or parent == "." then
            return path
        end
        rest[#rest + 1] = vim.fs.basename(cur)
        cur = parent
    end
end

--- The wiki directory in its real form.
function M.root()
    return M.real(M.dir)
end

--- The index page.
function M.index()
    return vim.fs.joinpath(M.dir, M.INDEX)
end

--- path (absolute) relative to the wiki directory, with / between its
--- parts, or nil when it isn't inside the wiki.
function M.relative(path)
    local root = M.root()
    local real = M.real(path)
    local prefix = root:sub(-1) == "/" and root or root .. "/"
    if #real > #prefix and M.key(real:sub(1, #prefix)) == M.key(prefix) then
        return real:sub(#prefix + 1)
    end
    return nil
end

--- Whether buf is a page: a file buffer whose file is inside the wiki.
function M.is_page(buf)
    buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
    if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].buftype ~= "" then
        return false
    end
    local name = vim.api.nvim_buf_get_name(buf)
    return name ~= "" and M.dir ~= nil and M.relative(name) ~= nil
end

-- Names Windows keeps for devices, whatever extension follows them.
local RESERVED = { CON = true, PRN = true, AUX = true, NUL = true }
for i = 1, 9 do
    RESERVED["COM" .. i] = true
    RESERVED["LPT" .. i] = true
end

--- text as a file or directory name that every platform accepts: the
--- characters Windows forbids become _, trailing dots and spaces go, a
--- device name (CON, NUL, COM1, ...) gets a _ after it, and nothing at all
--- becomes _. The same on every platform, so a page made on Linux can
--- always be checked out on Windows.
function M.slug(text)
    local s = tostring(text):gsub('[%c<>:"/\\|%?%*]', "_")
    s = s:gsub("[%. ]+$", "")
    if s == "" then
        return "_"
    end
    local stem = s:match("^[^.]*")
    if RESERVED[stem:upper()] then
        s = stem .. "_" .. s:sub(#stem + 1)
    end
    return s
end

--- a and b compared as names on a file system that ignores case, which
--- the wiki may one day be opened on.
function M.fold(name)
    return vim.fn.tolower(name)
end

--- name as an entry of the directory parent is already spelled, when one
--- differs from it only in case (a page made on another machine); else
--- name itself.
function M.spelled(parent, name)
    local want, found = M.fold(name), nil
    local exact = false
    pcall(function()
        for entry in vim.fs.dir(parent) do
            if entry == name then
                exact = true
            elseif M.fold(entry) == want and (not found or entry < found) then
                found = entry
            end
        end
    end)
    return (not exact and found) or name
end

return M
