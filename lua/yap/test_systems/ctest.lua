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

local function discovery_command(ctest, directory)
  local args = { ctest, "--test-dir", directory, "--show-only=json-v1" }
  local configuration = build_configuration(directory)
  if configuration then vim.list_extend(args, { "-C", configuration }) end
  return args
end

local ignored_cmake_directories = {
  [".git"] = true, ["build"] = true, ["node_modules"] = true, ["vendor"] = true,
  [".venv"] = true, ["target"] = true, ["dist"] = true, [".cache"] = true,
  ["__pycache__"] = true, [".tox"] = true, [".pytest_cache"] = true,
}

local function has_c_test_source(directory)
  if vim.fn.isdirectory(directory) ~= 1 then return false end
  local pending = { directory }
  while #pending > 0 do
    local current = table.remove(pending)
    local ok, iterator, state, control = pcall(vim.fs.dir, current)
    if ok and iterator then
      for name, kind in iterator, state, control do
        if kind == "file" and name:match("%.c$") then
          return true
        elseif kind == "directory" and not ignored_cmake_directories[name] then
          pending[#pending + 1] = vim.fs.joinpath(current, name)
        end
      end
    end
  end
  return false
end

local function has_c_test_suite(directory)
  if vim.fn.isdirectory(directory) ~= 1 then return false end

  local function has_one_entry_point(sources)
    local main_count = 0
    for _, path in ipairs(sources) do
      for _, line in ipairs(vim.fn.readfile(path)) do
        if line:match("%f[%w_]main%s*%(") then
          main_count = main_count + 1
          break
        end
      end
    end
    return main_count == 1
  end

  local root_sources = vim.fn.globpath(directory, "*.c", false, true)
  if has_one_entry_point(root_sources) then return true end

  local ok, iterator, state, control = pcall(vim.fs.dir, directory)
  if not ok or not iterator then return false end
  for name, kind in iterator, state, control do
    if kind == "directory" then
      local suite = vim.fs.joinpath(directory, name)
      local sources = vim.fs.find(function(file) return file:match("%.c$") ~= nil end, {
        path = suite, type = "file", follow = true,
      })
      if has_one_entry_point(sources) then return true end
    end
  end
  return false
end

local function find_cmake_lists(root, configured_build)
  local found, pending = {}, { root }
  while #pending > 0 and #found < 1000 do
    local directory = table.remove(pending)
    local ok, iterator, state, control = pcall(vim.fs.dir, directory)
    if ok and iterator then
      local directories = {}
      for name, kind in iterator, state, control do
        local path = vim.fs.joinpath(directory, name)
        local relative = vim.fs.relpath(root, path)
        local in_build = configured_build and relative and (relative == configured_build
          or relative:sub(1, #configured_build + 1) == configured_build .. "/")
        if kind == "directory" and not ignored_cmake_directories[name] and not in_build then
          directories[#directories + 1] = path
        elseif kind == "file" and name == "CMakeLists.txt" then
          found[#found + 1] = path
        end
      end
      table.sort(directories)
      for index = #directories, 1, -1 do pending[#pending + 1] = directories[index] end
    end
  end
  table.sort(found)
  return found
end

function M.detect(root, config)
  local configured_build = vim.fs.relpath(root, build_directory(root))
  local cmake_lists = find_cmake_lists(root, configured_build)
  local ignored = ignored_cmake_directories
  local testing_enabled, test_registered, non_yap_test_registered, yap_managed, yap_example_managed, yap_bash_managed, yap_dynamic_suites =
    false, false, false, false, false, false, false
  local function has_non_yap_registration(content)
    local lines, index = vim.split(content, "\n", { plain = true }), 1
    while index <= #lines do
      local starts_yap_function = lines[index]:match("^%s*function%s*%(%s*yap_register_.*c_test_suite")
      local starts_yap_block = lines[index]:match("^%s*if%s*%(%s*build_testing%s*%)")
        and lines[index + 1]
        and (lines[index + 1]:find("yap_example_test_sources", 1, true)
          or lines[index + 1]:find("project_test_sources", 1, true))
      local starts_yap_source_guard = lines[index]:match("^%s*if%s*%(%s*yap_example_test_sources%s*%)")
        or lines[index]:match("^%s*if%s*%(%s*project_test_sources%s*%)")
        or lines[index]:match("^%s*if%s*%(%s*yap_test_sources%s*%)")
      if lines[index]:match("^%s*#%s*yap:%s*begin ctest sources") then
        index = index + 1
        while index <= #lines and not lines[index]:match("^%s*#%s*yap:%s*end ctest sources") do
          index = index + 1
        end
        index = index + 1
      elseif starts_yap_function then
        index = index + 1
        while index <= #lines and not lines[index]:match("^%s*endfunction%s*%(") do index = index + 1 end
        index = index + 1
      elseif starts_yap_block or starts_yap_source_guard then
        local depth = 1
        index = index + 1
        while index <= #lines and depth > 0 do
          if lines[index]:match("^%s*if%s*%(") then depth = depth + 1 end
          if lines[index]:match("^%s*endif%s*%(") then depth = depth - 1 end
          index = index + 1
        end
      else
        if lines[index]:match("^%s*add_test%s*%(")
          and not lines[index]:find("yap_bash_example", 1, true) then return true end
        index = index + 1
      end
    end
    return false
  end
  for _, path in ipairs(cmake_lists) do
    local relative = (vim.fs.relpath(root, path) or ""):gsub("\\", "/")
    local first = relative:match("^([^/]+)")
    local in_build = configured_build and (relative == configured_build
      or relative:sub(1, #configured_build + 1) == configured_build .. "/")
    if not in_build and not ignored[first] then
      local content = table.concat(vim.fn.readfile(path), "\n"):lower()
      if content:find("yap_example_test_sources", 1, true) then yap_example_managed = true end
      if content:find("# yap: begin ctest sources", 1, true) then
        yap_managed, yap_dynamic_suites = true, true
      end
      if content:find("yap_test_suite_dirs", 1, true) then
        yap_dynamic_suites, yap_managed = true, true
      end
      if content:find("yap_bash_example", 1, true) then yap_bash_managed = true end
      if content:find("project_test_sources", 1, true)
        or (relative == "tests/CMakeLists.txt" and content:find("test_sources", 1, true)) then
        yap_managed = true
      end
      if content:match("^[ \t]*include%s*%(%s*ctest%s*%)")
        or content:match("\n[ \t]*include%s*%(%s*ctest%s*%)")
        or content:match("^[ \t]*enable_testing%s*%(")
        or content:match("\n[ \t]*enable_testing%s*%(") then testing_enabled = true end
      if content:match("^[ \t]*add_test%s*%(")
        or content:match("\n[ \t]*add_test%s*%(") then
        test_registered = true
        if has_non_yap_registration(content) then non_yap_test_registered = true end
      end
    end
  end
  -- CMake's discovery helpers register tests during configuration or build,
  -- so source files may not contain a literal add_test() call.
  local discovery_helpers = {
    "gtest_discover_tests", "gtest_add_tests",
    "catch_discover_tests", "doctest_discover_tests",
  }
  for _, path in ipairs(cmake_lists) do
    local relative = (vim.fs.relpath(root, path) or ""):gsub("\\", "/")
    local first = relative:match("^([^/]+)")
    local in_build = configured_build and (relative == configured_build
      or relative:sub(1, #configured_build + 1) == configured_build .. "/")
    if not in_build and not ignored[first] then
      local content = table.concat(vim.fn.readfile(path), "\n"):lower()
      for _, helper in ipairs(discovery_helpers) do
        if content:find(helper, 1, true) then
          test_registered = true
          non_yap_test_registered = true
          break
        end
      end
    end
  end

  -- Keep the configured build tree as a fallback for tests registered by
  -- CMake helpers that do not appear as literal add_test() calls in source.
  -- Do not trust it before validating YAP-managed source files: CTest's
  -- generated manifest can outlive deleted test sources.
  local build = build_directory(root)
  local generated_files = vim.fs.find("CTestTestfile.cmake", { path = build, type = "file", follow = true })
  local build_registered = false
  for _, path in ipairs(generated_files) do
    local generated = table.concat(vim.fn.readfile(path), "\n")
    if generated:match("add_test%s*%(") then
      build_registered = true
      break
    end
  end

  -- For ordinary user projects, a generated CTest manifest is useful
  -- evidence even when add_test() comes from a CMake helper or subdirectory.
  -- YAP-managed registrations are handled below so stale generated entries
  -- cannot keep deleted sample suites visible.
  local has_yap_registration = yap_example_managed or yap_managed or yap_bash_managed
  if build_registered and not has_yap_registration then return true end
  if not testing_enabled or not (test_registered or build_registered) then return false end

  if has_yap_registration then
    local live_yap_suite = false
    if yap_example_managed then
      -- New generated projects register each test directory independently.
      -- Legacy projects still register only tests/yap_example/*.c.
      if yap_dynamic_suites then
        live_yap_suite = live_yap_suite or has_c_test_suite(vim.fs.joinpath(root, "tests"))
      else
        live_yap_suite = live_yap_suite
          or has_c_test_source(vim.fs.joinpath(root, "tests", "yap_example"))
      end
    end
    if yap_managed then
      if yap_dynamic_suites then
        live_yap_suite = live_yap_suite or has_c_test_suite(vim.fs.joinpath(root, "tests"))
      else
        -- Legacy generated CMake templates globbed sources below tests/.
        for _, directory in ipairs({ "tests", "test" }) do
          if has_c_test_source(vim.fs.joinpath(root, directory)) then
            live_yap_suite = true
            break
          end
        end
      end
    end
    if yap_bash_managed then
      live_yap_suite = live_yap_suite
        or vim.fn.filereadable(vim.fs.joinpath(root, "tests", "bash", "example.test.sh")) == 1
    end
    return live_yap_suite or non_yap_test_registered
  end

  -- Preserve user-authored CTest projects whose tests may live outside
  -- conventional test/ and tests/ directories, including registrations
  -- created by CMake's test-discovery helpers.
  return test_registered or build_registered
end
function M.enable(root)
  return require("yap.test_systems.enable").enable(root, "cmake")
end

local function has_duplicate_yap_sample_targets(root)
  local path = vim.fs.joinpath(root, "CMakeLists.txt")
  if vim.fn.filereadable(path) ~= 1 then return false end
  local content = table.concat(vim.fn.readfile(path), "\n"):lower()
  if not content:find("yap_example_test_sources", 1, true) then return false end

  local registrations = 0
  for name in content:gmatch("add_test%s*%(%s*name%s+([%w_]+)") do
    if name:match("^yap_example_tests") then registrations = registrations + 1 end
  end
  return registrations > 1
end

local function parse_discovered_names(stdout, root)
  local ok, data = pcall(vim.json.decode, stdout or "")
  if not ok or type(data) ~= "table" or type(data.tests) ~= "table" then
    return {}, "CTest returned invalid test discovery data"
  end
  local names = {}
  for _, test in ipairs(data.tests) do
    if type(test.name) == "string" then names[#names + 1] = test.name end
  end
  table.sort(names)

  -- Only collapse numbered YAP entries when the source CMake file proves
  -- that an older YAP version appended duplicate sample registrations.
  -- User-authored tests with similar names must remain independently visible.
  if root and has_duplicate_yap_sample_targets(root) then
    local has_yap_base, smallest_yap_suffix = false, nil
    local filtered = {}
    for _, name in ipairs(names) do
      if name == "yap_example_tests" then
        has_yap_base = true
        filtered[#filtered + 1] = name
      else
        local suffix = name:match("^yap_example_tests_(%d+)$")
        if suffix then
          local number = tonumber(suffix)
          if not smallest_yap_suffix or number < smallest_yap_suffix.number then
            smallest_yap_suffix = { name = name, number = number }
          end
        else
          filtered[#filtered + 1] = name
        end
      end
    end
    if not has_yap_base and smallest_yap_suffix then filtered[#filtered + 1] = smallest_yap_suffix.name end
    names = filtered
    table.sort(names)
  end

  if #names == 0 then return {}, "No CTest tests are currently registered in this project" end
  return names
end

M._parse_discovered_names = parse_discovered_names
local function ctest_tools()
  local cmake, ctest = vim.fn.exepath("cmake"), vim.fn.exepath("ctest")
  if cmake == "" then return nil, nil, "cmake is not installed or available in PATH" end
  if ctest == "" then return nil, nil, "ctest is not installed or available in PATH" end
  return cmake, ctest
end

function M.discover(root)
  local cmake, ctest, tool_error = ctest_tools()
  if tool_error then return {}, tool_error end
  local directory = build_directory(root)
  local configure = vim.system({ cmake, "-S", root, "-B", directory }, { cwd = root, text = true }):wait()
  if configure.code ~= 0 then
    return {}, vim.trim((configure.stderr or "") .. "\n" .. (configure.stdout or ""))
  end
  local result = vim.system(discovery_command(ctest, directory), {
    cwd = root, text = true,
  }):wait()
  if result.code ~= 0 then return {}, vim.trim(result.stderr or "CTest test discovery failed") end
  return parse_discovered_names(result.stdout, root)
end

function M.discover_async(root, callback)
  local cmake, ctest, tool_error = ctest_tools()
  if tool_error then return callback({}, tool_error) end
  local directory = build_directory(root)
  vim.system({ cmake, "-S", root, "-B", directory }, { cwd = root, text = true }, function(configure)
    vim.schedule(function()
      if configure.code ~= 0 then
        return callback({}, vim.trim((configure.stderr or "") .. "\n" .. (configure.stdout or "")))
      end
      vim.system(discovery_command(ctest, directory), { cwd = root, text = true }, function(result)
        vim.schedule(function()
          if result.code ~= 0 then return callback({}, vim.trim(result.stderr or "CTest test discovery failed")) end
          local names, err = parse_discovered_names(result.stdout, root)
          callback(names, err)
        end)
      end)
    end)
  end)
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
            local exact = "^" .. vim.fn.escape(selected, [=[\.^$*+?(){}|[]]=]) .. "$"
            vim.list_extend(args, { "-R", exact })
          end
          projects.run_task({ command = ctest, args = args, label = "CTest" }, root)
        end)
      end)
    end)
  end)
end

return M
