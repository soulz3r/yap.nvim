local M = {}
local projects = require("yap.projects")
local inspection = require("yap.project_inspection")
local change_plan = require("yap.change_plan")

local sample_directory = "tests/yap_example"

local function join(lines)
  return table.concat(lines, "\n") .. "\n"
end

local function read(path)
  if vim.fn.filereadable(path) ~= 1 then return nil end
  return table.concat(vim.fn.readfile(path), "\n") .. "\n"
end

local function unique_name(content, base)
  local name, index = base, 1
  while content:find(name, 1, true) do
    index = index + 1
    name = base .. "_" .. index
  end
  return name
end

local function c_sample_files()
  return {
    [sample_directory .. "/test_main.c"] = join({
      "#include <stdio.h>", "", "int test_example(void);", "",
      "int main(void)", "{",
      "  if (test_example() != 0) {",
      '    fputs("FAIL: example test\\n", stderr);',
      "    return 1;", "  }", "",
      '  puts("PASS: example test");', "  return 0;", "}",
    }),
    [sample_directory .. "/example_test.c"] = join({
      "#include <assert.h>", "", "int test_example(void)", "{",
      "  int result = 2 + 2;", "  assert(result == 4);", "  return 0;", "}",
    }),

  }
end

local function c_runner_file()
  return join({
    "#!/usr/bin/env bash", "set -euo pipefail",
    'ROOT="$(cd "$(dirname "$0")/.." && pwd)"', 'cd "$ROOT"',
    'CC="${CC:-clang}"',
    'CFLAGS="${CFLAGS:--std=c23 -g -O0 -Wall -Wextra -Wpedantic}"',
    'read -r -a CFLAGS_ARRAY <<< "$CFLAGS"', 'mkdir -p build/tests',
    '"$CC" "${CFLAGS_ARRAY[@]}" tests/yap_example/*.c -o build/tests/yap_example_tests',
    "./build/tests/yap_example_tests",
  })
end

local function bash_sample_files()
  return {
    ["tests/bash/example.test.sh"] = join({
      "#!/usr/bin/env bash", "set -euo pipefail", "",
      'actual="$(printf "%s" "YAP")"',
      '[[ "$actual" == "YAP" ]]',
      'printf "PASS: example Bash test\\n"',
    }),
    ["tests/bash/run.sh"] = join({
      "#!/usr/bin/env bash", "set -euo pipefail",
      'ROOT="$(cd "$(dirname "$0")/../.." && pwd)"',
      'cd "$ROOT"',
      "test_count=0",
      'while IFS= read -r -d "" test_file; do',
      "  test_count=$((test_count + 1))",
      '  printf "==> %s\\n" "$test_file"',
      '  bash "$test_file"',
      'done < <(find tests/bash -type f -name "*.test.sh" -print0)',
      'if (( test_count == 0 )); then',
      '  echo "No Bash test files found under tests/bash/." >&2',
      "  exit 1",
      "fi",
    }),
  }
end

local function bats_sample_files()
  return {
    ["tests/yap_example/example.bats"] = join({
      '@test "example arithmetic assertion" {',
      '  [ "$((2 + 2))" -eq 4 ]',
      "}",
    }),
  }
end

local function add_change(changes, path, content, reason)
  changes[#changes + 1] = {
    path = path,
    content = content,
    operation = "create",
    reason = reason,
    preview = content,
  }
end

local function append_change(changes, path, old, addition, reason)
  changes[#changes + 1] = {
    path = path,
    content = old .. (old:sub(-1) == "\n" and "" or "\n") .. "\n" .. addition,
    operation = "replace",
    reason = reason,
    preview = addition,
    expected_content = old,
  }
end

local function choose_make_target(content)
  local existing = {}
  for line in content:gmatch("[^" .. string.char(10) .. "]+") do
    local target = line:match("^([%w_.%-]+)%s*:")
    if target then existing[target] = true end
  end
  for _, candidate in ipairs({ "test", "check", "yap-test" }) do
    if not existing[candidate] then return candidate end
  end
end

local function add_c_native_registration(info, system, changes)
  if system == "cmake" then
    local path = vim.fs.joinpath(info.root, "CMakeLists.txt")
    local old = read(path) or ""
    local target = unique_name(old, "yap_example_tests")
    local registration_lines = {}
    if not old:lower():match("include%s*%(%s*ctest%s*%)") then
      registration_lines[#registration_lines + 1] = "include(CTest)"
    end
    vim.list_extend(registration_lines, {
      "if(BUILD_TESTING)",
      '  file(GLOB_RECURSE YAP_EXAMPLE_TEST_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/yap_example/*.c")',
      "  add_executable(" .. target .. " ${YAP_EXAMPLE_TEST_SOURCES})",
      "  add_test(NAME " .. target .. " COMMAND " .. target .. ")",
      "endif()",
    })
    append_change(changes, "CMakeLists.txt", old, join(registration_lines), "Register the sample C suite with CTest.")
  elseif system == "meson" then
    local path = vim.fs.joinpath(info.root, "meson.build")
    local old = read(path) or ""
    local variable = unique_name(old, "yap_example_tests")
    local executable_name = unique_name(old, "yap-example-tests")
    local test_name = unique_name(old, "yap-example")
    append_change(changes, "meson.build", old, join({
      "# YAP example test suite",
      variable .. " = executable('" .. executable_name .. "', files(",
      "  'tests/yap_example/test_main.c',",
      "  'tests/yap_example/example_test.c',",
      "))",
      "test('" .. test_name .. "', " .. variable .. ")",
    }), "Register the sample C suite with Meson.")
  elseif system == "make" then
    local path = vim.fs.joinpath(info.root, "Makefile")
    local old = read(path) or ""
    local target = choose_make_target(old)
    if not target then return false, "Makefile already defines test, check, and yap-test targets; YAP will not overwrite them." end
    append_change(changes, "Makefile", old, join({
      ".PHONY: " .. target,
      target .. ":",
      "\tbash tests/run.sh",
    }), "Add a collision-safe Make test target.")
  end
  return true
end

local function add_bash_meson(info, changes)
  local path = vim.fs.joinpath(info.root, "meson.build")
  local old = read(path) or ""
  if old:find("yap-bash-example", 1, true) then
    return false, "meson.build already contains YAP's Bash test registration."
  end
  local variable = unique_name(old, "yap_bash_example")
  local test_name = unique_name(old, "yap-bash-example")
  append_change(changes, "meson.build", old, join({
    "# YAP Bash example test",
    variable .. " = find_program('bash')",
    "test('" .. test_name .. "', " .. variable .. ", args: ['tests/bash/example.test.sh'])",
  }), "Register the Bash test with the existing Meson build.")
  return true
end

local function add_bash_make(info, changes)
  local path = vim.fs.joinpath(info.root, "Makefile")
  local old = read(path) or ""
  local target = choose_make_target(old)
  if not target then return false, "Makefile already defines test, check, and yap-test targets; YAP will not overwrite them." end
  append_change(changes, "Makefile", old, join({
    ".PHONY: " .. target,
    target .. ":",
    "\tbash tests/bash/run.sh",
  }), "Add a Make target that runs the Bash suite.")
  return true
end

local function add_ctest_migration(info, changes)
  local test_file = "tests/bash/example.test.sh"
  local cmake_path = "CMakeLists.txt"
  local old = read(vim.fs.joinpath(info.root, cmake_path))
  if not old then
    add_change(changes, cmake_path, join({
      "cmake_minimum_required(VERSION 3.18)",
      "project(yap_bash_tests NONE)",
      "include(CTest)",
      "if(BUILD_TESTING)",
      '  find_program(BASH_EXECUTABLE NAMES bash REQUIRED)',
      '  add_test(NAME yap_bash_example COMMAND "${BASH_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/' .. test_file .. '")',
      "endif()",
    }), "Introduce a minimal CMake/CTest harness. Existing Bash scripts remain untouched.")
  else
    if old:match("yap_bash_example") then
      return false, "CMakeLists.txt already contains YAP's Bash test registration."
    end
    local block_lines = {}
    if not old:lower():match("include%s*%(%s*ctest%s*%)") then block_lines[#block_lines + 1] = "include(CTest)" end
    vim.list_extend(block_lines, {
      "if(BUILD_TESTING)",
      '  find_program(BASH_EXECUTABLE NAMES bash REQUIRED)',
      '  add_test(NAME yap_bash_example COMMAND "${BASH_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/' .. test_file .. '")',
      "endif()",
    })
    append_change(changes, cmake_path, old, join(block_lines), "Register Bash tests with CTest. Existing CMake configuration is preserved.")
  end
  return true
end

function M.plan(root, system)
  root = projects.get_root(root)
  local info = inspection.inspect(root)
  local changes = {}
  local is_bash = inspection.has_language(info, "Bash")
  local is_c = inspection.has_language(info, "C")
  local is_cpp = inspection.has_language(info, "C++")

  if system == "bats" then
    if vim.fn.exepath("bats") == "" then return nil, "Bats is not installed. Install bats-core before enabling this option." end
    for path, content in pairs(bats_sample_files()) do add_change(changes, path, content, "Add a runnable Bats example.") end
  elseif system == "bash" then
    if not is_bash then return nil, "The Bash test harness is intended for projects containing Bash scripts." end
    for path, content in pairs(bash_sample_files()) do add_change(changes, path, content, "Add a dependency-free Bash test and runner.") end
  elseif system == "meson-bash" then
    if not is_bash or not info.has_meson then return nil, "Meson integration requires an existing meson.build file and Bash sources." end
    for path, content in pairs(bash_sample_files()) do add_change(changes, path, content, "Add a Bash test for Meson to execute.") end
    local ok, err = add_bash_meson(info, changes)
    if not ok then return nil, err end
  elseif system == "make-bash" then
    if not is_bash or not info.has_makefile then return nil, "Make integration requires an existing Makefile and Bash sources." end
    for path, content in pairs(bash_sample_files()) do add_change(changes, path, content, "Add a Bash test for Make to execute.") end
    local ok, err = add_bash_make(info, changes)
    if not ok then return nil, err end
  elseif system == "ctest-bash" then
    if not is_bash then return nil, "CTest migration is offered for Bash projects." end
    for path, content in pairs(bash_sample_files()) do add_change(changes, path, content, "Add a Bash test that CTest will execute.") end
    local ok, err = add_ctest_migration(info, changes)
    if not ok then return nil, err end
  else
    if not is_c then
      return nil, is_cpp and "The generated C test runner does not support C++-only projects yet."
        or "The C test runner requires C source files. Choose Bats or the Bash test runner for shell projects."
    end
    for path, content in pairs(c_sample_files()) do add_change(changes, path, content, "Add a runnable C example test suite.") end
    if system == "make" or system == "script" then
      add_change(changes, "tests/run.sh", c_runner_file(), "Add the standalone Clang-based C test runner.")
    end
    if system == "cmake" or system == "meson" or system == "make" then
      local ok, err = add_c_native_registration(info, system, changes)
      if ok == false then return nil, err end
    elseif system ~= "script" then
      return nil, "Unsupported test integration: " .. tostring(system)
    end
  end

  local title = "Enable " .. (system == "bats" and "Bats" or system == "bash" and "Bash" or system == "ctest-bash" and "CTest for Bash" or "C") .. " tests"
  local description = "YAP inspected this project before preparing changes. Existing files will not be overwritten."
  return change_plan.new(root, title, changes, description), info
end

function M.enable(root, system)
  local plan, info_or_error = M.plan(root, system)
  if not plan then
    vim.notify(info_or_error, vim.log.levels.ERROR, { title = "YAP Tests" })
    return false
  end
  local ok, err = change_plan.apply(plan)
  if not ok then
    vim.notify(err, vim.log.levels.ERROR, { title = "YAP Tests" })
    return false
  end
  return true
end

local function add_choice(choices, info, system, label, description, required)
  local missing = {}
  for _, tool in ipairs(required or {}) do
    if not info.tools[tool] then missing[#missing + 1] = tool end
  end
  choices[#choices + 1] = {
    system = system,
    label = label,
    description = description,
    requires = required or {},
    missing = missing,
    available = #missing == 0,
  }
end

function M.choices(build_system, info)
  local choices = {}
  if info and inspection.has_language(info, "Bash") then
    add_choice(choices, info, "bats", "Bats",
      "Add a sample Bats suite without changing build scripts.", { "bats" })
    add_choice(choices, info, "bash", "Plain Bash test runner",
      "Add dependency-free *.test.sh examples and a runner under tests/bash/.", { "bash" })
    if info.has_meson then
      add_choice(choices, info, "meson-bash", "Meson test",
        "Register the Bash test with the existing Meson build.", { "meson", "ninja", "bash" })
    end
    if info.has_makefile then
      add_choice(choices, info, "make-bash", "Make test",
        "Add a collision-safe Make target that runs the Bash suite.", { "make", "bash" })
    end
    add_choice(choices, info, "ctest-bash",
      info.has_cmake and "CTest (existing CMake project)" or "CTest (introduce CMake)",
      info.has_cmake and "Register Bash tests with the existing CMake configuration."
        or "Introduce a minimal CMake/CTest harness. Existing Bash scripts remain untouched.",
      { "cmake", "ctest", "bash" })
    if inspection.has_language(info, "C") then
      local choice = {
        system = "script", label = "Standalone C test runner",
        description = "Also compile and run C test sources; separate from Bash tests.",
        requires = { "bash", "clang" },
        missing = {},
      }
      if not info.tools.bash then choice.missing[#choice.missing + 1] = "bash" end
      if not info.tools.clang then choice.missing[#choice.missing + 1] = "clang" end
      choice.available = #choice.missing == 0
      choices[#choices + 1] = choice
    end
    return choices
  end

  if info then
    if not inspection.has_language(info, "C") then return choices end
    for _, system in ipairs(info.build_systems or {}) do
      if system == "cmake" then
        add_choice(choices, info, "cmake", "CTest",
          "Register the example suite with CMake and CTest.", { "cmake", "ctest" })
      elseif system == "meson" then
        add_choice(choices, info, "meson", "Meson test",
          "Register the example suite with Meson's native test() support.", { "meson", "ninja" })
      elseif system == "make" then
        add_choice(choices, info, "make", "Make test",
          "Add a collision-safe test target and Clang-based runner to the existing Makefile.", { "make", "bash", "clang" })
      end
    end
    local choice = {
      system = "script", label = "Standalone C runner",
      description = "Add tests/run.sh without changing build configuration",
      requires = { "bash", "clang" },
      missing = {},
    }
    if not info.tools.bash then choice.missing[#choice.missing + 1] = "bash" end
    if not info.tools.clang then choice.missing[#choice.missing + 1] = "clang" end
    choice.available = #choice.missing == 0
    choices[#choices + 1] = choice
    return choices
  end

  if build_system == "cmake" then
    choices[#choices + 1] = { system = "cmake", label = "CTest", description = "Register the example suite with CMake and CTest" }
  elseif build_system == "meson" then
    choices[#choices + 1] = { system = "meson", label = "Meson test", description = "Register the example suite with Meson's native test() support" }
  elseif build_system == "make" then
    choices[#choices + 1] = { system = "make", label = "Make test", description = "Add a collision-safe test target to the existing Makefile" }
  end
  choices[#choices + 1] = {
    system = "script", label = "Standalone C runner",
    description = "Add tests/run.sh without changing build configuration",
  }
  return choices
end

function M.prompt(root)
  root = projects.get_root(root)
  local info = inspection.inspect(root)
  local choices = M.choices(info.build_system, info)
  if #choices == 0 then
    return vim.notify("YAP could not identify a supported Bash, C, or C++ source language. No files were changed.", vim.log.levels.INFO, { title = "YAP Tests" })
  end
  local summary = "Detected: " .. (#info.languages > 0 and table.concat(info.languages, ", ") or "unknown language")
    .. " · build: " .. (info.build_system or "none")
    .. " · tests: " .. (#info.test_systems > 0 and table.concat(info.test_systems, ", ") or "none")
  vim.ui.select(choices, {
    prompt = "Enable tests · " .. summary,
    format_item = function(choice)
      local status = choice.available == false and (" [missing: " .. table.concat(choice.missing or {}, ", ") .. "]") or ""
      return choice.label .. "  |  " .. choice.description .. status
    end,
  }, function(choice)
    if not choice then return end
    if choice.available == false then
      return vim.notify("Missing requirements: " .. table.concat(choice.missing or {}, ", ") .. ". Install them, then try again.", vim.log.levels.WARN, { title = "YAP Tests" })
    end
    local plan, err = M.plan(root, choice.system)
    if not plan then return vim.notify(err, vim.log.levels.ERROR, { title = "YAP Tests" }) end
    change_plan.preview(plan, function()
      vim.notify("Test setup added. Open the project test action to discover and run it.", vim.log.levels.INFO, { title = "YAP Tests" })
    end)
  end)
end

return M
