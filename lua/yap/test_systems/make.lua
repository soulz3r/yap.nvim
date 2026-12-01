local M = {}
local projects = require("yap.projects")

local function targets(root)
  local path = require("yap.makefile").find(root)
  if not path then return {} end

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
  return #targets(root) > 0
end

function M.discover(root)
  local found = targets(root)
  if #found == 0 then return {}, "No test, check, or yap-test target was found in the project Makefile" end
  return found
end

function M.run(root, selected)
  local make = vim.fn.exepath("make")
  if make == "" then make = vim.fn.exepath("gmake") end
  if make == "" then
    return vim.notify("make is not installed or available in PATH.", vim.log.levels.ERROR, { title = "YAP Tests" })
  end

  local available = targets(root)
  if selected then
    if not vim.tbl_contains(available, selected) then
      return vim.notify("Selected Make test target is not available: " .. tostring(selected), vim.log.levels.ERROR, { title = "YAP Tests" })
    end
    return projects.run_task({ command = make, args = { "-C", root, selected }, label = "Make " .. selected }, root)
  end
  if #available == 0 then
    return vim.notify("No Make test targets are available.", vim.log.levels.INFO, { title = "YAP Tests" })
  end
  local args = { "-C", root }
  vim.list_extend(args, available)
  return projects.run_task({ command = make, args = args, label = "Make all test targets" }, root)
end

return M
