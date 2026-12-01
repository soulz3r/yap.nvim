local M = {}
local projects = require("yap.projects")

local function build_directory(root)
  local config = require("yap.project_config").load(root)
  return vim.fs.joinpath(root, (config and config.build_directory) or "build")
end

function M.detect(root, config)
  if config and config.build_system and config.build_system ~= "cmake" then return false end
  if config and config.test_system == "ctest" then return true end

  local build = build_directory(root)
  local generated_files = vim.fs.find("CTestTestfile.cmake", { path = build, type = "file" })
  for _, path in ipairs(generated_files) do
    if table.concat(vim.fn.readfile(path), "\n"):match("add_test%s*%(") then return true end
  end
  if vim.fn.filereadable(root .. "/CMakeLists.txt") ~= 1 then return false end

  local files = vim.fs.find("CMakeLists.txt", { path = root, type = "file" })
  for _, path in ipairs(files) do
    local relative = (vim.fs.relpath(root, path) or ""):gsub("\\", "/")
    if not relative:match("^build/") and not relative:match("^%.git/") then
      local content = table.concat(vim.fn.readfile(path), "\n"):lower()
      if content:match("add_test%s*%(")
        or content:match("add_subdirectory%s*%(%s*tests%s*%)") then
        return true
      end
    end
  end
  return false
end

function M.enable(root)
  return require("yap.test_systems.enable").enable(root, "cmake")
end

function M.discover(root)
  local directory = build_directory(root)
  if vim.fn.isdirectory(directory) ~= 1 then return {}, "Configure the CMake project before discovering CTest tests" end
  local ctest = vim.fn.exepath("ctest")
  if ctest == "" then return {}, "ctest is not installed or available in PATH" end

  local result = vim.system({ ctest, "--test-dir", directory, "--show-only=json-v1" }, {
    cwd = root, text = true,
  }):wait()
  if result.code ~= 0 then return {}, vim.trim(result.stderr or "CTest test discovery failed") end

  local ok, data = pcall(vim.json.decode, result.stdout or "")
  if not ok or type(data) ~= "table" or type(data.tests) ~= "table" then
    return {}, "CTest returned invalid test discovery data"
  end

  local names = {}
  for _, test in ipairs(data.tests) do
    if type(test.name) == "string" then names[#names + 1] = test.name end
  end
  table.sort(names)
  return names
end

function M.run(root, selected)
  local ctest = vim.fn.exepath("ctest")
  if ctest == "" then return vim.notify("ctest is not installed or available in PATH", vim.log.levels.ERROR) end
  local args = { "--test-dir", build_directory(root), "--output-on-failure" }
  if selected and selected ~= "" then vim.list_extend(args, { "-R", selected }) end
  return projects.run_task({ command = ctest, args = args, label = "CTest" }, root)
end

return M
