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

local function c_sources(directory, recursive)
  local found, pending = {}, { directory }
  while #pending > 0 do
    local current = table.remove(pending)
    local ok, iterator, state, control = pcall(vim.fs.dir, current)
    if ok and iterator then
      for name, kind in iterator, state, control do
        local path = vim.fs.joinpath(current, name)
        if kind == "file" and name:match("%.c$") then
          found[#found + 1] = path
        elseif recursive and kind == "directory" and name ~= ".git"
          and name ~= "build" and name ~= "vendor" and name ~= "node_modules"
        then
          pending[#pending + 1] = path
        end
      end
    end
  end
  table.sort(found)
  return found
end

local function existing_c_test_suites(root)
  local directory = vim.fs.joinpath(root, "tests")
  if vim.fn.isdirectory(directory) ~= 1 then return {} end

  local function has_one_main(sources)
    local count = 0
    for _, path in ipairs(sources) do
      for _, line in ipairs(vim.fn.readfile(path)) do
        if line:match("%f[%w_]main%s*%(") then
          count = count + 1
          break
        end
      end
    end
    return count == 1
  end

  local suites = {}
  local root_sources = c_sources(directory, false)
  if has_one_main(root_sources) then suites[#suites + 1] = "root" end

  local ok, iterator, state, control = pcall(vim.fs.dir, directory)
  if not ok or not iterator then return suites end
  for name, kind in iterator, state, control do
    if kind == "directory" and name ~= "support" then
      local sources = c_sources(vim.fs.joinpath(directory, name), true)
      if has_one_main(sources) then suites[#suites + 1] = name end
    end
  end
  table.sort(suites)
  return suites
end

local function existing_cmake_registration(test_root, root, suites, exclude_example)
  local test_directory = vim.fs.joinpath(root, "tests")
  local support = c_sources(vim.fs.joinpath(test_directory, "support"), true)

  local function relative_sources(paths)
    local result = {}
    for _, path in ipairs(paths) do
      local relative = vim.fs.relpath(test_directory, path)
      if relative then result[#result + 1] = relative:gsub("\\", "/") end
    end
    table.sort(result)
    return result
  end

  local lines = {
    "# YAP: BEGIN CTEST SOURCES",
    "# YAP-managed CTest registration. Source files are explicit so CMake",
    "# does not need recursive filesystem globs. Re-run YAP test setup after",
    "# adding or removing C test files to refresh this list.",
    "include(CTest)",
    "set(YAP_TEST_ROOT " .. test_root .. ")",
    "set(YAP_SHARED_TEST_SUPPORT",
  }
  for _, path in ipairs(relative_sources(support)) do
    lines[#lines + 1] = '  "${YAP_TEST_ROOT}/' .. path .. '"'
  end
  lines[#lines + 1] = ")"

  for _, suite in ipairs(suites) do
    if not (exclude_example and suite == "yap_example") then
    local suite_directory = suite == "root" and test_directory or vim.fs.joinpath(test_directory, suite)
    local sources
    if suite == "root" then
      sources = c_sources(suite_directory, false)
    else
      sources = c_sources(suite_directory, true)
    end
    local relative = relative_sources(sources)
    if #relative > 0 then
      local suffix = suite:gsub("[^A-Za-z0-9_]", "_")
      local variable = "YAP_" .. suffix:upper() .. "_TEST_SOURCES"
      local target = "yap_" .. suffix .. "_tests"
      lines[#lines + 1] = ""
      lines[#lines + 1] = "set(" .. variable
      for _, path in ipairs(relative) do
        lines[#lines + 1] = '  "${YAP_TEST_ROOT}/' .. path .. '"'
      end
      lines[#lines + 1] = ")"
      lines[#lines + 1] = "list(APPEND " .. variable .. " ${YAP_SHARED_TEST_SUPPORT})"
      lines[#lines + 1] = "add_executable(" .. target .. " ${" .. variable .. "})"
      lines[#lines + 1] = 'target_include_directories(' .. target .. ' PRIVATE "${PROJECT_SOURCE_DIR}/include" "${PROJECT_SOURCE_DIR}/engine/include")'
      lines[#lines + 1] = "if(TARGET ${PROJECT_NAME}_core)"
      lines[#lines + 1] = "  target_link_libraries(" .. target .. " PRIVATE ${PROJECT_NAME}_core)"
      lines[#lines + 1] = "elseif(TARGET ${PROJECT_NAME}_engine)"
      lines[#lines + 1] = "  target_link_libraries(" .. target .. " PRIVATE ${PROJECT_NAME}_engine)"
      lines[#lines + 1] = "endif()"
      lines[#lines + 1] = 'if(CMAKE_C_COMPILER_ID MATCHES "Clang|GNU")'
      lines[#lines + 1] = "  target_compile_options(" .. target .. " PRIVATE -Wall -Wextra -Wpedantic)"
      lines[#lines + 1] = "endif()"
      lines[#lines + 1] = "add_test(NAME " .. target .. " COMMAND " .. target .. ")"
    end
    end
  end

  lines[#lines + 1] = "# YAP: END CTEST SOURCES"
  return join(lines)
end

local function add_existing_cmake_suites(info, changes)
  local root_path = vim.fs.joinpath(info.root, "CMakeLists.txt")
  local root_old = read(root_path) or ""
  local tests_path = vim.fs.joinpath(info.root, "tests", "CMakeLists.txt")
  local tests_old = read(tests_path)

  local suites = existing_c_test_suites(info.root)
  local has_user_suites = false
  for _, suite in ipairs(suites) do
    if suite ~= "yap_example" then has_user_suites = true end
  end

  if tests_old and (tests_old:find("YAP_TEST_SOURCES", 1, true)
    or tests_old:find("YAP_EXAMPLE_TEST_SOURCES", 1, true)
    or tests_old:find("yap_register_c_test_suite", 1, true)
    or tests_old:find("YAP-managed CTest registration", 1, true)) then
    -- The generated project template already registers its sample suite.
    -- Keep it untouched until a user adds another suite; then replace the
    -- managed file with one explicit target per discovered suite.
    if not has_user_suites
      and tests_old:find("YAP_EXAMPLE_TEST_SOURCES", 1, true)
      and root_old:lower():match("include%s*%(%s*ctest%s*%)")
      and root_old:match("add_subdirectory%s*%(%s*tests%s*%)")
    then
      return true
    end
    local registration = existing_cmake_registration("${CMAKE_CURRENT_SOURCE_DIR}", info.root, suites)
    if tests_old ~= registration then
    changes[#changes + 1] = {
      path = "tests/CMakeLists.txt",
      content = registration,
      operation = "replace",
      reason = "Replace YAP's old all-sources test target with one target per independent suite.",
      preview = registration,
      expected_content = tests_old,
    }
    end
    local updated = root_old
    local subdir = updated:find("add_subdirectory%s*%(%s*tests%s*%)")
    local include_pos = updated:lower():find("include%s*%(%s*ctest%s*%)")
    if not include_pos or (subdir and include_pos > subdir) then
      if subdir then
        updated = updated:sub(1, subdir - 1) .. "include(CTest)\n" .. updated:sub(subdir)
      else
        updated = updated .. (updated:sub(-1) == "\n" and "" or "\n") .. "\ninclude(CTest)\n"
      end
    end
    if not subdir then updated = updated .. "add_subdirectory(tests)\n" end
    if updated ~= root_old then
      changes[#changes + 1] = {
        path = "CMakeLists.txt", content = updated, operation = "replace",
        reason = "Enable CTest and include the migrated test directory.",
        preview = updated, expected_content = root_old,
      }
    end
    return true
  end

  -- A minimal existing-project registration lives in the root CMake file.
  -- It already owns the generated example; only append newly discovered
  -- user suites, and do nothing on repeated setup when none were added.
  if root_old:find("YAP_EXAMPLE_TEST_SOURCES", 1, true)
    and root_old:find("GLOB_RECURSE", 1, true) == nil
  then
    if not has_user_suites then return true end
    local addition = existing_cmake_registration(
      "${CMAKE_CURRENT_SOURCE_DIR}/tests", info.root, suites, true
    )
    if not root_old:find("# YAP: BEGIN CTEST SOURCES", 1, true) then
      changes[#changes + 1] = {
        path = "CMakeLists.txt",
        content = root_old:gsub("%s*$", "") .. "\n\n" .. addition,
        operation = "replace",
        reason = "Register newly added C test suites without duplicating YAP's existing sample suite.",
        preview = addition,
        expected_content = root_old,
      }
      return true
    end
  end

  local explicit_start = root_old:find("# YAP: BEGIN CTEST SOURCES", 1, true)
  if explicit_start then
    local marker = "# YAP: END CTEST SOURCES"
    local explicit_end = root_old:find(marker, explicit_start, true)
    if explicit_end then
      local addition = existing_cmake_registration(
        "${CMAKE_CURRENT_SOURCE_DIR}/tests", info.root, existing_c_test_suites(info.root),
        root_old:find("YAP_EXAMPLE_TEST_SOURCES", 1, true) ~= nil
      )
      local updated = root_old:sub(1, explicit_start - 1) .. addition .. root_old:sub(explicit_end + #marker)
      if updated ~= root_old then
        changes[#changes + 1] = {
          path = "CMakeLists.txt", content = updated, operation = "replace",
          reason = "Refresh YAP's explicit CTest source lists after test files changed.",
          preview = addition, expected_content = root_old,
        }
      end
      return true
    end
  end

  local dynamic_start = root_old:find("# Register each C test directory as an independent executable.", 1, true)
  if dynamic_start then
    local root_sources = root_old:find("file(GLOB YAP_ROOT_TEST_SOURCES", dynamic_start, true)
    local dynamic_end = root_sources and root_old:find("\nendif()", root_sources, true)
    if dynamic_end then
      local updated = root_old:sub(1, dynamic_start - 1) .. root_old:sub(dynamic_end + 7)
      local addition = existing_cmake_registration("${CMAKE_CURRENT_SOURCE_DIR}/tests", info.root, existing_c_test_suites(info.root))
      updated = updated:gsub("%s*$", "") .. "\n\n" .. addition
      changes[#changes + 1] = {
        path = "CMakeLists.txt", content = updated, operation = "replace",
        reason = "Replace YAP's recursive CTest discovery with explicit source lists.",
        preview = addition, expected_content = root_old,
      }
      return true
    end
  end
  local addition = existing_cmake_registration("${CMAKE_CURRENT_SOURCE_DIR}/tests", info.root, existing_c_test_suites(info.root))
  if not root_old:lower():match("include%s*%(%s*ctest%s*%)") then
    addition = "include(CTest)\n\n" .. addition
  end
  changes[#changes + 1] = {
    path = "CMakeLists.txt",
    content = root_old .. (root_old:sub(-1) == "\n" and "" or "\n") .. "\n" .. addition,
    operation = "replace",
    reason = "Register existing C test directories as independent CTest suites.",
    preview = addition,
    expected_content = root_old,
  }
  return true
end

local function c_runner_file(root)
  local config = require("yap.project_config").load(root) or {}
  local engine = config.project_type == "engine_testbed"
  local source_dir = engine and "engine/src" or "src"
  local include_dir = engine and "engine/include" or "include"
  local script = [=[
#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CC="${CC:-$(command -v clang || command -v gcc || command -v cc || true)}"
if [[ -z "$CC" ]]; then echo "No C compiler found. Set CC or install Clang/GCC." >&2; exit 127; fi
CFLAGS="${CFLAGS:--std=c23 -g -O0 -Wall -Wextra -Wpedantic}"
read -r -a CFLAGS_ARRAY <<< "$CFLAGS"
mkdir -p build/tests
SOURCES=()
while IFS= read -r -d "" source; do SOURCES+=("$source"); done < <(find @SOURCE_DIR@ -type f -name "*.c" ! -name "main.c" -print0)
SUPPORT_SOURCES=()
if [[ -d tests/support ]]; then
  while IFS= read -r -d "" source; do SUPPORT_SOURCES+=("$source"); done < <(find tests/support -type f -name "*.c" -print0)
fi
suite_count=0
run_suite() {
  local suite_name="$1"
  shift
  local suite_sources=("$@")
  local main_count=0
  for source in "${suite_sources[@]}"; do
    if grep -Eq '(^|[[:space:]])main[[:space:]]*[(]' "$source"; then
      main_count=$((main_count + 1))
    fi
  done
  if (( main_count == 0 )); then
    printf "Skipping %s: no main() entry point found.\n" "$suite_name"
    return 0
  fi
  if (( main_count > 1 )); then
    printf "Error: %s contains %d main() functions. Give each suite its own directory and one entry point.\n" "$suite_name" "$main_count" >&2
    return 1
  fi
  local target_name
  target_name="$(printf "%s" "$suite_name" | tr -cs '[:alnum:]_' '_')"
  local executable="build/tests/${target_name}_tests"
  echo "==> Building $suite_name"
  "$CC" "${CFLAGS_ARRAY[@]}" -I"@INCLUDE_DIR@" -Itests "${suite_sources[@]}" "${SUPPORT_SOURCES[@]}" "${SOURCES[@]}" -o "$executable"
  echo "==> Running $suite_name"
  "$executable"
  suite_count=$((suite_count + 1))
}
shopt -s nullglob
ROOT_TEST_SOURCES=(tests/*.c)
if (( ${#ROOT_TEST_SOURCES[@]} > 0 )); then run_suite "tests" "${ROOT_TEST_SOURCES[@]}"; fi
for suite_dir in tests/*/; do
  [[ -d "$suite_dir" ]] || continue
  suite_name="$(basename "$suite_dir")"
  [[ "$suite_name" == "support" ]] && continue
  TEST_SOURCES=()
  while IFS= read -r -d "" source; do TEST_SOURCES+=("$source"); done < <(find "$suite_dir" -type f -name "*.c" -print0)
  if (( ${#TEST_SOURCES[@]} > 0 )); then run_suite "tests/$suite_name" "${TEST_SOURCES[@]}"; fi
done
if (( suite_count == 0 )); then
  echo "No C test suites found. Add a directory under tests/ with one main() function." >&2
  exit 1
fi
]=]
  return script:gsub("@SOURCE_DIR@", source_dir):gsub("@INCLUDE_DIR@", include_dir)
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

local function add_missing_samples(root, changes, samples, reason)
  local existing, missing = false, false
  for path in pairs(samples) do
    if read(vim.fs.joinpath(root, path)) then existing = true else missing = true end
  end
  -- Repeated setup is a no-op when the whole sample suite already exists.
  -- For a partial collision, include the full create plan so change_plan's
  -- normal validation rejects it atomically without overwriting anything.
  if not existing or missing then
    for path, content in pairs(samples) do add_change(changes, path, content, reason) end
  end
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
    local lines = vim.split(old, "\n", { plain = true })
    local cleaned, removed, index = {}, false, 1
    while index <= #lines do
      -- Remove complete legacy YAP blocks, including harmless formatting or
      -- nested condition changes introduced by older releases.
      if lines[index]:match("^%s*if%s*%(%s*BUILD_TESTING%s*%)%s*$") then
        local depth, finish = 0, nil
        for cursor = index, #lines do
          if lines[cursor]:match("^%s*if%s*%(") then depth = depth + 1 end
          if lines[cursor]:match("^%s*endif%s*%(") then
            depth = depth - 1
            if depth == 0 then finish = cursor; break end
          end
        end
        local block = finish and table.concat(lines, "\n", index, finish) or ""
        if finish and block:find("YAP_EXAMPLE_TEST_SOURCES", 1, true)
          and block:find("add_executable", 1, true) and block:find("add_test", 1, true)
        then
          index, removed = finish + 1, true
        else
          cleaned[#cleaned + 1] = lines[index]
          index = index + 1
        end
      else
        cleaned[#cleaned + 1] = lines[index]
        index = index + 1
      end
    end
    local base = table.concat(cleaned, "\n"):gsub("\n+$", "")
    local target = unique_name(base, "yap_example_tests")
    local registration_lines = {}
    if not base:lower():match("include%s*%(%s*ctest%s*%)") then
      registration_lines[#registration_lines + 1] = "include(CTest)"
    end
    vim.list_extend(registration_lines, {
      "if(BUILD_TESTING)",
      '  set(YAP_EXAMPLE_TEST_SOURCES "${CMAKE_CURRENT_SOURCE_DIR}/tests/yap_example/test_main.c" "${CMAKE_CURRENT_SOURCE_DIR}/tests/yap_example/example_test.c")',
      "  if(YAP_EXAMPLE_TEST_SOURCES)",
      "    add_executable(" .. target .. " ${YAP_EXAMPLE_TEST_SOURCES})",
      "    add_test(NAME " .. target .. " COMMAND " .. target .. ")",
      "  endif()",
      "endif()",
    })
    if removed or not old:find("YAP_EXAMPLE_TEST_SOURCES", 1, true) then
      changes[#changes + 1] = {
        path = "CMakeLists.txt",
        content = (base ~= "" and base .. "\n\n" or "") .. join(registration_lines),
        operation = "replace",
        reason = "Register one source-checked sample C suite with CTest.",
        preview = join(registration_lines),
        expected_content = old,
      }
    end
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
    local path = info.makefile_path or vim.fs.joinpath(info.root, "Makefile")
    local relative = vim.fn.fnamemodify(path, ":t")
    local old = read(path) or ""
    local target = choose_make_target(old)
    if not target then return false, "Makefile already defines test, check, and yap-test targets; YAP will not overwrite them." end
    append_change(changes, relative, old, join({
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
  local path = info.makefile_path or vim.fs.joinpath(info.root, "Makefile")
  local relative = vim.fn.fnamemodify(path, ":t")
  local old = read(path) or ""
  local target = choose_make_target(old)
  if not target then return false, "Makefile already defines test, check, and yap-test targets; YAP will not overwrite them." end
  append_change(changes, relative, old, join({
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
    add_missing_samples(root, changes, bats_sample_files(), "Add a runnable Bats example.")
  elseif system == "bash" then
    if not is_bash then return nil, "The Bash test harness is intended for projects containing Bash scripts." end
    add_missing_samples(root, changes, bash_sample_files(), "Add a dependency-free Bash test and runner.")
  elseif system == "meson-bash" then
    if not is_bash or not info.has_meson then return nil, "Meson integration requires an existing meson.build file and Bash sources." end
    add_missing_samples(root, changes, bash_sample_files(), "Add a Bash test for Meson to execute.")
    local ok, err = add_bash_meson(info, changes)
    if not ok then return nil, err end
  elseif system == "make-bash" then
    if not is_bash or not info.has_makefile then return nil, "Make integration requires an existing Makefile and Bash sources." end
    add_missing_samples(root, changes, bash_sample_files(), "Add a Bash test for Make to execute.")
    local ok, err = add_bash_make(info, changes)
    if not ok then return nil, err end
  elseif system == "ctest-bash" then
    if not is_bash then return nil, "CTest migration is offered for Bash projects." end
    add_missing_samples(root, changes, bash_sample_files(), "Add a Bash test that CTest will execute.")
    local ok, err = add_ctest_migration(info, changes)
    if not ok then return nil, err end
  else
    if not is_c then
      return nil, is_cpp and "The generated C test runner does not support C++-only projects yet."
        or "The C test runner requires C source files. Choose Bats or the Bash test runner for shell projects."
    end
    local existing_suites = existing_c_test_suites(root)
    local tests_cmake = read(vim.fs.joinpath(root, "tests", "CMakeLists.txt")) or ""
    local root_cmake = read(vim.fs.joinpath(root, "CMakeLists.txt")) or ""
    local managed_cmake = system == "cmake" and (
      (root_cmake:find("YAP_EXAMPLE_TEST_SOURCES", 1, true) ~= nil
        and root_cmake:find("GLOB_RECURSE", 1, true) == nil)
      or tests_cmake:find("YAP_EXAMPLE_TEST_SOURCES", 1, true) ~= nil
      or tests_cmake:find("yap_register_c_test_suite", 1, true) ~= nil
      or tests_cmake:find("YAP_TEST_SOURCES", 1, true) ~= nil
      or tests_cmake:find("YAP-managed CTest registration", 1, true) ~= nil
      or root_cmake:find("# YAP: BEGIN CTEST SOURCES", 1, true) ~= nil
    )
    local register_existing = managed_cmake
      or (#existing_suites > 0 and not vim.tbl_contains(info.test_systems, system))
    if not register_existing then
      add_missing_samples(root, changes, c_sample_files(), "Add a runnable C example test suite.")
    end
    if system == "make" or system == "script" then
      if not read(vim.fs.joinpath(root, "tests/run.sh")) then
        add_change(changes, "tests/run.sh", c_runner_file(root), "Add a C test runner that executes each independent suite.")
      end
    end
    if system == "cmake" and register_existing then
      add_existing_cmake_suites(info, changes)
    elseif system == "cmake" or system == "meson" or system == "make" then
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
  local has_bash = info and inspection.has_language(info, "Bash")
  local has_c = info and inspection.has_language(info, "C")

  if has_bash then
    add_choice(choices, info, "bats", "Bats",
      "Add a sample Bats suite without changing build scripts.", { "bats" })
    add_choice(choices, info, "bash", "Plain Bash test runner",
      "Add dependency-free *.test.sh examples and a runner under tests/bash/.", { "bash" })
    if info.has_meson then
      add_choice(choices, info, "meson-bash", "Meson test · Bash",
        "Register the Bash test with the existing Meson build.", { "meson", "ninja", "bash" })
    end
    if info.has_makefile then
      add_choice(choices, info, "make-bash", "Make test · Bash",
        "Add a collision-safe Make target that runs the Bash suite.", { "make", "bash" })
    end
    add_choice(choices, info, "ctest-bash",
      info.has_cmake and "CTest · Bash suite" or "CTest · introduce CMake",
      info.has_cmake and "Register Bash tests with the existing CMake configuration."
        or "Introduce a minimal CMake/CTest harness. Existing Bash scripts remain untouched.",
      { "cmake", "ctest", "bash" })
  end

  if has_c then
    for _, system in ipairs(info.build_systems or {}) do
      if system == "cmake" then
        add_choice(choices, info, "cmake", has_bash and "CTest · C suite" or "CTest",
          "Register the example C suite with the existing CMake project.", { "cmake", "ctest" })
      elseif system == "meson" then
        add_choice(choices, info, "meson", has_bash and "Meson test · C suite" or "Meson test",
          "Register the example C suite with Meson's native test() support.", { "meson", "ninja" })
      elseif system == "make" then
        add_choice(choices, info, "make", has_bash and "Make test · C suite" or "Make test",
          "Add a collision-safe Make target and C test runner to the existing Makefile.", { "make", "bash" })
      end
    end
    local choice = {
      system = "script",
      label = "Standalone C test runner",
      description = "Compile and run C test sources separately from any Bash tests.",
      requires = { "bash", "C compiler (clang, gcc, or cc)" },
      missing = {},
    }
    if not info.tools.bash then choice.missing[#choice.missing + 1] = "bash" end
    if not (info.tools.clang or info.tools.gcc or info.tools.cc) then
      choice.missing[#choice.missing + 1] = "C compiler (clang, gcc, or cc)"
    end
    choice.available = #choice.missing == 0
    choices[#choices + 1] = choice
  end

  if not info then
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
  end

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
  local action = #info.test_systems > 0 and "Add test suite" or "Enable tests"
  vim.ui.select(choices, {
    prompt = action .. " · " .. summary,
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
      vim.notify("Test setup added. Opening the test picker; choose Run all tests to try the example.", vim.log.levels.INFO, { title = "YAP Tests" })
      vim.schedule(function()
        local ok, err = pcall(require("yap.tests").open, root)
        if not ok then
          vim.notify("Test setup succeeded, but the test picker could not open: " .. tostring(err),
            vim.log.levels.WARN, { title = "YAP Tests" })
        end
      end)
    end)
  end)
end

return M
