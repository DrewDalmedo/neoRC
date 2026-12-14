-- lua/neo/plugins/wiki/paths.lua
-- Where the wiki is, which files are in it, and the names it gives things.
--
-- M.dir is the wiki directory, absolute and normalized; setup() sets it.
-- A file is in the wiki when its path is under the directory's, either as
-- the two are written or in their real form (symlinks resolved, so macOS's
-- /var -> /private/var or a linked data directory give one name). On
-- Windows \ and / are the same separator, and case doesn't count.

local M = {}

local uv = vim.uv

-- Whether paths are Windows': the tests set it to try Windows' paths on
-- other systems.
M.windows = vim.fn.has("win32") == 1

--- path with / for every separator and . and .. taken out, as written
--- otherwise.
function M.normal(path)
    return vim.fs.normalize(path, { expand_env = false, win = M.windows })
end

-- The wiki directory. init.lua's setup() sets it (the tests repoint it).
M.dir = nil

M.INDEX = "index.md"
-- The directory project pages live in, under the wiki directory.
M.PROJECTS = "projects"

--- path as compared with others: case-insensitively on Windows.
function M.key(path)
    return M.windows and path:lower() or path
end

--- path (absolute) normalized, with symlinks resolved as far as it exists:
--- a page that isn't written yet still gets its directory's real name.
function M.real(path)
    path = M.normal(path)
    local rest, cur = {}, path
    while true do
        local real = uv.fs_realpath(cur)
        if real then
            real = M.normal(real)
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

-- path relative to root, or nil when it isn't inside it.
local function under(path, root)
    local prefix = root:sub(-1) == "/" and root or root .. "/"
    if #path > #prefix and M.key(path:sub(1, #prefix)) == M.key(prefix) then
        return path:sub(#prefix + 1)
    end
    return nil
end

--- path (absolute) relative to the wiki directory, with / between its
--- parts, or nil when it isn't inside the wiki.
function M.relative(path)
    if not M.dir then
        return nil
    end
    -- as written first: it asks nothing of the file system, and is all
    -- there is to go by where a real path can't be had
    return under(M.normal(path), M.normal(M.dir)) or under(M.real(path), M.root())
end

--- Whether a and b (absolute) are one file, as far as their names go.
function M.same(a, b)
    return M.key(M.normal(a)) == M.key(M.normal(b)) or M.key(M.real(a)) == M.key(M.real(b))
end

--- The buffer of file (absolute), or nil. (bufnr() would read the name as
--- a pattern, and a page can be called "notes [old].md".)
function M.buffer(file)
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        local name = vim.api.nvim_buf_get_name(buf)
        if name ~= "" and vim.bo[buf].buftype == "" and M.same(name, file) then
            return buf
        end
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
    return name ~= "" and M.relative(name) ~= nil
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
