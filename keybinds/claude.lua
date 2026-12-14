vim.keymap.set("n", "<leader>k", "<cmd>Claude<cr>", { desc = "Claude: Open or Close" })
-- (":" from Visual mode, so the command gets the selection as its range)
vim.keymap.set("x", "<leader>k", ":Claude add<cr>", { desc = "Claude: Add the Selection to the Prompt" })
