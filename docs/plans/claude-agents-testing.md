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

## Phase 3: editor tools, read-only

Built: `mcp.lua` (the five reading tools), `mcp/shim.lua` (the MCP server Claude starts), the `tools` option. Docs: [Editor tools](../plugins/claude.md#editor-tools).

Checked against the real CLI (2.1.346):

- Claude Code connected to the `neovim` server, called `buffers` and `buffer` without asking, and answered with a line that existed only as an unsaved edit in the buffer.
- Cost, on the smallest model, for the prompt "Reply with only the word: hi", first turn of a new conversation:

  | | Tokens in the request | Cost |
  |---|---|---|
  | Tools on | 30,861 | $0.0032 |
  | Tools off | 30,807 | $0.0028 |

  So the five tools added about 50 tokens a turn here. That is small because this CLI version sends only the names of MCP tools up front and looks up a tool's description when it wants one (the transcript showed a `ToolSearch` call before the first `Neovim` call). On a CLI or setting without that, expect roughly 450 tokens a turn, the size of the five descriptions.
- The second turn of each run cost more than the first with tools on or off alike, so the run-to-run difference in cost is larger than the tools' share. The token counts are the number to trust.

Try, on your C and PIC32 code:

1. With a file open that has a compiler error, ask "fix the error I'm looking at". Check the transcript shows `Neovim buffers` or `Neovim diagnostics` rather than Claude asking you which file.
2. Put the cursor on a function and ask "what calls this?". Check it uses `Neovim lsp` with `references`, and compare the answer with and without `tools = false`.
3. Make an unsaved edit, then ask about that file. Claude should see the edit.
4. Watch the cost line under each turn with `tools` on and off for the same prompt.

Decide: whether the tools stay on by default (choice 14 said on, pending this measurement, and the measurement supports it).

Differs from the plan: nothing in shape. The shim's environment variables are `NEO_CLAUDE_SERVER` and `NEO_CLAUDE_AGENT`.

Not checked:

- A real language server. The `lsp` tool is tested against a small stand-in server, so clangd's answers on your code are the real test. A server that answers slowly holds your Neovim for up to three seconds per call.
- Windows: the shim connects to a named pipe there, which is the same call but has never run.
- Whether Claude chooses these tools unprompted on real work, or needs a nudge in `CLAUDE.md`.
