-- lua/neo/plugins/lsp/servers.lua
-- The language servers neo knows out of the box, keyed by name. Each one:
--   filetypes     the filetypes it starts for
--   cmds          commands to try in order; the first whose program is
--                 executable wins. cmd = { ... } (one command), set in
--                 overrides.lua, replaces the whole list
--   root_markers  files or directories that mark a project's root, nearest
--                 first; without one, the file's own directory is the root
--   settings      sent as workspace/configuration, as each server reads it
--   init_options  sent with initialize
--   before_init   function(params, config), run just before initialize
--   install       a hint shown when no command is found

local M = {}

local windows = vim.fn.has("win32") == 1

-- The interpreter of a virtual environment at dir, or nil.
local function venv_python(dir)
    if not dir or dir == "" then return nil end
    local exe = windows and vim.fs.joinpath(dir, "Scripts", "python.exe")
        or vim.fs.joinpath(dir, "bin", "python")
    return vim.uv.fs_stat(exe) and exe or nil
end

--- The Python a project uses: an activated virtual environment, else a
--- .venv or venv directory at its root, else nil (the server's own guess).
function M.python_for(root)
    local active = venv_python(vim.env.VIRTUAL_ENV)
    if active then return active end
    if root then
        for _, name in ipairs({ ".venv", "venv" }) do
            local found = venv_python(vim.fs.joinpath(root, name))
            if found then return found end
        end
    end
    return nil
end

M.defaults = {
    python = {
        filetypes = { "python" },
        cmds = {
            { "basedpyright-langserver", "--stdio" },
            { "pyright-langserver", "--stdio" },
            { "pylsp" },
            { "jedi-language-server" },
        },
        root_markers = {
            "pyproject.toml", "setup.py", "setup.cfg", "requirements.txt",
            "Pipfile", "pyrightconfig.json", ".git",
        },
        settings = {
            python = {
                analysis = {
                    autoSearchPaths = true,
                    useLibraryCodeForTypes = true,
                    diagnosticMode = "openFilesOnly",
                },
            },
            basedpyright = {
                analysis = {
                    autoSearchPaths = true,
                    useLibraryCodeForTypes = true,
                    diagnosticMode = "openFilesOnly",
                },
            },
        },
        -- Point the server at the project's virtual environment, so what's
        -- installed there resolves (go to a library's definitions, its
        -- types) without activating it first: pyright and basedpyright
        -- read python.pythonPath, pylsp its jedi environment, and
        -- jedi-language-server an initialization option.
        before_init = function(params, config)
            local python = M.python_for(config.root_dir)
            if not python then return end
            -- In place: Neovim 0.10 keeps the table it was given.
            config.settings = config.settings or {}
            local s = config.settings
            s.python = s.python or {}
            s.python.pythonPath = s.python.pythonPath or python
            s.pylsp = s.pylsp or {}
            s.pylsp.plugins = s.pylsp.plugins or {}
            s.pylsp.plugins.jedi = s.pylsp.plugins.jedi or {}
            s.pylsp.plugins.jedi.environment = s.pylsp.plugins.jedi.environment or python
            params.initializationOptions = params.initializationOptions or {}
            local init = params.initializationOptions
            init.workspace = init.workspace or {}
            init.workspace.environmentPath = init.workspace.environmentPath or python
        end,
        install = "npm install -g pyright, or pip install basedpyright, or pip install python-lsp-server",
    },
    c = {
        filetypes = { "c", "cpp", "objc", "objcpp", "cuda" },
        cmds = {
            { "clangd" },
        },
        root_markers = {
            ".clangd", ".clang-tidy", ".clang-format", "compile_commands.json",
            "compile_flags.txt", "configure.ac", ".git",
        },
        install = "install clangd from LLVM, or your package manager (apt install clangd)",
    },
}

return M
