local M = {}

local markers = {
  ".git", ".yap/project.json", "compile_commands.json", "compile_flags.txt",
  "CMakeLists.txt", "meson.build", "GNUmakefile", "makefile", "Makefile", "build.sh", "build.bat",
  "build_all.sh", "build_all.bat", "build.ninja",
}

local function normalize(path)
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.fn.has("win32") == 1 and path:lower() or path
end

local function has_marker(root)
  for _, marker in ipairs(markers) do
    local path = vim.fs.joinpath(root, marker)
    if vim.fn.isdirectory(path) == 1 or vim.fn.filereadable(path) == 1 then
      return true
    end
  end
  return false
end

function M.list(projects_dir)
  local registry = require("yap.project_registry")
  local projects = require("yap.projects")
  local found, seen = {}, {}

  local function add(path, registered)
    if type(path) ~= "string" or path == "" or vim.fn.isdirectory(path) ~= 1 then return end
    path = normalize(path)
    if seen[path] or registry.is_ignored(path) then return end
    seen[path] = true
    local metadata = registry.get(path) or {}
    found[#found + 1] = {
      root = path,
      registered = registered == true or next(metadata) ~= nil,
      build_system = projects.detect_build_system(path),
      last_opened = metadata.last_opened or metadata.updated_at or 0,
      last_executable = metadata.last_executable,
    }
  end

  for _, entry in ipairs(registry.list()) do add(entry.root, true) end

  projects_dir = projects_dir or require("yap.config").projects_dir
  if vim.fn.isdirectory(projects_dir) == 1 then
    local ok, iterator, state, control = pcall(vim.fs.dir, projects_dir)
    if ok and iterator then
      for name, kind in iterator, state, control do
        if kind == "directory" then
          local path = vim.fs.joinpath(projects_dir, name)
          if has_marker(path) then add(path, false) end
        end
      end
    end
  end

  table.sort(found, function(a, b)
    if a.last_opened ~= b.last_opened then return a.last_opened > b.last_opened end
    return a.root:lower() < b.root:lower()
  end)
  return found
end

return M
