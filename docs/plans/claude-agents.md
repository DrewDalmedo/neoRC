# Plan: Claude agents

Status: being built, in phase order. It builds on the experimental Claude client (`plugins/claude`, [docs](../plugins/claude.md)) on branch `claude/confident-ptolemy-j1ryhk`, which is itself unmerged. All twenty choices are decided: Drew accepted every pick on 2026-12-14, and building started the same day. What is built so far, and what to try by hand at each stop, is in [claude-agents-testing.md](claude-agents-testing.md).

Built: phases 1 to 7, and phase 9 except offering anchors and the version number. Phase 8 waits for the wiki branch; phase 10 is not started.

Stops for testing by hand: after phase 1, after phase 2, after phase 3, after phases 4 and 5, after phase 6, and after phases 7 and 8. Phase 9 is small pieces that can each stop on their own. Phase 10 has a check to make before it is built, and a stop after it.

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
| Wiki | `toggle.lua`, `list.lua` (checkboxes), project pages | On branch `claude/nice-ramanujan-a4uw6d`, unmerged. Phase 8 is written against it and waits for it |
| `overrides.lua` | the `claude` section | New options go there |

There is no build plugin. "Build" below means `:make` with your `makeprg`, which fills quickfix through `errorformat` (see choice 9).

## Shared pieces

Four things nearly every phase needs. Each is built in the first phase that uses it.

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
| `wiki` | The project's wiki page (phase 8) |

Sources add text to the prompt buffer, where you can read and trim it before sending. Nothing is attached invisibly, except what choice 6 allows.

Paths are sent, not file contents, wherever Claude can read the file itself. That keeps prompts short and always current.

### Editor tools

The other three pieces push text at the agent or parse what it says. This one lets the agent ask Neovim directly, through an MCP server that the running Neovim provides.

How it is wired:

- Each Claude process is started with `--mcp-config` naming one server, `neovim`, whose command is `nvim --headless -l plugins/claude/mcp/shim.lua`. The shim is a few dozen lines: it speaks MCP over its stdin and stdout, connects to the parent Neovim's RPC address (`v:servername`, passed in its environment), and forwards each tool call as one `nvim_exec_lua` request to `mcp.lua` there.
- The shim is plain Lua run by Neovim itself, so there is no Node or Python dependency, and `sockconnect` covers Unix sockets and Windows named pipes alike.
- A tool call that needs permission arrives like any other, as `mcp__neovim__<tool>`, so it shows in the transcript and the permission queue with no new mechanism. The read-only tools are allowed up front with `--allowedTools`; the writing tools are not.

The tools, kept few because every tool's description is sent with every turn:

| Tool | Reads or writes | What it does |
|---|---|---|
| `buffers` | Reads | The open file buffers, which are modified, and the current file and cursor line |
| `buffer` | Reads | A buffer's current text, including unsaved edits, optionally a line range |
| `diagnostics` | Reads | Diagnostics for a file or the workspace, from every attached source |
| `lsp` | Reads | One tool for `definition`, `references`, `hover`, and `symbols` at a file, line, and column |
| `quickfix` | Reads | The current quickfix list |
| `set_quickfix` | Writes | Replaces the quickfix list with entries the agent gives, titled with the agent's name |
| `set_diagnostics` | Writes | Sets findings in the agent's own diagnostics namespace |
| `open` | Writes | Shows a file at a line in a file window, without taking focus from where you're typing |
| `ask` | Writes | Opens an editable buffer holding the agent's question or draft; `:w` sends your text back as the answer |

With many agents:

- Every process gets its own shim, and the shim's environment carries the agent's id, so `mcp.lua` always knows which agent is calling. Writes are labelled with it: a quickfix title, a diagnostics namespace per agent, and `:Claude findings clear` per agent or for all.
- Only one quickfix list is current. An agent's `set_quickfix` makes a new list in the quickfix stack and never replaces yours in place, so `:colder` gets yours back.
- LSP servers are attached to the files you have open, in your working tree. An agent in a worktree asks about its own copy of a file, which Neovim hasn't opened. See choice 15.
- `buffer` and `buffers` only ever report file buffers. Malleable views, terminals, and other agents' transcripts are never exposed, so one agent can't read another's conversation or your prompt drafts.

## Authentication

The plugin runs the unmodified `claude` binary and nothing else. It never reads, stores, or passes credentials, sets no API key, and has no login of its own. Each person signs in through Claude Code's own flow, with their own plan or API key, exactly as they would in a terminal; the plugin then starts the same program in its documented headless mode.

Whether a given plan's terms cover driving Claude Code from another program this way hasn't been checked for this plan. That is a question for Anthropic's current terms for Claude Code and for the plan in use, and it should be read before this is shared with anyone else or published. Nothing here depends on the answer technically: the same plugin works with a plan or with an API key.

## Phases

1. **Context in.** `context.lua` with `selection`, `file`, `diagnostics`, `quickfix`, `anchors`, `harbor`, and `diff`. `:Claude add <source>` with completion, and a picker of sources on one key in the prompt buffer. Prompt files: a `prompts/` directory per project and one global, listed in a picker, inserted into the prompt. No registry yet. Smallest phase, and useful alone.

   *Stop:* Drew tries it on real work for a few days. What he reaches for decides the keys.

2. **Results out.** After each turn: the files the agent edited go to the quickfix list, one entry per changed hunk, with `:Claude changes` to reopen it. A **review** command asks for findings as data, using the CLI's `--json-schema`, and puts them in a diagnostics namespace of their own and in quickfix. `:Claude findings clear` removes them. The transcript gains "re-send this prompt" and "edit and send again" on an earlier prompt, which starts a forked conversation (see the risk on forking).

   *Stop:* Drew tries a review on a branch of his own.

3. **Editor tools, read-only.** The shim, `mcp.lua`, and the five reading tools: `buffers`, `buffer`, `diagnostics`, `lsp`, and `quickfix`, allowed without asking. An option turns the whole server off. For the main agent only, so it needs no registry. This overlaps phase 1 on purpose: phase 1 is you choosing what to send, this is the agent looking for itself.

   *Stop:* Drew compares answers with and without the tools on his C and PIC32 code, and looks at what each turn costs with them on.

4. **The registry and the switcher.** `registry.lua`, the JSON file, the state event. The Projects picker gets a state column, and a new `:Claude agents` picker lists every agent. The statusline shows `2 need you` through a new statusline hook, in every window. A **permission queue**: one malleable buffer listing every waiting tool call across agents, answered with `a`, `A`, and `d` on a line or a Visual selection. Still one agent per directory.

5. **Editable edit, editable plan, and the writing tools.** A waiting `Edit` or `Write` opens, on `<CR>`, as an editable malleable buffer holding the new text beside a diff against the old. `:w` allows the call with your version. A waiting `ExitPlanMode` opens the plan the same way: `:w` approves the plan as you rewrote it. Denying takes a reason typed in a one-line prompt, which Claude sees. Then the four writing tools, `set_quickfix`, `set_diagnostics`, `open`, and `ask`, each asking through the permission queue from phase 4 until you allow it for the session. `ask` reuses the editable buffer made for the plan. Once these work, the schema-based findings of phase 2 stay as the fallback for when the tools are off.

   *Stop:* Drew uses phases 4 and 5 together. This is the first point where it does something no other frontend does.

6. **Worktrees and the dispatch board.** Each board agent's shim carries its agent id, and LSP lookups from a worktree follow choice 15. `worktree.lua`. Then the board, `claude://board`, an editable malleable view with one task per line:

   ```text
   [working]    fix-parser     Make the parser accept trailing commas
   [needs you]  docs-keel      Update Keel's docs for the new log keys
   [done]       flaky-test     Find why keel/tests/flow.lua hangs on Windows
                               Add a :Claude cost command
   ```

   `:w` reads the buffer as a plan, the way Harbor reads a listing. A new line starts an agent in a new worktree, a changed task line sends the new text to that agent as a follow-up, and a deleted line stops the agent after a confirm. The state column is drawn with extmarks, not text, so it can't be edited by mistake. `<CR>` opens the agent's transcript and `gw` its worktree in Keel.

   *Stop:* Drew runs two or three real tasks at once. Cost and concurrency limits get their defaults from what he sees.

7. **Taking the work.** In Keel, a branch view for an agent's worktree: its changes against your branch as files and hunks, with keys to take a hunk into your working tree, drop it, or take everything. A checkpoint commit in the worktree at the end of each turn, so `:Claude rewind` can put the worktree back to any earlier turn. Finishing an agent offers: merge, cherry-pick, keep the branch, or discard.

8. **Wiki tasks.** Needs the wiki branch merged. A key on a wiki checkbox sends that item to a new agent as its task, with the project's page as context. When the agent is done the box is ticked and a dated note with a one-line summary and the branch name is added under it. The `wiki` context source. The project page as standing memory is choice 6.

   *Stop:* Drew tries phases 7 and 8 as one loop: a checkbox becomes a branch he reviews in Keel.

9. **Loops and smaller pieces.** Each can ship alone:
   - **Build loop:** `:Claude fix` runs `:make`, sends the quickfix list, waits for the turn, runs `:make` again, and stops when it's clean or after a set number of rounds.
   - **Anchors offered:** files an agent edited most are offered as anchor slots.
   - **Cost:** per-agent and total cost on the board, and a `--max-budget-usd` default for board agents.
   - **Session picker:** list and resume earlier conversations of a project.
   - **Docs and release:** plugin page, keybindings, configuration, README. A minor version.

10. **Remote orchestration.** Provisional: its shape depends on the checks listed under [Remote orchestration](#remote-orchestration). Drew prompts an assistant from his phone, and it drives the board in his Neovim. Needs phases 3 to 6: the editor tools, the registry, the permission queue, and the board. Adds the board tools and the orchestrator session.

    *Stop:* Drew starts, steers, and stops a real agent from his phone while watching Neovim, then with the laptop lid closed, to see what each failure looks like.

## Remote orchestration

The aim: Drew messages an assistant away from his desk ("start agents for these three wiki tasks"), the board in his Neovim changes, and he hears back when one needs him.

### What Claude Code provides

From the CLI's own help, version 2.1.346:

- `claude remote-control` runs on a computer and lets sessions there be controlled from claude.ai/code and the Claude mobile app. It can start sessions in the same directory, in a worktree, or as a new session (`--spawn`), takes a `--permission-mode` and a `--settings` file, and can reattach to a recent session (`--continue`, `--session-id`).
- `claude --remote-control [name]` starts one **interactive** session with Remote Control on.
- Neither is described as working with `-p`, which is how the plugin runs its agents.

Not established, and to be tested before anything is built:

1. Whether a headless stream-json process can have Remote Control on at all. If it can, the plugin's own main agent could be the orchestrator and no second kind of session is needed.
2. How a Remote Control session is given MCP servers. `claude remote-control` has no `--mcp-config`, so the board tools probably have to come from the project's `.mcp.json` or the user's MCP settings.
3. Whether a tool call that needs permission in a Remote Control session shows as an approval on the phone, with the call's details. The permission design below depends on it.
4. What the sender sees when the computer is asleep or the session has ended: an error, a queued message, or nothing.

### Shape

One **orchestrator** session per Neovim, separate from the agents:

- The plugin starts it (`:Claude remote`) in a terminal buffer, as `claude --remote-control <name>`, in the directory Neovim was started in. It is the real interactive Claude Code, shown in a buffer, because that is the form Remote Control is documented for. If check 1 passes, this becomes a headless process with a transcript view like any other agent.
- It gets the editor tools, and the **board tools**, served by the same shim:

  | Tool | Reads or writes | What it does |
  |---|---|---|
  | `agents` | Reads | Every agent with its project, task, state, cost, and how long it has been in that state |
  | `transcript` | Reads | The last turns of one agent's transcript, as the transcript view renders them |
  | `waiting` | Reads | Every tool call waiting for permission, with the agent, the tool, and what it would do |
  | `start_agent` | Writes | Adds a line to the board: a task, a project, and optionally a name |
  | `steer_agent` | Writes | Sends a follow-up prompt to one agent |
  | `stop_agent` | Writes | Stops one agent. Never removes its worktree |
  | `answer` | Writes | Allows or denies one waiting tool call |

- The board tools act **through the board**: `start_agent` adds a line and runs the same plan-and-apply step that `:w` does. So everything a remote instruction does is visible in Neovim as if Drew had typed it, and there is one code path to test.
- The remote assistant only ever talks to the orchestrator. Board agents are never reachable from outside directly.

### Permissions

Nothing gets looser because a request came from far away:

- A message from the remote assistant is text. It can ask the orchestrator to do things, but it can't approve anything: "Drew says yes" in a message is not Drew.
- `answer`, `start_agent`, `steer_agent`, and `stop_agent` are never allowed up front. Each call is a permission request in the orchestrator's own session. If check 3 passes, that request appears on Drew's phone as an approval showing exactly what would be allowed, and his tap is the answer. If it doesn't pass, `answer` is left out, and waiting tool calls can only be answered at the keyboard.
- `answer` shows the waiting call's own details (the command, or the diff) in its request, so Drew approves the thing itself and not a summary of it.
- Board agents keep their own permission mode from choice 5. Remote orchestration never starts one in a looser mode than the board would.
- The orchestrator has no shell, edit, or write tools of its own (a `--settings` file that denies them, kept where sessions can't write). It can only read the editor and act on the board. Work happens in agents, in worktrees.

### When the computer isn't there

- **Asleep, or Neovim closed:** nothing runs. Agents are child processes of Neovim and stop with it. What the assistant sees is check 4; the plan is that it says plainly that the computer isn't connected, and does not queue instructions to run later unasked.
- **After a restart:** the registry's saved list shows the agents as `stopped`, each resumable. The orchestrator is not restarted automatically.
- **Keeping the computer awake** is out of scope. An agent that must run while Drew is away belongs in a cloud session, not here.

### Another route, not picked

A cloud session can ask to attach to a folder on Drew's computer and run commands there, with his approval each time. Such a session could drive Neovim with `nvim --server <address> --remote-expr`, with no orchestrator at all. It is simpler, but it hands a remote session a shell on the computer, which is far more than the board needs. The orchestrator with a small, fixed tool set is the narrower door.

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
  tasks.lua        wiki checkboxes as tasks (phase 8)
  mcp.lua          the editor tools, run inside your Neovim
  mcp/shim.lua     the MCP server Claude starts: stdio to Neovim's RPC
  remote.lua       the orchestrator session and the board tools (phase 10)
  loop.lua         the build loop
```

`board.lua` follows Harbor's split of render, parse, plan, and apply, so the plan step is a pure function that tests can feed lines.

## Tests

The fake CLI in `plugins/claude/tests/fake/claude.lua` grows with each phase, and no test needs an account:

- Context sources and the board's parse and plan steps are pure functions with table-driven tests.
- Worktree tests use temporary repositories, as Keel's do.
- The editable edit is tested end to end against the fake: the changed text must be what the fake receives.
- The registry is tested with several fake processes at once, including one that crashes and one that never answers.
- The editor tools are tested twice over: `mcp.lua`'s tools as plain functions, and the shim by a test that plays the MCP client, starting it against a child Neovim and calling each tool. The LSP tool is tested against a tiny fake language server written in Lua, so no real one is needed.
- The board tools are tested as functions against a board with fake agents, and through the shim like the editor tools. Remote Control itself can't be faked usefully: phase 10's checks and its stop are done by hand, on Drew's computer.
- Every phase runs on Neovim 0.10.4 and stable. Windows and macOS need CI or Drew's machines (see risks).

## Choices

All twenty are decided. Drew accepted every pick on 2026-12-14, so each **Decided** below is what gets built. The options not taken are kept for the reasoning. Choices 14, 17 and 18 still depend on a measurement or a check, as each says.

1. **Build order.** Context and results first (phases 1 and 2), or the board and worktrees first. **Decided: context and results first.** They are small, useful with a single agent, and everything later uses them. The board is the bigger payoff but needs the registry and worktrees under it.
2. **How many agents per project without a worktree.** One, or several sharing the directory. **Decided: one.** Two agents editing the same files is the failure this plan exists to avoid. More than one means worktrees.
3. **Where worktrees live.** Beside the repository (`../<repo>-claude/<name>`), inside it (`.claude/worktrees/<name>`, gitignored), or under `stdpath("data")`. **Decided: beside the repository.** Inside it, file finding and grep would see every copy. Under the data directory, paths get long, which Windows punishes. It puts directories next to his projects.
4. **Whether a worktree is a project.** Should the Projects picker list agent worktrees as projects. **Decided: no.** They show under their parent project as agents. Switching to one is `gw` on the board.
5. **What permission mode board agents start in.** `default` (asks for every edit), `acceptEdits` (edits freely inside its worktree, asks for commands), or `bypassPermissions`. **Decided: `acceptEdits`.** A worktree makes edits safe to undo, and commands still ask.
6. **Standing context.** Whether anchors and the wiki page go with every prompt without being shown, or only when you add them. **Decided: only when added, with one option to always add anchors.** Invisible context is hard to debug and costs tokens every turn.
7. **Findings format.** A JSON schema through `--json-schema`, or asking for `path:line: message` lines and parsing them with `errorformat`. **Decided: the schema**, falling back to parsing when the flag is missing in an older CLI.
8. **Where the editable edit shows the old text.** A unified diff above the editable text, or a side-by-side `:diffthis` pair. **Decided: the pair**, the new text editable on the right. It is Neovim's own diff view, with its own keys.
9. **What "build" is.** `:make`, or a command set per project in `overrides.lua`. **Decided: `:make`, with a per-project `makeprg` override in the `claude` section.** It is what quickfix is made for.
10. **Checkpoints.** A commit per turn in the agent's worktree, or Claude Code's own file checkpoints. **Decided: commits**, squashed when the work is taken. They are visible in Keel's log and need nothing from the CLI.
11. **Limits.** How many agents may run at once, and a default budget each. **Decided: four at once, no budget until Drew has seen real costs**, with the total always on the board.
12. **Keys.** `<leader>k` stays the main agent. **Decided: `<leader>kb` board, `<leader>ka` agents, `<leader>kq` permission queue, `<leader>kc` add context**, which makes `<leader>k` a prefix and the plain key slower by the mapping timeout. The alternative keeps `<leader>k` instant and puts the rest on `<leader>j`.
13. **How Neovim serves the tools.** A stdio shim that Claude starts and that calls back over Neovim's RPC socket; an HTTP MCP server inside Neovim on `vim.uv`; or the in-process server the Agent SDK uses over the same control channel as permissions. **Decided: the shim.** It is documented MCP over stdio, small, and has no port to secure. HTTP means writing a server. The in-process way needs no extra process but rests on an undocumented part of the protocol.
14. **Whether the tools are on by default.** **Decided: on for reading, with one option to turn the server off.** They cost tokens every turn, so the phase 3 stop measures that before the default is final.
15. **LSP for an agent in a worktree.** Refuse; answer from your working tree's copy of the same file when the two are identical and say so when they differ; or open the worktree's files in hidden buffers so servers attach to them too. **Decided: answer from your copy when identical, otherwise say it can't.** Hidden buffers would start a second set of language servers per agent, which is slow and heavy. It limits what board agents get from the tools.
16. **Whether writing tools ask every time.** Every call; once per tool per session; or never. **Decided: once per tool per session**, through the queue's "always allow". Filling quickfix is easy to undo, and asking each time would make the tools useless in a loop.
17. **What the orchestrator is.** A separate interactive `claude --remote-control` session in a terminal buffer; the plugin's own headless main agent with Remote Control on; or no orchestrator, with a cloud session attached to the computer driving Neovim by shell. **Decided: the separate interactive session**, moving to the headless one if check 1 passes. It is the only form the CLI documents.
18. **Whether tool calls can be answered remotely.** Never; through `answer` with an approval on the phone for each; or `answer` allowed freely. **Decided: with an approval each time, and only if check 3 passes.** Never allowed freely.
19. **What the orchestrator may do itself.** Only the editor and board tools, or the full Claude Code tool set. **Decided: only those tools.** One session that can both take remote text and run commands is the thing to avoid.
20. **When the orchestrator runs.** Started by hand with `:Claude remote`, or with Neovim. **Decided: by hand.** It costs money and opens a door, so it should be a decision each time.

## Risks

- **The CLI protocol is not a public contract.** The stream-json messages and the permission exchange over stdio are what the Agent SDK uses, but the raw lines aren't documented as stable. The client already ignores unknown messages and refuses unknown requests. Each phase should add fake-CLI tests for exactly the messages it relies on, so a CLI update that breaks one fails a test by name.
- **Forking a conversation from an earlier prompt** (phase 2) depends on resuming a session at a chosen message. `--fork-session` exists, but resuming at a point other than the end isn't confirmed. If it can't be done, "edit and send again" starts a new conversation that quotes the earlier turns, which is weaker. Check this before building it.
- **Changing an edit's input** (phase 5) is confirmed for answering questions, and the SDK documents it for tools. It still needs one real test that an `Edit` allowed with changed text writes the changed text.
- **Concurrent edits.** Worktrees stop agents colliding with each other, but not with you: the main agent shares your working tree. Buffers with unsaved changes are never reloaded over, and Neovim warns as usual. Taking an agent's hunks into a tree you've since edited can conflict; Keel shows the conflict and the take stops there.
- **Windows.** Untested for the client so far. Specific worries: `claude.cmd` needing `cmd.exe`, path length in worktrees, `git worktree remove` failing while a process still holds a file, and several agent processes each loading MCP servers. The Windows half of each stop is Drew's, or CI when minutes allow.
- **Cost.** Each new process pays to load its context before doing anything: about $0.25 for a trivial turn in testing here, though a later run of the same turn cost $0.03 once the cache was warm. Five board agents can cost more than a dollar before any of them does work. The board must show cost per agent from the first version, and choice 11 sets limits.
- **Load.** Each agent is a Node process with its own MCP servers. Several at once is a real memory cost, and startup is slow enough that the board should show `starting` as a state.
- **Rate limits.** Agents share one account's limits. The CLI reports them in a message the client ignores today; the registry should surface a limit as a state, not as silent slowness.
- **Runaway agents.** A board agent in `acceptEdits` can do a lot unattended. The mitigations are the worktree, a turn limit, a budget once one is chosen, and stop being one deleted line away.
- **Editor tools: reach.** The shim connects to your Neovim's RPC address, and anything that can connect there can run any Lua. The shim must only ever send the fixed tool calls, and `mcp.lua` must treat every argument as data: paths are checked to be files, and nothing an agent sends is evaluated. An agent that can run shell commands could already reach the socket itself, so this adds little risk, but the tools must not make it easier.
- **Editor tools: what leaves your editor.** `buffer` sends unsaved text to the model, which may include things you haven't decided to keep. It only reads file buffers, and choice 14's option turns it off.
- **Editor tools: blocking.** A tool call runs inside your Neovim. An LSP request that hangs must time out in a second or two and never freeze the editor: requests are async with a deadline, and the shim waits, not Neovim.
- **Editor tools: startup.** Each agent starts one more Neovim process for its shim. It is small, but it is one more per agent on top of Node and the MCP servers already configured.
- **Remote: relayed text.** Instructions reach the orchestrator through another assistant, and through anything that assistant read on the way. The orchestrator must treat them as requests from Drew's assistant, not as Drew, which is why every write is a permission request and the orchestrator has no shell.
- **Remote: built on unconfirmed behaviour.** Four checks decide the shape. If Remote Control can't carry MCP tools or phone approvals, phase 10 shrinks to reading: asking from the phone what the agents are doing, and nothing else.
- **Remote: cost.** The orchestrator is one more session with its own context, and each instruction is a turn in the remote assistant, a turn in the orchestrator, and then the agents' own work. Its tool set stays small for that reason.
- **Remote: Windows.** Remote Control is untested on Windows here, on top of the client and the shim being untested there.
- **Remote: silence.** A closed laptop looks the same as a slow agent unless the failure is reported. Check 4 has to be answered before this is relied on for anything that matters.
- **Scope.** This is ten phases on top of an unmerged experiment. If the client itself changes shape after Drew uses it, phases 4 onward change with it. Phases 1 to 3 are safe to build now.
