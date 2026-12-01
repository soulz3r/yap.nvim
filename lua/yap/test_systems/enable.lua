local M = {}
local projects = require("yap.projects")

local sample_directory = "tests/yap_example"

local function exists(path)
  return vim.fn.filereadable(path) == 1 or vim.fn.isdirectory(path) == 1
end

local function sample_files()
  return {
    [sample_directory .. "/test_main.c"] = table.concat({
      "#include <stdio.h>",
      "",
      "int test_example(void);",
      "",
      "int main(void)",
      "{",
      "  if (test_example() != 0) {",
      '    fputs("FAIL: example test\\n", stderr);',
      "    return 1;",
      "  }",
      "",
      '  puts("PASS: example test");',
      "  return 0;",
      "}",
      "",
    }, "\n"),
    [sample_directory .. "/example_test.c"] = table.concat({
      "#include <assert.h>",
      "",
      "int test_example(void)",
      "{",
      "  int result = 2 + 2;",
      "  assert(result == 4);",
      "  return 0;",
      "}",
      "",
    }, "\n"),
    ["tests/run.sh"] = table.concat({
      "#!/usr/bin/env bash",
      "set -euo pipefail",
      'ROOT="$(cd "$(dirname "$0")/.." && pwd)"',
      'cd "$ROOT"',
      'CC="${CC:-clang}"',
      'CFLAGS="${CFLAGS:--std=c23 -g -O0 -Wall -Wextra -Wpedantic}"',
      "read -r -a CFLAGS_ARRAY <<< \"$CFLAGS\"",
      'mkdir -p build/tests',
      '"$CC" "${CFLAGS_ARRAY[@]}" tests/yap_example/*.c -o build/tests/yap_example_tests',
      "./build/tests/yap_example_tests",
      "",
    }, "\n"),
  }
end

local function append_file(path, additions)
  local lines = vim.fn.filereadable(path) == 1 and vim.fn.readfile(path) or {}
  if #lines > 0 and lines[#lines] ~= "" then lines[#lines + 1] = "" end
  vim.list_extend(lines, additions)
  local temporary = path .. ".yap-tmp-" .. tostring(vim.fn.getpid())
  if vim.fn.writefile(lines, temporary) ~= 0 then
    return false, "Could not write temporary file: " .. temporary
  end
  local permissions = vim.fn.getfperm(path)
  if permissions and permissions ~= "" then pcall(vim.fn.setfperm, temporary, permissions) end
  local renamed, err = vim.uv.fs_rename(temporary, path)
  if not renamed then
    vim.fn.delete(temporary)
    return false, "Could not update " .. path .. ": " .. tostring(err)
  end
  return true
end

local function write_sample(root)
  local files = sample_files()
  for relative in pairs(files) do
    if exists(vim.fs.joinpath(root, relative)) then
      return false, "Refusing to overwrite existing file: " .. relative
    end
  end

  local written = {}
  for relative, content in pairs(files) do
    local path = vim.fs.joinpath(root, relative)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local lines = vim.split(content, "\n", { plain = true })
    if lines[#lines] == "" then table.remove(lines) end
    if vim.fn.writefile(lines, path) ~= 0 then
      for _, created in ipairs(written) do vim.fn.delete(created) end
      return false, "Could not create " .. relative
    end
    written[#written + 1] = path
  end
  return true
end

local function enable_cmake(root)
  local path = vim.fs.joinpath(root, "CMakeLists.txt")
  local content = table.concat(vim.fn.readfile(path), "\n")
  local additions = {}
  if not content:lower():match("include%s*%(%s*ctest%s*%)") then
    additions[#additions + 1] = "include(CTest)"
  end
  vim.list_extend(additions, {
    "",
    "if(BUILD_TESTING)",
    '  file(GLOB_RECURSE YAP_EXAMPLE_TEST_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/yap_example/*.c")',
    "  add_executable(yap_example_tests ${YAP_EXAMPLE_TEST_SOURCES})",
    "  add_test(NAME yap_example_tests COMMAND yap_example_tests)",
    "endif()",
  })
  return append_file(path, additions)
end

local function enable_meson(root)
  return append_file(vim.fs.joinpath(root, "meson.build"), {
    "",
    "# YAP example test suite",
    "yap_example_tests = executable('yap-example-tests', files(",
    "  'tests/yap_example/test_main.c',",
    "  'tests/yap_example/example_test.c',",
    "))",
    "test('yap-example', yap_example_tests)",
  })
end

local function enable_make(root)
  local path = vim.fs.joinpath(root, "Makefile")
  local target = "test"
  return append_file(path, {
    ".PHONY: " .. target,
    target .. ":",
    "\tbash tests/run.sh",
  })
end

function M.enable(root, system)
  root = projects.get_root(root)
  system = system or projects.detect_build_system(root)
  if system == "cmake" then
    local ok, err = write_sample(root)
    if not ok then
      vim.notify(err, vim.log.levels.ERROR, { title = "YAP Tests" })
      return false
    end
    ok, err = enable_cmake(root)
    if not ok then
      for relative in pairs(sample_files()) do vim.fn.delete(vim.fs.joinpath(root, relative)) end
      vim.notify(err, vim.log.levels.ERROR, { title = "YAP Tests" })
      return false
    end
  elseif system == "meson" then
    local ok, err = write_sample(root)
    if not ok then
      vim.notify(err, vim.log.levels.ERROR, { title = "YAP Tests" })
      return false
    end
    ok, err = enable_meson(root)
    if not ok then
      for relative in pairs(sample_files()) do vim.fn.delete(vim.fs.joinpath(root, relative)) end
      vim.notify(err, vim.log.levels.ERROR, { title = "YAP Tests" })
      return false
    end
  elseif system == "make" then
    local ok, err = write_sample(root)
    if not ok then
      vim.notify(err, vim.log.levels.ERROR, { title = "YAP Tests" })
      return false
    end
    ok, err = enable_make(root)
    if not ok then
      for relative in pairs(sample_files()) do vim.fn.delete(vim.fs.joinpath(root, relative)) end
      vim.notify(err, vim.log.levels.ERROR, { title = "YAP Tests" })
      return false
    end
  else
    local ok, err = write_sample(root)
    if not ok then
      vim.notify(err, vim.log.levels.ERROR, { title = "YAP Tests" })
      return false
    end
  end

  local command_hint = system == "make" and " or make test"
    or (system == "shell" or system == "script" or system == nil) and " or bash tests/run.sh"
    or ""
  vim.notify(
    "Example tests added under tests/yap_example/. Run them with :YapTest" .. command_hint .. ".",
    vim.log.levels.INFO,
    { title = "YAP Tests" }
  )
  return true
end

function M.choices(build_system)
  local choices = {}

  if build_system == "cmake" then
    choices[#choices + 1] = {
      system = "cmake",
      label = "CTest",
      description = "Register the example suite with CMake and run it through CTest",
    }
  elseif build_system == "meson" then
    choices[#choices + 1] = {
      system = "meson",
      label = "Meson test",
      description = "Register the example suite with Meson's native test() support",
    }
  elseif build_system == "make" then
    choices[#choices + 1] = {
      system = "make",
      label = "Make test",
      description = "Add a test target to the existing Makefile",
    }
  end

  choices[#choices + 1] = {
    system = "script",
    label = "Standalone C runner",
    description = "Add tests/run.sh without modifying the build-system configuration",
  }

  return choices
end

function M.prompt(root)
  root = projects.get_root(root)
  local build_system = projects.detect_build_system(root)
  local choices = M.choices(build_system)

  vim.ui.select(choices, {
    prompt = "Choose how YAP should enable tests",
    format_item = function(choice)
      return choice.label .. "  |  " .. choice.description
    end,
  }, function(choice)
    if choice then M.enable(root, choice.system) end
  end)
end

return M
