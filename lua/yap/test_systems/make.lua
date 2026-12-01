local M = {}
local projects = require("yap.projects")

local function targets(root)
  local path = vim.fs.joinpath(root, "Makefile")
  if vim.fn.filereadable(path) ~= 1 then return {} end

  local found = {}
  for _, line in ipairs(vim.fn.readfile(path)) do
    local target = line:match("^%s*([%w_.%-]+)%s*:")
    if target and vim.tbl_contains({ "test", "check", "yap-test" }, target) then
      found[target] = true
    end
  end

  local result = {}
  for _, name in ipairs({ "test", "check", "yap-test" }) do
    if found[name] then result[#result + 1] = name end
  end
  return result
end

function M.detect(root, config)
  if config and config.build_system and config.build_system ~= "make" then return false end
  if config and config.test_system == "make" then return true end
  return #targets(root) > 0
end

function M.discover(root)
  local found = targets(root)
  if #found == 0 then return {}, "No test, check, or yap-test target was found in Makefile" end
  return found
end

function M.run(root, selected)
  local make = vim.fn.exepath("make")
  if make == "" then
    return vim.notify("make is not installed or available in PATH.", vim.log.levels.ERROR, { title = "YAP Tests" })
  end

  local available = targets(root)
  local target = selected
  if not target then
    target = vim.tbl_contains(available, "test") and "test"
      or vim.tbl_contains(available, "check") and "check"
      or available[1]
  end
  if not vim.tbl_contains(available, target) then
    return vim.notify("Selected Make test target is not available: " .. tostring(target), vim.log.levels.ERROR, { title = "YAP Tests" })
  end
  return projects.run_task({ command = make, args = { "-C", root, target }, label = "Make " .. target }, root)
end

return M
