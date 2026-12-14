-- lua/neo/plugins/wiki/projects.lua
-- The projects plugin's projects as wiki pages. This is the only module
-- that asks neo.plugins.projects for anything: its items() is the list
-- (read afresh on every call, so nothing here is cached), and its find()
-- is the project a working directory belongs to.
--
-- A project's page goes by its tag and name alone,
--
--   projects/<tag>/<name>/index.md
--
-- each made a safe file name by paths.slug. No path of the project's is
-- kept, so one wiki serves machines that keep their projects in different
-- places. Two projects can't share a page: names are compared without
-- regard to case (the wiki may be opened on Windows or macOS later), the
-- first in the picker's order keeps the page, and the others are told so.

local paths = require("neo.plugins.wiki.paths")

local M = {}

local function projects()
    return require("neo.plugins.projects")
end

-- item's page: its path relative to the wiki directory, spelled as the
-- directories already there are (one made on another machine may differ
-- in case), and the key two projects sharing a page would both have.
local function locate(item)
    local tag, name = paths.slug(item.tag), paths.slug(item.name)
    local base = vim.fs.joinpath(paths.dir, paths.PROJECTS)
    tag = paths.spelled(base, tag)
    name = paths.spelled(vim.fs.joinpath(base, tag), name)
    local rel = table.concat({ paths.PROJECTS, tag, name, paths.INDEX }, "/")
    return rel, paths.fold(tag .. "/" .. name)
end

--- Every project the picker lists, as a page:
---   { tag, name, label ("tag/name"), rel, path (absolute), project (the
---     project's own path), file (true for a file entry),
---     shadowed_by (the label of the project that has this page, when
---     another one got there first) }
--- in the picker's order.
function M.pages()
    local out, taken = {}, {}
    for _, item in ipairs(projects().items()) do
        local rel, key = locate(item)
        local page = {
            tag = item.tag,
            name = item.name,
            label = item.tag .. "/" .. item.name,
            rel = rel,
            path = vim.fs.joinpath(paths.dir, rel),
            project = item.path,
            file = item.file or nil,
        }
        if taken[key] then
            page.shadowed_by = taken[key]
        else
            taken[key] = page.label
        end
        out[#out + 1] = page
    end
    return out
end

--- The page of the project at dir (a working directory), or nil when dir
--- isn't one of the picker's projects.
function M.at(dir)
    local item = projects().find(dir)
    if not item then
        return nil
    end
    for _, page in ipairs(M.pages()) do
        if page.project == item.path and page.tag == item.tag and page.name == item.name then
            return page
        end
    end
    return nil
end

--- The page of the project called label: "tag/name", or a name alone
--- when only one project has it. Returns nil and why when there isn't
--- exactly one.
function M.named(label)
    label = vim.trim(label)
    local by_name = {}
    for _, page in ipairs(M.pages()) do
        if page.label == label then
            return page
        end
        if page.name == label then
            by_name[#by_name + 1] = page
        end
    end
    if #by_name == 1 then
        return by_name[1]
    end
    if #by_name > 1 then
        local labels = {}
        for _, page in ipairs(by_name) do
            labels[#labels + 1] = page.label
        end
        return nil, ("several projects are called %s: %s"):format(label, table.concat(labels, ", "))
    end
    return nil, "no project called " .. label
end

--- Every project's label, for completion.
function M.labels()
    local out = {}
    for _, page in ipairs(M.pages()) do
        out[#out + 1] = page.label
    end
    return out
end

return M
