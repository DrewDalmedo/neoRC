vim.o.background = "dark"
require("neo.graphical").colorscheme()

-- neoGUI has no animations, so there is nothing to turn off, and it has no
-- fullscreen setting, so <F11> is left unmapped.

-- live resizing; neogui_scale is unset until changed, and neoGUI takes 0.25 to 8
local function scale(step)
    local value = (tonumber(vim.g.neogui_scale) or 1) + step
    vim.g.neogui_scale = math.min(8, math.max(0.25, value))
end

vim.keymap.set({ "n", "v" }, "<C-=>", function() scale(0.1) end, { silent = true })
vim.keymap.set({ "n", "v" }, "<C-->", function() scale(-0.1) end, { silent = true })
vim.keymap.set({ "n", "v" }, "<C-0>", function() vim.g.neogui_scale = 1 end, { silent = true })
