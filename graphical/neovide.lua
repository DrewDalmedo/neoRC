vim.o.background = "dark"
require("neo.graphical").colorscheme()

-- no animations: the cursor, scrolling, and windows jump straight to their new position
vim.g.neovide_position_animation_length = 0
vim.g.neovide_scroll_animation_length = 0
vim.g.neovide_scroll_animation_far_lines = 0
vim.g.neovide_cursor_animation_length = 0
vim.g.neovide_cursor_short_animation_length = 0
vim.g.neovide_cursor_animate_in_insert_mode = false
vim.g.neovide_cursor_animate_command_line = false
vim.g.neovide_cursor_smooth_blink = false
vim.g.neovide_cursor_vfx_mode = ""
-- percent per second, clamped to the target, so the bar fills in one frame
vim.g.neovide_progress_bar_animation_speed = 100000

-- fullscreen
vim.keymap.set("n", "<F11>", "<cmd>lua vim.g.neovide_fullscreen = not vim.g.neovide_fullscreen<cr>", { noremap = true, silent = true })

-- live resizing
vim.keymap.set({ "n", "v" }, "<C-=>", "<cmd>lua vim.g.neovide_scale_factor = vim.g.neovide_scale_factor + 0.1<cr>", { noremap = true, silent = true })
vim.keymap.set({ "n", "v" }, "<C-->", "<cmd>lua vim.g.neovide_scale_factor = vim.g.neovide_scale_factor - 0.1<cr>", { noremap = true, silent = true })
vim.keymap.set({ "n", "v" }, "<C-0>", "<cmd>lua vim.g.neovide_scale_factor = 1<cr>", { noremap = true, silent = true })
