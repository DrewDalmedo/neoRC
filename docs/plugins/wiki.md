# Wiki

Notes in plain markdown files, with a page for every project and an index that lists them.

Links are ordinary markdown, `[text](page.md)`, so the pages read and render anywhere. Nothing is stored beside them.

## Keys

| Key | Mode | Action |
|---|---|---|
| `<C-'>` | Normal, Insert, Visual, Terminal | Toggle between where you are and the current project's notes |
| `<leader>wp` | Normal | The same toggle |
| `<leader>ww` | Normal | Open the index |
| `<leader>wf` | Normal | Find a page by name |
| `<leader>wg` | Normal | Search the text of every page |

## Commands

| Command | Action |
|---|---|
| `:Wiki` | Open the index |
| `:Wiki index` | Open the index |
| `:Wiki project` | Toggle between where you are and the current project's notes |
| `:Wiki project {name}` | Open the named project's notes. `<Tab>` completes `tag/name` |
| `:Wiki projects` | Refresh the project list in the index, or insert one at the cursor |
| `:Wiki pages` | Find a page by name |
| `:Wiki grep` | Search the text of every page |
| `:Wiki rename [new]` | Rename the current page and update the links to it |
| `:Wiki export [html\|pdf] [all] [open]` | Export the current page, or every page, as a web page or a PDF |
| `:Wiki dir` | Print where the wiki is |
| `:Wiki check` | Report how the wiki sees the current buffer |

## Project notes

Each project in the [Projects](projects.md) picker has a notes page. The project is the one the current window's working directory belongs to.

`<C-'>` opens that page from anywhere, including Insert and Terminal mode. Pressed again on a wiki page, it saves the page and returns to the buffer and cursor position you left. Each window remembers its own place.

A new page starts with the project's name as its heading. No file is created until you write something.

Outside a project, the toggle opens the index instead.

Some terminals can't send `<C-'>`. `<leader>wp` does the same from Normal mode.

A page is stored by the project's tag and name, not its path:

```text
projects/<tag>/<name>/index.md
```

So the same wiki works on several machines that keep their projects in different places. Each project has a directory of its own, and pages you link from its notes are created beside them.

## The index

`index.md` is the front page, and it's yours to write. It's created the first time you open it.

Between two comment lines, the wiki keeps a list of every project, grouped by tag, each linked to its notes:

```markdown
## Projects

<!-- wiki:projects -->
- Projects
  - [neo](projects/Projects/neo/index.md)
  - [website](projects/Projects/website/index.md)
<!-- /wiki:projects -->
```

Everything outside the two comment lines is left exactly as you wrote it. Text you add between them is replaced.

The list holds every project in the picker and every project that already has notes in the wiki, so notes for a project this machine doesn't track stay listed. It's refreshed when the index is opened and when it's saved.

If you delete the comment lines, the list stops being generated. `:Wiki projects` inserts it again at the cursor.

## Keys in a page

These apply to markdown files inside the wiki. Other markdown files are unaffected.

| Key | Mode | Action |
|---|---|---|
| `<CR>` | Normal | Follow the link under the cursor. On a word that isn't a link, make it one |
| `<CR>` | Visual | Make the selection a link |
| `<BS>` | Normal | Go back to the page you came from |
| `<Tab>`, `<S-Tab>` | Normal | Next link, previous link |
| `<C-Space>` | Normal, Visual | Toggle the checkbox on the line, or on every selected line |

## Links

| Target | Opens |
|---|---|
| `page.md`, `sub/page.md`, `../page.md` | A page relative to the current page's directory |
| `/page.md` | A page relative to the wiki directory |
| `page` | `page.md`, unless a file named `page` exists |
| `sub/` | `sub/index.md` |
| `page.md#heading`, `#heading` | That heading, matched the way GitHub derives anchors |
| `https://...` | The URL, in your browser |

Following a link to a page that doesn't exist opens it as a new buffer. The file and its directories are created when you first save it.

Write a space in a target as `%20`, or wrap the target in angle brackets: `[text](<my page.md>)`. Links the wiki writes use `%20`.

## Checkboxes

`<C-Space>` works on list items:

| Before | After |
|---|---|
| `- item` | `- [ ] item` |
| `- [ ] item` | `- [x] item` |
| `- [x] item` | `- [ ] item` |

In Visual mode, if none of the selected items has a box, each gets an empty one. Otherwise they all end up checked, or all unchecked if every one was checked already. Lines that aren't list items are left alone.

## Renaming and moving

`:Wiki rename new-name` renames the current page and updates every link to it in the other pages, along with its own relative links. Without a name, it asks for one. The name is relative to the page's directory, or to the wiki directory if it starts with `/`, so it can also move the page. `.md` is added if you leave it out.

The index can't be renamed.

To rename or move a directory of pages, use [Harbor](harbor.md). After a Harbor save, links follow anything that moved inside the wiki.

When you rename a project's directory in Harbor, its notes move to the new name too. If the new name already has notes, both are left where they are and the wiki says so. This covers projects that are subdirectories of a tracked directory, not ones tracked with `single = true`.

Open pages with unsaved changes get the new links in the buffer, and are saved with your next `:w`.

Files moved outside Neovim aren't followed.

## Exporting

`:Wiki export` turns pages into web pages or PDFs. It needs [pandoc](https://pandoc.org) on your `PATH`.

| Command | Result |
|---|---|
| `:Wiki export` | The current page as a web page |
| `:Wiki export pdf` | The current page as a PDF |
| `:Wiki export all` | Every page as a web page |
| `:Wiki export all pdf` | Every page in one PDF, `wiki.pdf` |

Add `open` to open the result when it's done. The words can go in any order, and `<Tab>` completes them.

Results go to a `wiki-export` directory beside the wiki, laid out the same way, so `sub/page.md` becomes `sub/page.html`. To put them somewhere else, set `export_dir` in the `wiki` section of [`overrides.lua`](../configuration.md#wiki).

Links between pages lead to the exported pages. A web page includes its images, so it works on its own.

The PDF of every page is a single document. It starts with a title page and a table of contents, and each page begins on a new page. Links between pages jump within the document.

The pages are ordered as a tree built from their links:

- The index comes first.
- Each page the index links to follows, in the order the index links to them. Right after each one come the pages it links to, and so on down.
- A page linked from several places appears once, at the place closest to the index.
- Pages that nothing links to come last, under an "Unlinked pages" heading.

The table of contents shows the tree. To do that, a page's headings move down a level under the index and two levels below that.

A line break in a page is a line break in the export, so lines of links stay one under the other. A paragraph you wrapped by hand breaks at the same places.

A page open in a buffer is exported as the buffer has it, saved or not. pandoc runs in the background, and the wiki tells you when it's done.

Exporting never deletes anything. If you rename a page, its old export stays until you remove it.

### How PDFs look

PDFs use a template that ships with the wiki. Each page has its place in the wiki and the export date at the top and a page number at the bottom. Links are blue, code sits on a grey background, and task lists have drawn checkboxes.

There are two templates, made to look alike: `plugins/wiki/templates/wiki.typ` for Typst and `wiki.tex` for the LaTeX engines. The LaTeX one uses the Libertinus and DejaVu Sans Mono fonts when they're installed, and LaTeX's defaults otherwise.

To use a [pandoc template](https://pandoc.org/MANUAL.html#templates) of your own, set `pdf_template` in `overrides.lua`. It has to suit the engine in use. Copying one of the two is the easiest start. A template can use these variables:

| Variable | Value |
|---|---|
| `wiki-header` | The page's place in the wiki, such as `Wiki: neo/index.md`. For the PDF of every page, the index's title |
| `wiki-date` | The export date |
| `wiki-title` | The index's title. Only set for the PDF of every page |
| `wiki-subtitle` | The number of pages. Only set for the PDF of every page |

### PDF engines

pandoc needs a second program to make a PDF. The wiki uses the first of these it finds:

1. [Typst](https://typst.app), which needs pandoc 3.1.2 or later
2. `xelatex`, `lualatex`, `pdflatex`, or `tectonic`

To choose one yourself, set `pdf_engine` in `overrides.lua` to any engine pandoc supports:

```lua
return {
    wiki = {
        export_dir = "Documents/wiki",
        pdf_engine = "xelatex",
        pdf_template = "Documents/wiki/my-template.tex",
    },
}
```

## Statusline

A wiki page shows its place in the wiki instead of its path:

```text
Wiki: neo/index.md
```

That's a page of the project `neo`. Pages outside `projects/` show their path within the wiki, such as `Wiki: index.md`.

## Where the wiki is stored

By default the wiki is in Neovim's data directory:

| Platform | Location |
|---|---|
| Linux, macOS | `~/.local/share/nvim/neo/wiki` |
| Windows | `%LOCALAPPDATA%\nvim-data\neo\wiki` |

`:Wiki dir` prints the path in use.

> [!WARNING]
> Back this directory up. It's outside the repository and usually outside anything you sync, and deleting Neovim's data directory to reset Neovim deletes your notes with it.

To keep the wiki somewhere else, such as a synced folder, set `dir` in the `wiki` section of [`overrides.lua`](../configuration.md#wiki):

```lua
return {
    wiki = {
        dir = "Notes/wiki",
    },
}
```

Changing `dir` doesn't move existing pages. Move the directory yourself.

To use [Keel](keel.md) on the wiki, make its directory a Git repository and track it as a project:

```lua
projects = {
    dirs = {
        { "Notes/wiki", single = true, name = "Wiki" },
    },
},
```

## Troubleshooting

If the keys, the statusline, or the toggle don't treat a file as a wiki page, open it and run `:Wiki check`. It prints the wiki directory, the buffer's name, both as real paths, whether the buffer counts as a page, and what the statusline shows for it.

- **`:Wiki export` says it needs pandoc:** install [pandoc](https://pandoc.org) and make sure it's on the `PATH` Neovim sees.
- **`:Wiki export pdf` fails with a Typst error:** your pandoc is likely too old for your Typst. Update pandoc, or set `pdf_engine` to a LaTeX engine.
- **`<C-'>` does nothing:** your terminal doesn't send that key. Use `<leader>wp`.
- **`<C-Space>` does nothing:** the terminal or the system input method has taken the key.
- **A project is missing from the index:** two projects whose tag and name differ only in case, or only in characters a file name can't hold, share one page. The first keeps it, and the wiki names both when it refreshes the list.
