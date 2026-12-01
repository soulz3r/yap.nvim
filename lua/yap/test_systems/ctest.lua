local M = {}
local projects = require("yap.projects")

local function build_directory(root)
  local config = require("yap.project_config").load(root)
  return vim.fs.joinpath(root, (config and config.build_directory) or "build")
end

local function build_configuration(directory)
  local cache = vim.fs.joinpath(directory, "CMakeCache.txt")
  if vim.fn.filereadable(cache) == 1 then
    for _, line in ipairs(vim.fn.readfile(cache)) do
      local configurations = line:match("^CMAKE_CONFIGURATION_TYPES:[^=]*=(.*)$")
      if configurations and configurations ~= "" then return configurations:match("([^;]+)") end
      local build_type = line:match("^CMAKE_BUILD_TYPE:[^=]*=(.*)$")
      if build_type and build_type ~= "" then return build_type end
    end
  end
  -- Multi-config generators on Windows need an explicit configuration even
  -- when the cache has not recorded one yet.
  return vim.fn.has("win32") == 1 and "Debug" or nil
end

function M.detect(root, config)
  local build = build_directory(root)
  local generated_files = vim.fs.find("CTestTestfile.cmake", { path = build, type = "file" })
  for _, path in ipairs(generated_files) do
    local generated = table.concat(vim.fn.readfile(path), "\n")
    if generated:match("add_test%s*%(") then return true end
  end
  if vim.fn.filereadable(root .. "/CMakeLists.txt") ~= 1 then return false end

  local files = vim.fs.find("CMakeLists.txt", { path = root, type = "file" })
  local testing_enabled, test_registered = false, false
  for _, path in ipairs(files) do
    local relative = (vim.fs.relpath(root, path) or ""):gsub("\\", "/")
    if not relative:match("^build/") and not relative:match("^%.git/") then
      local content = table.concat(vim.fn.readfile(path), "\n"):lower()
      if content:match("^[ \t]*include%s*%(%s*ctest%s*%)")
        or content:match("\n[ \t]*include%s*%(%s*ctest%s*%)")
        or content:match("^[ \t]*enable_testing%s*%(")
        or content:match("\n[ \t]*enable_testing%s*%(") then
        testing_enabled = true
      end
      if content:match("^[ \t]*add_test%s*%(")
        or content:match("\n[ \t]*add_test%s*%(") then
        test_registered = true
      end
    end
  end
  return testing_enabled and test_registered
end

function M.enable(root)
  return require("yap.test_systems.enable").enable(root, "cmake")
end

function M.discover(root)
  local directory = build_directory(root)
  local ctest = vim.fn.exepath("ctest")
  if ctest == "" then return {}, "ctest is not installed or available in PATH" end
  if vim.fn.isdirectory(directory) ~= 1
    or vim.fn.filereadable(directory .. "/CTestTestfile.cmake") ~= 1 then
    return { "All tests" }
  end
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
  if #names == 0 then return { "All tests" } end
  return names
end

function M.run(root, selected)
  local ctest = vim.fn.exepath("ctest")
  if ctest == "" then return vim.notify("ctest is not installed or available in PATH", vim.log.levels.ERROR) end

  local cmake = vim.fn.exepath("cmake")
  if cmake == "" then
    return vim.notify("cmake is required to configure and build this CTest suite.", vim.log.levels.ERROR, { title = "YAP Tests" })
  end
  local directory = build_directory(root)
  local function fail(stage, result)
    local detail = vim.trim((result.stderr or "") .. "\n" .. (result.stdout or ""))
    vim.notify(stage .. " failed.\n" .. detail, vim.log.levels.ERROR, { title = "YAP Tests" })
  end
  vim.system({ cmake, "-S", root, "-B", directory }, { cwd = root, text = true }, function(configure)
    vim.schedule(function()
      if configure.code ~= 0 then return fail("CMake configuration", configure) end
      local configuration = build_configuration(directory)
      local build_args = { "--build", directory }
      if configuration then vim.list_extend(build_args, { "--config", configuration }) end
      vim.system(vim.list_extend({ cmake }, build_args), { cwd = root, text = true }, function(build)
        vim.schedule(function()
          if build.code ~= 0 then return fail("CMake build", build) end
          local args = { "--test-dir", directory, "--output-on-failure" }
          if configuration then vim.list_extend(args, { "-C", configuration }) end
          if selected and selected ~= "" and selected ~= "All tests" then
            vim.list_extend(args, { "-R", selected })
          end
          projects.run_task({ command = ctest, args = args, label = "CTest" }, root)
        end)
      end)
    end)
  end)
end

return M
