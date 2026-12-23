local M = {}
local projects = require("yap.projects")

local function files(root)
  local directory = vim.fs.joinpath(root, "tests", "bash")
  if vim.fn.isdirectory(directory) ~= 1 then return {} end
  local found = vim.fs.find(function(name) return name:match("%.test%.sh$") ~= nil end, {
    path = directory, type = "file", follow = true,
  })
  local result = {}
  for _, path in ipairs(found) do
    result[#result + 1] = vim.fs.relpath(root, path):gsub("\\", "/")
  end
  table.sort(result)
  return result
end

function M.detect(root)
  return vim.fn.filereadable(vim.fs.joinpath(root, "tests", "bash", "run.sh")) == 1
    and #files(root) > 0
end

function M.discover(root)
  local found = files(root)
  if #found == 0 then return {}, "No Bash test files (*.test.sh) were found under tests/bash/" end
  return found
end

function M.run(root, selected)
  local bash = vim.fn.exepath("bash")
  if bash == "" then
    return vim.notify("Bash is required to run this project's shell tests.", vim.log.levels.ERROR, { title = "YAP Tests" })
  end
  local available = files(root)
  if selected then
    if not vim.tbl_contains(available, selected) then
      return vim.notify("Selected Bash test is not part of this project: " .. selected, vim.log.levels.ERROR, { title = "YAP Tests" })
    end
    return projects.run_task({ command = bash, args = { selected }, label = "Bash test" }, root)
  end
  local runner = vim.fs.joinpath(root, "tests", "bash", "run.sh")
  return projects.run_task({ command = bash, args = { runner }, label = "Bash tests" }, root)
end

return M
