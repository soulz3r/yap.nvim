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
  if vim.fn.filereadable(build .. "/CTestTestfile.cmake") == 1 then return true end
  if vim.fn.filereadable(root .. "/CMakeLists.txt") ~= 1 then return false end

  local content = table.concat(vim.fn.readfile(root .. "/CMakeLists.txt"), "\n"):lower()
  return content:match("include%s*%(%s*ctest%s*%)") ~= nil
    or content:match("enable_testing%s*%(") ~= nil
end

function M.enable(root)
  root = projects.get_root(root)
  local path = vim.fs.joinpath(root, "CMakeLists.txt")
  if vim.fn.filereadable(path) ~= 1 then
    return vim.notify("Cannot enable CTest: CMakeLists.txt was not found.", vim.log.levels.ERROR, { title = "YAP Tests" })
  end

  local config = require("yap.project_config").load(root) or {}
  if M.detect(root, config) then
    return vim.notify("CTest is already enabled for this project.", vim.log.levels.INFO, { title = "YAP Tests" })
  end

  local lines = vim.fn.readfile(path)
  local insert_at = 0
  for index, line in ipairs(lines) do
    if line:match("^%s*project%s*%(") then
      insert_at = index
      break
    end
    if line:match("^%s*cmake_minimum_required%s*%(") then insert_at = index end
  end

  table.insert(lines, insert_at + 1, "include(CTest)")
  local permissions = vim.fn.getfperm(path)
  local temporary = path .. ".yap-tmp-" .. tostring(vim.fn.getpid())
  if vim.fn.writefile(lines, temporary) ~= 0 then
    return vim.notify("Could not write the temporary CMakeLists.txt.", vim.log.levels.ERROR, { title = "YAP Tests" })
  end
  if permissions and permissions ~= "" then pcall(vim.fn.setfperm, temporary, permissions) end

  local renamed, rename_err = vim.uv.fs_rename(temporary, path)
  if not renamed then
    vim.fn.delete(temporary)
    return vim.notify("Could not update CMakeLists.txt: " .. tostring(rename_err), vim.log.levels.ERROR, { title = "YAP Tests" })
  end

  vim.notify("CTest enabled. Add tests with add_test() or add_subdirectory(tests).", vim.log.levels.INFO, { title = "YAP Tests" })
  return true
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
