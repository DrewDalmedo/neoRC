# Claude agents: what to test by hand

One section per stop in [the plan](claude-agents.md), written as each phase was pushed. Every phase passed `plugins/claude/test.lua` on Neovim 0.10.4 and 0.13.0 on Linux before its push. Nothing here has run on Windows or macOS.

Where the build differs from the plan, the section says so under "Differs from the plan".

## Phase 1: context in

Built: `context.lua`, `prompts.lua`, `:Claude add <source>`, `:Claude context`, `:Claude prompt <name>`, `<leader>kc`, and `<C-a>` in the prompt and the transcript. Docs: [Context](../plugins/claude.md#context).

Try:

1. In a file with LSP errors, `:Claude add diagnostics`. Check the lines read as `path:line: severity: message` and that the paths are relative to the project.
2. Run `:make` on something that fails, then `:Claude add quickfix`.
3. Select lines, press `<leader>kc`, and pick `selection`. Then from the prompt press `<C-a>` and pick `selection` again: it should add the same lines, from the window you came from.
4. In a Harbor listing, select a few lines and press `<leader>k`. It should add those paths, directories with a trailing `/`.
5. With changes in a repository, `:Claude add diff`, then stage some and `:Claude add staged`.
6. Make `.claude/prompts/review.md` in a project and `prompts/explain.md` in the config directory. Check `:Claude prompt <Tab>` completes both and the picker lists both.
7. Set `anchors = true` in the `claude` section of `overrides.lua`. The first prompt of a conversation should start with the anchored paths, and later ones should not.

Decide: whether `<leader>kc` and `<C-a>` are the right keys, and which sources you never reach for.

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

## Phases 4 and 5: agents, the queue, and changing an edit first

Built: `registry.lua`, `queue.lua`, `review.lua`, the four writing tools in `mcp.lua`, `:Claude agents`, `:Claude queue`, `<leader>ka`, `<leader>kq`, `D` to deny with a reason, and `<CR>` on a waiting edit or plan. `<leader>K` from phase 1 became `<leader>kc`, as choice 12 decided. Docs: [Agents](../plugins/claude.md#agents), [The permission queue](../plugins/claude.md#the-permission-queue), [Changing an edit or a plan first](../plugins/claude.md#changing-an-edit-or-a-plan-first).

Checked against the real CLI (2.1.346):

- An `Edit` allowed with changed text wrote the changed text, including a line added somewhere else in the file. Claude's tool result said "The user modified your proposed changes before accepting them". This removes the plan's risk about changed edit input.
- A plan approved with different text came back to Claude as "Approved Plan (edited by user)", and its next edit followed the rewritten plan, not its own.

Try:

1. Start an agent in two projects, each on something that needs permission. Check the statusline says `2 need you` in every window, then `<leader>kq`, select both lines, and `a`.
2. `<leader>ka` while one agent works off screen. When it finishes it should read `done`, and `idle` once you've opened it.
3. Ask for an edit, press `<CR>` on it, change a line Claude didn't touch as well as one it did, and `:w`. Check the file has your version.
4. `:Claude mode plan`, ask for a plan, `<CR>` on the waiting plan, rewrite a step, `:w`. Check Claude does your step.
5. `D` on a waiting call, with a reason. Check Claude's next message responds to the reason.
6. Ask Claude to "put the places that need changing in my quickfix list" and to "ask me which name I prefer, in a buffer". Each asks permission the first time.
7. Quit Neovim, start it again, `<leader>ka`, open a `stopped` agent, and send a prompt that depends on the old conversation.

Decide: whether `<leader>k` being slower (it now waits for `'timeoutlen'`, because it is a prefix) is acceptable. The alternative from choice 12 keeps it instant and moves the rest to `<leader>j`.

Differs from the plan:

- The Projects picker shows the state after a project's name, as text (`[working]`), not as a column.
- The edit pair opens in a tab page of its own, since the transcript's window is too narrow for two files side by side.
- Denying with a reason is `D`. Plain `d` still denies at once.
- `ask` opens its buffer without taking the focus, and notifies you.

Not checked:

- The four writing tools against the real CLI. They are tested through the shim with the test playing Claude Code, including `ask` waiting for an answer, but real Claude hasn't called them here.
- How long Claude Code will wait on `ask` before it gives up on the tool call.
- Two Neovims writing the saved agent list at once. The last one to write wins for an agent they share.

## Phase 6: worktrees and the dispatch board

Built: `worktree.lua`, `board.lua`, `:Claude board`, `<leader>kb`, the `board_mode` and `max_agents` options, and the worktree handling in the editor tools (choice 15). Docs: [The dispatch board](../plugins/claude.md#the-dispatch-board).

Checked against the real CLI (2.1.346): two agents started from one board save, in two worktrees of a small repository, each given a different function to add to the same file. Both finished in `acceptEdits` without asking, each worktree had only its own function, and the repository's own checkout was unchanged. Each cost under half a cent on the smallest model.

Try:

1. In a repository, `<leader>kb`, type two or three real tasks, `:w`, read what it will do, `y`.
2. Watch the states change in front of the lines while you work elsewhere. Answer what they ask from `<leader>kq`.
3. Change one agent's task text and `:w`: it should get the new text as a follow-up, in the same conversation.
4. `gw` on a line, and look at the agent's changes in Keel. `<CR>` on a line for its transcript, then `:Claude changes` there.
5. Delete a line and `:w`. The agent stops and its worktree stays.
6. Quit and restart Neovim, then `<leader>kb`: the agents should be listed as `[stopped]`, and changing a task should pick one up.

Decide:

- Whether `acceptEdits` is the right starting mode, and whether four at once is the right limit. Both are options.
- Whether agents should each start from `HEAD` (they do) or from a branch you name.

Differs from the plan:

- Outside a Git repository the board refuses to start an agent, where the plan had agents sharing the directory. Choice 2 allows one agent per directory without a worktree, and that one is `:Claude` itself.
- Saving always asks first, for starts and follow-ups as well as stops, since each costs money or throws something away.
- The state column is inline virtual text, and new lines show `[new]` until saved.
- Nothing removes a worktree yet. That is phase 7's "finishing an agent". `worktree.remove` exists and is tested, but no command calls it.

Not checked:

- More than two real agents at once, and what your machine and your rate limits do with four.
- A repository with submodules, or one where `git worktree add` needs setup afterwards (dependencies to install, build directories).
- Windows: long worktree paths, and `git worktree` there.

## Phase 7: taking the work

Built: checkpoints, `:Claude rewind`, the take view, `:Claude finish`.

Try:

1. Start a board agent on a task that changes two or three files, and let it finish. In its worktree (`gw`), Keel's log should show one commit named `claude: <your prompt>`.
2. On the board press `gt`. The agent's work shows as files and hunks. Press `a` on one hunk: your own copy of the file changes, unstaged. Press `d` on another, then `A`: the rest arrive, the skipped one doesn't.
3. Give the agent a second prompt that changes more. From its transcript run `:Claude rewind`, pick the first checkpoint, and say `y`. The worktree's files go back; the transcript gets a note.
4. `gf` and each of the four choices, on four throwaway agents. After Merge, Keel should show one staged change. After Cherry-pick, your log has the agent's commits.
5. Make an uncommitted change of your own to a file the agent also changed, then try Merge. It should refuse, and the agent, worktree and branch should all still be there.

Decide:

- Whether taken hunks should be staged. They aren't now.
- Whether checkpoints should skip commit hooks (`--no-verify`). They do now, so a slow or failing hook can't block a turn.
- Whether rewind should also offer to rewind the conversation. It doesn't: the fork from an earlier prompt is the way to do that.

Differs from the plan:

- Agents in your own directory get no checkpoints and no rewind, since the commits would land on your branch. The plan didn't say either way.
- "Merge" is a squash merge left staged, not a merge commit.

Checked against the real CLI (2.1.346, one agent, two turns): a checkpoint per turn, rewind to the first, taking a hunk, and a squash-merge finish that left the work staged and removed the worktree and branch.

Not checked: a merge with real conflicts, beyond the refusal; cherry-pick, keep and discard against the real CLI (the stand-in only); Windows and macOS.

## Phase 9: the build loop, cost, earlier conversations

Built: `:Claude fix`, the `makeprg`, `fix_rounds` and `budget` options, the total on the board, `:Claude sessions`, `:Claude anchor`.

Try:

1. In a project where `:make` works, break the build in two places and run `:Claude fix`. It should send the errors, build again after the turn, and say the build is clean.
2. `:Claude fix 1` on something it can't fix in one round. It should stop with the rest in quickfix.
3. Set `makeprg` for one project in `overrides.lua` and check `:Claude fix` uses it there and your own `makeprg` elsewhere, and that `:set makeprg?` is unchanged afterwards.
4. `:Claude sessions` in a directory you've used Claude Code in from the terminal. Pick an old conversation and ask "what were we doing?".
5. Run two board agents and compare the board's total with the two transcripts' costs.
6. After a conversation that edited a few files, `:Claude anchor`. Pick one and check it has a slot (`:Anchor`).
7. Set `budget = 0.05`, start a board agent on something long, and see what running out looks like in its transcript.

Decide:

- A default budget, now that there are real costs to look at. None is set.
- Whether the loop should run in a board agent's worktree too. It only runs in your own directory, since `:make` builds what you have open.

Differs from the plan:

- Costs count from when Neovim started. A saved agent picked up later starts from nothing, because Claude Code reports cost per process.
- Anchors are offered when you ask (`:Claude anchor`), not on their own when a turn ends.
- No version number was bumped: this branch isn't for merging yet.

Not checked: step 7 (what the CLI prints when a budget runs out) has never been run; `:make` with a real compiler; Windows, where `:make` goes through `cmd.exe`; the conversation list's path rule on Windows and macOS (checked on Linux against Claude Code 2.1.346's real files).

## Phase 8: wiki checkboxes as tasks

Built after main (with the wiki) was merged into this branch: `:Claude task` and `<leader>kt`, the `wiki` context source.

Try:

1. Open a project's wiki page (`<C-'>`), write `- [ ] <a small real task>`, and press `<leader>kt` on it. An agent should start, named after the task's first words, and show on `:Claude board`.
2. Wait for it. The box should be ticked with a dated line under it naming the branch. `gt` on the board shows the work; `gf` finishes it.
3. Do the same from a page while your working directory is a different project. The worktree should be the page's project's.
4. Start a task, then edit the page without writing it. When the agent is done the tick should be in the buffer, unwritten.
5. `:Claude add wiki` in a project: its page should go into the prompt.

Decide:

- When the box is ticked. Now it is at the end of the agent's first good turn. The other choice is when you finish the agent (`gf`), so a tick means the work is in.
- Whether the note should be shorter. It is Claude's closing line, cut at 160 characters.

Differs from the plan:

- The key is global (`<leader>kt`), not a key the wiki sets in its pages, so the wiki plugin is untouched.
- The page goes to the agent once, with the task. It isn't standing memory (choice 6).

Checked against the real CLI (2.1.346): one checkbox on a project's page became an agent that did the task in its worktree, left the page's other item alone, and the box was ticked with a summary and the branch.

Not checked: Windows and macOS; a wiki kept outside Neovim's data directory; two tasks from the same page at once.

## After merging main

Harbor's suite has two failing checks on Neovim 0.13.0 (":e dir opens a listing" and "the plain directory buffer is gone"). They fail the same way on main alone, so they aren't from this branch, and they pass on 0.10.4. Harbor wasn't changed here.

## Windows: fixes after the first run

Drew ran everything on Windows (Claude Code 2.1.347, Git 2.56, Neovim 0.12.6) at `5473b8d`. Four things came out of it and are changed, none of them run on Windows since:

1. **Finishing an agent** failed with "Permission denied": the worktree was removed while the agent's Claude Code was still running in it. Now the process is stopped and waited for, tab pages and windows inside the worktree are moved to the repository, and the removal is tried again a few times. An empty folder left by an earlier failed finish is cleaned up when you finish again.
2. **Long paths**: the plugin's Git calls pass `core.longpaths=true`, and a worktree agent's Claude Code gets it through its environment. A failed `git worktree add` now removes the branch it made, so the same task can be tried again, and "Filename too long" comes with a hint.
3. **Test timing**: the board tests wait for the confirm window or the message, not 20 ms.
4. **Test paths**: the `makeprg` test uses real directories, the wiki tasks test compares paths in one form, and the wiki's rename test leaves a directory before renaming it. `makeprg` directories are matched without regard to case on Windows.

Retest on Windows:

1. `nvim --headless --clean -l plugins/claude/test.lua` and the wiki's `test.lua`: the seven failures should be gone.
2. Start a board agent, let it finish a turn, then `gf` with each of keep, discard and merge, with the agent idle (its process alive). Try once with `gw` open in another tab page.
3. If the empty folder from the earlier failed finish is still there with its agent on the board, `gf` on it again.
4. With `core.longpaths` unset, start an agent in the repository with the near-260-character path. It should now work; if it doesn't, check that no `claude/<name>` branch is left and that trying again gives the same message, not "branch already exists".

Not changed: Neovim started from Git Bash breaks `:make`. The plugin page says so.

Retested on Windows at `112c88c`: the four fixes pass with the real CLI, and the wiki suite passes. Three board waits still timed out, because the test's wait ran inside the child Neovim, nested in the `:w` that was waiting on Git, so the confirm couldn't open. The wait now polls from the test process (Drew's fix, verified on Windows from PowerShell).
