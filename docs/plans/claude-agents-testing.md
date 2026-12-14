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

## Phase 2: results out

Built: `results.lua`, `:Claude changes`, `:Claude review`, `:Claude findings [clear]`, and `r` and `e` on an earlier prompt in the transcript. Docs: [Changes](../plugins/claude.md#changes), [Reviews](../plugins/claude.md#reviews), [Sending an earlier prompt again](../plugins/claude.md#sending-an-earlier-prompt-again).

Checked against the real CLI (2.1.346), not only the stand-in:

- An edit's result carries the changed hunks with line numbers, which is where the quickfix entries come from.
- `--json-schema` returns the findings as data. A real review of a file with two planted bugs found both, at the right lines, for under one cent on the smallest model.
- Forking works: `--resume <id> --resume-session-at <message id> --fork-session` continued a conversation from before its second prompt, and the reply knew only the first. This removes the plan's risk that forking was unconfirmed.

Try:

1. Ask Claude for an edit across two files. When the turn ends, `:cnext` should land on each changed hunk. Check `:colder` still has the list you had before.
2. On a branch of your own, `:Claude review main`. Check the diagnostics sit on the right lines, including in files you open afterwards.
3. `:Claude review` with uncommitted changes, then select lines and `:'<,'>Claude review`.
4. `:Claude findings clear`, then `:Claude findings` to reopen the list.
5. After three or four prompts, press `e` on the second, change it, and `:w`. The reply should know the first prompt and nothing later. Then press `r` on the first.

Decide: whether the changes list should open by itself, and whether a review should open quickfix (it does now) or only set diagnostics.

Differs from the plan:

- A review runs apart from the conversation, so it never sees the transcript. That keeps it cheap and its answer in one shape, but it can't be told "review what you just did" in context.
- `r` asks before it drops what came after the prompt. `e` does not ask, since nothing happens until you send.

Not checked:

- A review on a large diff: how long it takes and what it costs.
- Forking does not undo file edits made after the prompt. Rewinding files is phase 7's checkpoint.
- A fork after `:Claude continue`: the first prompt has nothing known before it, so `r` on it starts a new conversation.
