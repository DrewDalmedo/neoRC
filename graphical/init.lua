local M = {}

M.defaults = {
    font_family = "UbuntuMono Nerd Font",
    font_size = 22,
}

-- The GUIs' colorscheme: retrobox, unless overrides.lua names one. That
-- one is already applied by then (plugins/vscode does it at startup), so
-- it is left as it is.
function M.colorscheme()
    local ok, cfg = pcall(require, "neo.overrides")
    local chosen = ok and type(cfg) == "table" and cfg.colorscheme
    if type(chosen) == "string" and chosen ~= "" then return end
    vim.cmd("color retrobox")
end

function M.setup()
    local ok, cfg = pcall(require, "neo.overrides")
    local overrides = (ok and type(cfg) == "table") and cfg.graphical or {}

    local font_family = overrides.font_family or M.defaults.font_family
    local font_size = overrides.font_size or M.defaults.font_size

    vim.opt.guifont = font_family .. ":h" .. font_size

    -- NOTE: Neovim-Qt is loaded on UIEnter autocmd. See comment in autocmds.lua for details.

    if vim.g.neovide then
        require("neo.graphical.neovide")
    end

    -- neoGUI sets vim.g.neogui before the config is read
    if vim.g.neogui then
        require("neo.graphical.neogui")
    end
end

return M
