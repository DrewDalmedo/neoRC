vim.g.mapleader = " "

-- This checkout on 'runtimepath', so :help finds doc/ (:help neo-lsp).
-- It has no plugin/ or ftplugin/ of its own for Neovim to load from it.
vim.opt.runtimepath:append(vim.fs.dirname(vim.fs.normalize(debug.getinfo(1, "S").source:sub(2))))

require("neo.plugins.picker").setup()
require("neo.plugins.scope").setup()
require("neo.plugins.projects").setup()
require("neo.plugins.anchor").setup()
require("neo.plugins.wiki").setup()
require("neo.plugins.harbor").setup()
require("neo.plugins.syntax").setup()
require("neo.plugins.lc").setup()
require("neo.plugins.keel").setup()
require("neo.plugins.lsp").setup()
require("neo.plugins.vscode").setup()

require("neo.options")
require("neo.autocmds")
require("neo.keybinds")
require("neo.graphical").setup()

