# Plan: Claude agents

Status: a plan only. Nothing here is built. It builds on the experimental Claude client (`plugins/claude`, [docs](../plugins/claude.md)) on branch `claude/confident-ptolemy-j1ryhk`, which is itself unmerged. Twelve choices are open, each with a pick.

Stops for testing by hand: after phase 1, after phase 2, after phases 3 and 4, after phase 5, and after phases 6 and 7. Phase 8 is small pieces that can each stop on their own.

## Goal

Make working with agents faster than the Claude Code terminal and desktop apps, by using what an editor has that they don't: your open files, diagnostics, quickfix, Git view, projects, and notes. Three things matter most:

- **Editor state as context.** What you're looking at goes into a prompt with one key, not by retyping paths.
- **Results as editor data.** What an agent finds or changes lands in quickfix, diagnostics, and Keel, at the exact lines.
- **Many agents at once.** Several agents run side by side without touching each other's files, and one glance shows which of them need you.

Everything stays in the style of the config: malleable buffers you act on or edit, no third-party code, Neovim 0.10+, Windows, Linux, and macOS.

## What the existing code gives it

| Piece | What this uses | Notes |
|---|---|---|
| Claude client | `client.lua`, `session.lua`, `render.lua`, `ui.lua` | One process per session over stream-json. Permission requests already arrive as data and are answered with an input that may differ from the one asked about, which is what the editable edit needs |
| Malleable | views, `on_write`, `when_stable`, `confirm` | Every new buffer here is a malleable view. The dispatch board and the editable edit are editable ones |
| Keel | `git.run`, `git.mutate`, `patch.hunk`, `patch.lines`, the status view | Worktrees are plain `git worktree` calls through `git.mutate`. Per-hunk keep and revert reuses the patch code that staging uses |
| Projects | `projects.items()`, the picker | The agent switcher is the Projects picker with a state column |
| Picker | `picker.open`, `statusline.set_namer` and `set_slotter` | The statusline already takes a namer and a slotter from other plugins. "2 need you" is a third hook of the same kind |
| Anchor | `anchor.list()` | The slots of the working directory's project, as paths |
| Harbor | `harbor.dir(buf)`, the buffer's lines | Harbor has no marks. The lines of a Visual selection in a Harbor buffer are the files to attach |
| lc | `run.lua`'s diagnostics and quickfix code | The pattern to copy for findings: a namespace of its own, cleared per run |
| Wiki | `toggle.lua`, `list.lua` (checkboxes), project pages | On branch `claude/nice-ramanujan-a4uw6d`, unmerged. Phase 7 is written against it and waits for it |
| `overrides.lua` | the `claude` section | New options go there |

There is no build plugin. "Build" below means `:make` with your `makeprg`, which fills quickfix through `errorformat` (see choice 9).

## Shared pieces

Three things nearly every phase needs. They come first, inside phases 1 to 3.

### Agent registry

Today `plugins/claude/init.lua` keeps one session per working directory in a local table. That becomes `registry.lua`:

- An **agent** is a session plus what it is for: `{ id, name, session, dir, project, worktree, task, state }`.
- `state` is derived, never stored: `working`, `needs you` (a permission or a question is waiting), `done` (the last turn ended and its result is unread), `idle`, `failed`, `stopped`.
- `registry.list()`, `registry.get(id)`, `registry.waiting()`, and one `User ClaudeAgents` autocommand fired on any state change. The board, the picker column, and the statusline all redraw from that one event and never poll.
- The agent of a plain `:Claude` in a directory is that directory's **main** agent, so everything built so far keeps working unchanged.
- A small JSON file in `stdpath("data")/neo/claude.json` remembers each agent's name, directory, worktree, task, and Claude session id, so a restart can list them and resume one with `--resume`. Processes are never kept alive across restarts.

### Worktrees

`worktree.lua`, on Keel's `git` module:

- `worktree.create(repo, name)` runs `git worktree add -b claude/<name> <path>` from the current `HEAD`.
- `worktree.remove(agent)` runs `git worktree remove` and, if the branch is fully merged, deletes it. It refuses when the worktree has uncommitted changes, and asks through `malleable.confirm` before discarding anything.
- `worktree.list(repo)` reads `git worktree list --porcelain`, so worktrees made on another day or by hand are still seen.
- Where they live is choice 3.

A directory that isn't a Git repository can still have agents. They share the directory, and the board marks them as sharing.

### Context sources

`context.lua` is a table of named sources. Each is a function returning lines to put in a prompt, or nil when it has nothing:

| Source | What it adds |
|---|---|
| `selection` | The Visual selection with its file and line range. Exists today as `:Claude add` |
| `file` | The current file's path |
| `diagnostics` | The current buffer's diagnostics, or the whole workspace's, as `path:line: message` |
| `quickfix` | The quickfix list, the same way |
| `anchors` | The project's anchored files, as paths |
| `harbor` | The paths under a Visual selection in a Harbor buffer |
| `diff` | `git diff` of the working tree, or of the staged changes |
| `wiki` | The project's wiki page (phase 7) |

Sources add text to the prompt buffer, where you can read and trim it before sending. Nothing is attached invisibly, except what choice 6 allows.

Paths are sent, not file contents, wherever Claude can read the file itself. That keeps prompts short and always current.

## Phases

1. **Context in.** `context.lua` with `selection`, `file`, `diagnostics`, `quickfix`, `anchors`, `harbor`, and `diff`. `:Claude add <source>` with completion, and a picker of sources on one key in the prompt buffer. Prompt files: a `prompts/` directory per project and one global, listed in a picker, inserted into the prompt. No registry yet. Smallest phase, and useful alone.

   *Stop:* Drew tries it on real work for a few days. What he reaches for decides the keys.

2. **Results out.** After each turn: the files the agent edited go to the quickfix list, one entry per changed hunk, with `:Claude changes` to reopen it. A **review** command asks for findings as data, using the CLI's `--json-schema`, and puts them in a diagnostics namespace of their own and in quickfix. `:Claude findings clear` removes them. The transcript gains "re-send this prompt" and "edit and send again" on an earlier prompt, which starts a forked conversation (see the risk on forking).

   *Stop:* Drew tries a review on a branch of his own.

3. **The registry and the switcher.** `registry.lua`, the JSON file, the state event. The Projects picker gets a state column, and a new `:Claude agents` picker lists every agent. The statusline shows `2 need you` through a new statusline hook, in every window. A **permission queue**: one malleable buffer listing every waiting tool call across agents, answered with `a`, `A`, and `d` on a line or a Visual selection. Still one agent per directory.

4. **Editable edit and editable plan.** A waiting `Edit` or `Write` opens, on `<CR>`, as an editable malleable buffer holding the new text beside a diff against the old. `:w` allows the call with your version. A waiting `ExitPlanMode` opens the plan the same way: `:w` approves the plan as you rewrote it. Denying takes a reason typed in a one-line prompt, which Claude sees.

   *Stop:* Drew uses phases 3 and 4 together. This is the first point where it does something no other frontend does.

5. **Worktrees and the dispatch board.** `worktree.lua`. Then the board, `claude://board`, an editable malleable view with one task per line:

   ```text
   [working]    fix-parser     Make the parser accept trailing commas
   [needs you]  docs-keel      Update Keel's docs for the new log keys
   [done]       flaky-test     Find why keel/tests/flow.lua hangs on Windows
                               Add a :Claude cost command
   ```

   `:w` reads the buffer as a plan, the way Harbor reads a listing. A new line starts an agent in a new worktree, a changed task line sends the new text to that agent as a follow-up, and a deleted line stops the agent after a confirm. The state column is drawn with extmarks, not text, so it can't be edited by mistake. `<CR>` opens the agent's transcript and `gw` its worktree in Keel.

   *Stop:* Drew runs two or three real tasks at once. Cost and concurrency limits get their defaults from what he sees.

6. **Taking the work.** In Keel, a branch view for an agent's worktree: its changes against your branch as files and hunks, with keys to take a hunk into your working tree, drop it, or take everything. A checkpoint commit in the worktree at the end of each turn, so `:Claude rewind` can put the worktree back to any earlier turn. Finishing an agent offers: merge, cherry-pick, keep the branch, or discard.

7. **Wiki tasks.** Needs the wiki branch merged. A key on a wiki checkbox sends that item to a new agent as its task, with the project's page as context. When the agent is done the box is ticked and a dated note with a one-line summary and the branch name is added under it. The `wiki` context source. The project page as standing memory is choice 6.

   *Stop:* Drew tries phases 6 and 7 as one loop: a checkbox becomes a branch he reviews in Keel.

8. **Loops and smaller pieces.** Each can ship alone:
   - **Build loop:** `:Claude fix` runs `:make`, sends the quickfix list, waits for the turn, runs `:make` again, and stops when it's clean or after a set number of rounds.
   - **Anchors offered:** files an agent edited most are offered as anchor slots.
   - **Cost:** per-agent and total cost on the board, and a `--max-budget-usd` default for board agents.
   - **Session picker:** list and resume earlier conversations of a project.
   - **Docs and release:** plugin page, keybindings, configuration, README. A minor version.

## Modules

```text
plugins/claude/
  registry.lua     agents, their derived state, the saved list
  worktree.lua     git worktree add, list, remove
  context.lua      the context sources
  prompts.lua      prompt files and their picker
  results.lua      changed hunks and findings into quickfix and diagnostics
  queue.lua        the permission queue view
  review.lua       the editable edit and the editable plan
  board.lua        the dispatch board: render, parse, plan, apply
  tasks.lua        wiki checkboxes as tasks (phase 7)
  loop.lua         the build loop
```

`board.lua` follows Harbor's split of render, parse, plan, and apply, so the plan step is a pure function that tests can feed lines.

## Tests

The fake CLI in `plugins/claude/tests/fake/claude.lua` grows with each phase, and no test needs an account:

- Context sources and the board's parse and plan steps are pure functions with table-driven tests.
- Worktree tests use temporary repositories, as Keel's do.
- The editable edit is tested end to end against the fake: the changed text must be what the fake receives.
- The registry is tested with several fake processes at once, including one that crashes and one that never answers.
- Every phase runs on Neovim 0.10.4 and stable. Windows and macOS need CI or Drew's machines (see risks).

## Choices

Each has a pick. The ones marked **needs Drew** change what gets built first or how it feels day to day.

1. **Build order.** Context and results first (phases 1 and 2), or the board and worktrees first. **Pick: context and results first.** They are small, useful with a single agent, and everything later uses them. The board is the bigger payoff but needs the registry and worktrees under it. **Needs Drew.**
2. **How many agents per project without a worktree.** One, or several sharing the directory. **Pick: one.** Two agents editing the same files is the failure this plan exists to avoid. More than one means worktrees.
3. **Where worktrees live.** Beside the repository (`../<repo>-claude/<name>`), inside it (`.claude/worktrees/<name>`, gitignored), or under `stdpath("data")`. **Pick: beside the repository.** Inside it, file finding and grep would see every copy. Under the data directory, paths get long, which Windows punishes. **Needs Drew**, since it puts directories next to his projects.
4. **Whether a worktree is a project.** Should the Projects picker list agent worktrees as projects. **Pick: no.** They show under their parent project as agents. Switching to one is `gw` on the board.
5. **What permission mode board agents start in.** `default` (asks for every edit), `acceptEdits` (edits freely inside its worktree, asks for commands), or `bypassPermissions`. **Pick: `acceptEdits`.** A worktree makes edits safe to undo, and commands still ask. **Needs Drew.**
6. **Standing context.** Whether anchors and the wiki page go with every prompt without being shown, or only when you add them. **Pick: only when added, with one option to always add anchors.** Invisible context is hard to debug and costs tokens every turn. **Needs Drew.**
7. **Findings format.** A JSON schema through `--json-schema`, or asking for `path:line: message` lines and parsing them with `errorformat`. **Pick: the schema**, falling back to parsing when the flag is missing in an older CLI.
8. **Where the editable edit shows the old text.** A unified diff above the editable text, or a side-by-side `:diffthis` pair. **Pick: the pair**, the new text editable on the right. It is Neovim's own diff view, with its own keys. **Needs Drew.**
9. **What "build" is.** `:make`, or a command set per project in `overrides.lua`. **Pick: `:make`, with a per-project `makeprg` override in the `claude` section.** It is what quickfix is made for.
10. **Checkpoints.** A commit per turn in the agent's worktree, or Claude Code's own file checkpoints. **Pick: commits**, squashed when the work is taken. They are visible in Keel's log and need nothing from the CLI.
11. **Limits.** How many agents may run at once, and a default budget each. **Pick: four at once, no budget until Drew has seen real costs**, with the total always on the board.
12. **Keys.** `<leader>k` stays the main agent. **Pick: `<leader>kb` board, `<leader>ka` agents, `<leader>kq` permission queue, `<leader>kc` add context**, which makes `<leader>k` a prefix and the plain key slower by the mapping timeout. The alternative keeps `<leader>k` instant and puts the rest on `<leader>j`. **Needs Drew.**

## Risks

- **The CLI protocol is not a public contract.** The stream-json messages and the permission exchange over stdio are what the Agent SDK uses, but the raw lines aren't documented as stable. The client already ignores unknown messages and refuses unknown requests. Each phase should add fake-CLI tests for exactly the messages it relies on, so a CLI update that breaks one fails a test by name.
- **Forking a conversation from an earlier prompt** (phase 2) depends on resuming a session at a chosen message. `--fork-session` exists, but resuming at a point other than the end isn't confirmed. If it can't be done, "edit and send again" starts a new conversation that quotes the earlier turns, which is weaker. Check this before building it.
- **Changing an edit's input** (phase 4) is confirmed for answering questions, and the SDK documents it for tools. It still needs one real test that an `Edit` allowed with changed text writes the changed text.
- **Concurrent edits.** Worktrees stop agents colliding with each other, but not with you: the main agent shares your working tree. Buffers with unsaved changes are never reloaded over, and Neovim warns as usual. Taking an agent's hunks into a tree you've since edited can conflict; Keel shows the conflict and the take stops there.
- **Windows.** Untested for the client so far. Specific worries: `claude.cmd` needing `cmd.exe`, path length in worktrees, `git worktree remove` failing while a process still holds a file, and several agent processes each loading MCP servers. The Windows half of each stop is Drew's, or CI when minutes allow.
- **Cost.** Each new process pays to load its context before doing anything: about $0.25 for a trivial turn in testing here, though a later run of the same turn cost $0.03 once the cache was warm. Five board agents can cost more than a dollar before any of them does work. The board must show cost per agent from the first version, and choice 11 sets limits.
- **Load.** Each agent is a Node process with its own MCP servers. Several at once is a real memory cost, and startup is slow enough that the board should show `starting` as a state.
- **Rate limits.** Agents share one account's limits. The CLI reports them in a message the client ignores today; the registry should surface a limit as a state, not as silent slowness.
- **Runaway agents.** A board agent in `acceptEdits` can do a lot unattended. The mitigations are the worktree, a turn limit, a budget once one is chosen, and stop being one deleted line away.
- **Scope.** This is eight phases on top of an unmerged experiment. If the client itself changes shape after Drew uses it, phases 3 onward change with it. Phases 1 and 2 are safe to build now.
