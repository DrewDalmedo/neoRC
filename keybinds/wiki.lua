vim.keymap.set("n", "<leader>ww", "<cmd>Wiki index<cr>", { desc = "Wiki: Index" })
vim.keymap.set("n", "<leader>wf", "<cmd>Wiki pages<cr>", { desc = "Wiki: Find a Page" })
vim.keymap.set("n", "<leader>wg", "<cmd>Wiki grep<cr>", { desc = "Wiki: Search the Pages" })

-- The project page toggle: to the notes of the project you're in, and the
-- same key back. <leader>wp can't be typed while inserting or in a
-- terminal, so <C-'> does it from every mode, leaving the mode first.
local toggle = "<cmd>Wiki project<cr>"
vim.keymap.set("n", "<leader>wp", toggle, { desc = "Wiki: Project Notes" })
vim.keymap.set("n", "<C-'>", toggle, { desc = "Wiki: Project Notes" })
vim.keymap.set({ "i", "x" }, "<C-'>", "<Esc>" .. toggle, { desc = "Wiki: Project Notes" })
vim.keymap.set("t", "<C-'>", "<C-\\><C-n>" .. toggle, { desc = "Wiki: Project Notes" })
