# Claude agents: what to test by hand

One section per stop in [the plan](claude-agents.md), written as each phase was pushed. Every phase passed `plugins/claude/test.lua` on Neovim 0.10.4 and 0.13.0 on Linux before its push. Nothing here has run on Windows or macOS.

Where the build differs from the plan, the section says so under "Differs from the plan".

## Phase 1: context in

Built: `context.lua`, `prompts.lua`, `:Claude add <source>`, `:Claude context`, `:Claude prompt <name>`, `<leader>K`, and `<C-a>` in the prompt and the transcript. Docs: [Context](../plugins/claude.md#context).

Try:

1. In a file with LSP errors, `:Claude add diagnostics`. Check the lines read as `path:line: severity: message` and that the paths are relative to the project.
2. Run `:make` on something that fails, then `:Claude add quickfix`.
3. Select lines, press `<leader>K`, and pick `selection`. Then from the prompt press `<C-a>` and pick `selection` again: it should add the same lines, from the window you came from.
4. In a Harbor listing, select a few lines and press `<leader>k`. It should add those paths, directories with a trailing `/`.
5. With changes in a repository, `:Claude add diff`, then stage some and `:Claude add staged`.
6. Make `.claude/prompts/review.md` in a project and `prompts/explain.md` in the config directory. Check `:Claude prompt <Tab>` completes both and the picker lists both.
7. Set `anchors = true` in the `claude` section of `overrides.lua`. The first prompt of a conversation should start with the anchored paths, and later ones should not.

Decide: whether `<leader>K` and `<C-a>` are the right keys, and which sources you never reach for.

Differs from the plan:

- A project's prompt files are in `.claude/prompts/`, not a top-level `prompts/`, so they can't collide with a directory the project already has.
- Diagnostics are two sources, `diagnostics` (the file) and `workspace` (every open file). The diff is two as well, `diff` and `staged`.
- Choice 6's option is `anchors`. The paths are put at the top of the first prompt, where the transcript shows them, and are not sent out of sight.

Not checked: `workspace` only sees files that are open in Neovim, since that is all the diagnostics API holds.
