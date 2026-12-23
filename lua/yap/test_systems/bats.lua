local M = {}
local projects = require("yap.projects")

local function test_files(root)
  local found = vim.fs.find(function(name)
    return name:match("%.bats$") ~= nil
  end, { path = root, type = "file", follow = true })

  local files = {}
  local ignored = { [".git"] = true, ["build"] = true, ["node_modules"] = true, ["vendor"] = true,
    [".venv"] = true, ["target"] = true, ["dist"] = true, [".cache"] = true }
  for _, path in ipairs(found) do
    local relative = vim.fs.relpath(root, path)
    if relative then relative = relative:gsub("\\", "/") end
    local first = relative and relative:match("^([^/]+)")
    if relative and not ignored[first] then files[#files + 1] = relative end
  end
  table.sort(files)
  return files
end

function M.detect(root)
  return #test_files(root) > 0
end

function M.discover(root)
  return test_files(root)
end

function M.run(root, selected)
  local bats = vim.fn.exepath("bats")
  if bats == "" then
    return vim.notify("Bats is not installed or available in PATH. Install bats-core to run this suite.", vim.log.levels.ERROR, { title = "YAP Tests" })
  end

  local available = test_files(root)
  local files = available
  if selected then
    if not vim.tbl_contains(available, selected) then
      return vim.notify("Selected Bats file is not part of this project: " .. selected, vim.log.levels.ERROR, { title = "YAP Tests" })
    end
    files = { selected }
  end
  if #files == 0 then
    return vim.notify("No .bats files were found in this project.", vim.log.levels.INFO, { title = "YAP Tests" })
  end
  return projects.run_task({
    command = bats,
    args = files,
    label = "Bats",
  }, root)
end

return M
