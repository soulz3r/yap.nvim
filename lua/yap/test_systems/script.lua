local M = {}
local projects = require("yap.projects")

local function files(root)
  local found = vim.fs.find(function(name)
    return name:match("%.c$") ~= nil
  end, { path = vim.fs.joinpath(root, "tests"), type = "file", follow = true })
  local result = {}
  for _, path in ipairs(found) do
    result[#result + 1] = vim.fs.relpath(root, path):gsub("\\", "/")
  end
  table.sort(result)
  return result
end

function M.detect(root, config)
  return vim.fn.filereadable(vim.fs.joinpath(root, "tests", "run.sh")) == 1 and #files(root) > 0
end

function M.discover(root)
  if #files(root) == 0 then return {}, "No C test sources were found under tests/" end
  -- The generated runner is one suite; individual C tests are registered by its entry point.
  return {}
end

function M.run(root, selected)
  if selected and selected ~= "" and selected ~= "All tests" then
    return vim.notify("The generated C runner executes its complete test suite. Run :YapTest without a filter.",
      vim.log.levels.INFO, { title = "YAP Tests" })
  end
  local bash = vim.fn.exepath("bash")
  if bash == "" then
    return vim.notify("bash is required to run this project's C tests.", vim.log.levels.ERROR, { title = "YAP Tests" })
  end
  local runner = vim.fs.joinpath(root, "tests", "run.sh")
  if vim.fn.filereadable(runner) ~= 1 then
    return vim.notify("tests/run.sh is missing. Regenerate the test runner or restore the file.", vim.log.levels.ERROR, { title = "YAP Tests" })
  end
  return projects.run_task({ command = bash, args = { runner }, label = "C tests" }, root)
end

return M
