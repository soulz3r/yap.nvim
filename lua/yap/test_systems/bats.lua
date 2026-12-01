local M = {}
local projects = require("yap.projects")

local function test_files(root)
  local found = vim.fs.find(function(name)
    return name:match("%.bats$") ~= nil
  end, { path = root, type = "file" })

  local files = {}
  for _, path in ipairs(found) do
    local relative = vim.fs.relpath(root, path)
    if relative then relative = relative:gsub("\\", "/") end
    if relative and not relative:match("^%.git/") and not relative:match("^build/") then
      files[#files + 1] = relative
    end
  end
  table.sort(files)
  return files
end

function M.detect(root, config)
  if config and config.test_system == "none" then return false end
  if config and config.test_system == "bats" then return #test_files(root) > 0 end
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
