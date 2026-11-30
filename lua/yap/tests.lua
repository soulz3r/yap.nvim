local M = {}
local projects = require("yap.projects")

local function build_directory(root)
  local config = require("yap.project_config").load(root)
  return vim.fs.joinpath(root, (config and config.build_directory) or "build")
end

function M.discover(root)
  root = projects.get_root(root)
  local config = require("yap.project_config").load(root) or {}
  local directory = build_directory(root)
  if vim.fn.isdirectory(directory) ~= 1 then return {}, "configure the project before discovering tests" end

  local use_meson = config.build_system == "meson"
    or (not config.build_system and vim.fn.filereadable(root .. "/meson.build") == 1
      and vim.fn.filereadable(directory .. "/meson-private/coredata.dat") == 1)
  if use_meson then
    local meson = vim.fn.exepath("meson")
    if meson == "" then return {}, "meson is not installed or available in PATH" end
    local result = vim.system({ meson, "introspect", "--tests", directory }, { cwd = root, text = true }):wait()
    if result.code ~= 0 then return {}, vim.trim(result.stderr or "Meson test discovery failed") end
    local ok, data = pcall(vim.json.decode, result.stdout or "")
    if not ok or type(data) ~= "table" then return {}, "Meson returned invalid test discovery data" end
    local names = {}
    for _, test in ipairs(data) do
      if type(test.name) == "string" then names[#names + 1] = test.name end
    end
    table.sort(names)
    return names
  end

  local ctest = vim.fn.exepath("ctest")
  if ctest == "" then return {}, "ctest is not installed or available in PATH" end
  local result = vim.system({ ctest, "--test-dir", directory, "--show-only=json-v1" }, { cwd = root, text = true }):wait()
  if result.code ~= 0 then return {}, vim.trim(result.stderr or "CTest test discovery failed") end
  local ok, data = pcall(vim.json.decode, result.stdout or "")
  if not ok or type(data) ~= "table" or type(data.tests) ~= "table" then return {}, "CTest returned invalid test discovery data" end
  local names = {}
  for _, test in ipairs(data.tests) do if type(test.name) == "string" then names[#names + 1] = test.name end end
  table.sort(names)
  return names
end

function M.run(root, selected)
  root = projects.get_root(root)
  local config = require("yap.project_config").load(root) or {}
  local directory = build_directory(root)
  local use_meson = config.build_system == "meson"
    or (not config.build_system and vim.fn.filereadable(root .. "/meson.build") == 1
      and vim.fn.filereadable(directory .. "/meson-private/coredata.dat") == 1)
  if use_meson then
    local meson = vim.fn.exepath("meson")
    if meson == "" then return vim.notify("meson is not installed or available in PATH", vim.log.levels.ERROR) end
    local args = { "test", "-C", directory, "--print-errorlogs" }
    if selected and selected ~= "" then args[#args + 1] = selected end
    return projects.run_task({ command = meson, args = args, label = "Meson tests" }, root)
  end
  local ctest = vim.fn.exepath("ctest")
  if ctest == "" then return vim.notify("ctest is not installed or available in PATH", vim.log.levels.ERROR) end
  local args = { "--test-dir", directory, "--output-on-failure" }
  if selected and selected ~= "" then vim.list_extend(args, { "-R", selected }) end
  return projects.run_task({ command = ctest, args = args, label = "CTest" }, root)
end

function M.open(root)
  local names, err = M.discover(root)
  if #names == 0 then return vim.notify(err or "No tests were discovered", vim.log.levels.INFO) end
  vim.ui.select(names, { prompt = "CTest tests" }, function(choice) if choice then M.run(root, choice) end end)
end

function M.setup()
  vim.api.nvim_create_user_command("YapTest", function(args) M.run(nil, args.args ~= "" and args.args or nil) end, {
    nargs = "?", desc = "Run project tests (optionally filter by test name)",
  })
  vim.api.nvim_create_user_command("YapTests", function() M.open() end, { desc = "Discover and select project tests" })
end
return M
