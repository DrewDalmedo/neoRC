-- lua/neo/plugins/wiki/tests/helpers.lua
-- What the wiki's tests share: a fixture of projects and an empty wiki in
-- a temporary directory, and vim.notify caught for checking.
local H = {}

local paths = require("neo.plugins.wiki.paths")

H.notes = {}
vim.notify = function(msg) H.notes[#H.notes + 1] = tostring(msg) end

function H.noted(text)
    for _, msg in ipairs(H.notes) do
        if msg:find(text, 1, true) then return true end
    end
    return false
end

function H.clear_notes()
    H.notes = {}
end

function H.feed(keys)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "x", false)
end

function H.write(path, lines)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines, path)
end

function H.exists(path)
    return vim.uv.fs_stat(path) ~= nil
end

--- The current buffer's file, in its real form.
function H.current()
    return paths.real(vim.api.nvim_buf_get_name(0))
end

function H.lines()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

--- One window, no buffers but an empty one.
function H.reset()
    vim.cmd("silent! only!")
    vim.cmd("enew!")
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if buf ~= vim.api.nvim_get_current_buf() then
            pcall(vim.api.nvim_buf_delete, buf, { force = true })
        end
    end
    vim.w.wiki_back, vim.w.wiki_return = nil, nil
    H.clear_notes()
end

--- A fresh fixture, with the projects and wiki plugins set up on it:
---   <tmp>/Code/alpha, <tmp>/Code/beta    projects tagged Code
---   <tmp>/Other/gamma                    one project, shown as Pinned/Gamma
---   <tmp>/loose                          a directory that is no project
---   <tmp>/wiki                           the wiki (not made yet)
--- Returns { tmp, wiki }, both in their real form: a Windows temp
--- directory can be an 8.3 short name, and macOS's is behind a symlink.
function H.fixture()
    local tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp, "p")
    tmp = paths.real(tmp)
    for _, dir in ipairs({ "Code/alpha", "Code/beta", "Other/gamma", "loose" }) do
        vim.fn.mkdir(tmp .. "/" .. dir, "p")
    end
    H.write(tmp .. "/Code/alpha/main.txt", { "one", "two", "three", "four", "five" })
    local store = require("neo.plugins.projects.store")
    store.file = tmp .. "/data/projects.json"
    require("neo.plugins.projects").setup({ dirs = {
        tmp .. "/Code",
        { tmp .. "/Other/gamma", single = true, tag = "Pinned", name = "Gamma" },
    } })
    require("neo.plugins.wiki").setup({ dir = tmp .. "/wiki" })
    return { tmp = tmp, wiki = tmp .. "/wiki" }
end

function H.cd(dir)
    vim.cmd("cd " .. vim.fn.fnameescape(dir))
end

return H
