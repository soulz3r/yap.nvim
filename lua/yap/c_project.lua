local M = {}
local registry = require("yap.project_registry")

local function join(items)
	return table.concat(items, "\n") .. "\n"
end

local function default_compiler()
	for _, name in ipairs({ "clang", "gcc", "cc" }) do
		if vim.fn.exepath(name) ~= "" then return name end
	end
end

local function common_files()
	return {
		[".clang-format"] = join({
			"BasedOnStyle: WebKit", "IndentWidth: 8", "TabWidth: 8",
			"AccessModifierOffset: -8", "UseTab: ForIndentation",
			"BreakBeforeBraces: Attach", "SortIncludes: false",
			"IncludeBlocks: Preserve", "AlignAfterOpenBracket: DontAlign",
		}),
		[".clang-tidy"] = join({
			"Checks: '-*,readability-identifier-naming'", "",
			"CheckOptions:",
			"  - key: readability-identifier-naming.FunctionCase",
			"    value: lower_case",
			"  - key: readability-identifier-naming.VariableCase",
			"    value: lower_case",
			"  - key: readability-identifier-naming.GlobalConstantCase",
			"    value: UPPER_CASE",
		}),
		[".gitignore"] = join({
			"build/", "bin/", "cmake-build-*/", "CMakeFiles/",
			"CMakeCache.txt", "cmake_install.cmake", "compile_commands.json",
			"*.o", "*.a",
		}),
	}
end

local function app_files(name)
	local symbol = name:gsub("[^%w_]", "_")
	local guard = name:upper():gsub("[^%w]", "_") .. "_H"
	return {
		["include/" .. name .. ".h"] = join({
			"#ifndef " .. guard, "#define " .. guard, "",
			"int " .. symbol .. "_run(void);", "",
			"#endif /* " .. guard .. " */",
		}),
		["src/" .. name .. ".c"] = join({
			'#include "' .. name .. '.h"', "", "#include <stdio.h>", "",
			"int " .. symbol .. "_run(void)", "{",
			'	puts("Hello from ' .. name .. '!");',
			"	return 0;", "}",
		}),
		["src/main.c"] = join({
			'#include "' .. name .. '.h"', "", "int main(void)", "{",
			"	return " .. symbol .. "_run();", "}",
		}),
	}
end

local function engine_testbed_files(name)
	local symbol = name:gsub("[^%w_]", "_")
	local guard = name:upper():gsub("[^%w]", "_") .. "_ENGINE_H"
	return {
		["engine/include/" .. name .. ".h"] = join({
			"#ifndef " .. guard, "#define " .. guard, "",
			"int " .. symbol .. "_engine_init(void);", "",
			"#endif /* " .. guard .. " */",
		}),
		["engine/src/" .. name .. ".c"] = join({
			'#include "' .. name .. '.h"', "", "#include <stdio.h>", "",
			"int " .. symbol .. "_engine_init(void)", "{",
			'	puts("' .. name .. ' engine initialized.");',
			"	return 0;", "}",
		}),
		["testbed/include/testbed.h"] = join({
			"#ifndef TESTBED_H", "#define TESTBED_H", "",
			"int testbed_run(void);", "", "#endif /* TESTBED_H */",
		}),
		["testbed/src/main.c"] = join({
			'#include "testbed.h"', "",
			"int main(void)", "{", "	return testbed_run();", "}",
		}),
		["testbed/src/testbed.c"] = join({
			'#include "' .. name .. '.h"', '#include "testbed.h"', "",
			"int testbed_run(void)", "{",
			"	return " .. symbol .. "_engine_init();", "}",
		}),
	}
end

local function add_build_files(files, name, build_system, engine)
	if build_system == "shell" then
		local script = {
			"#!/usr/bin/env bash", "set -euo pipefail",
			'ROOT="$(cd "$(dirname "$0")" && pwd)"',
			'cd "$ROOT"', 'CC="${CC:-$(command -v clang || command -v gcc || command -v cc || true)}"',
			'if [[ -z "$CC" ]]; then echo "No C compiler found. Set CC or install Clang/GCC." >&2; exit 127; fi',
			'CFLAGS="${CFLAGS:--std=c23 -g -O0 -Wall -Wextra -Wpedantic}"',
			'AR="${AR:-ar}"',
			"mkdir -p build bin",
		}
		if engine then
			vim.list_extend(script, {
				'$CC $CFLAGS -Iengine/include -Itestbed/include engine/src/*.c testbed/src/*.c -o bin/' .. name .. '_testbed',
			})
		else
			vim.list_extend(script, {
				'$CC $CFLAGS -Iinclude src/*.c -o bin/' .. name,
			})
		end
		files["build.sh"] = join(script)
		files["clean.sh"] = join({
			"#!/usr/bin/env bash", "set -euo pipefail",
			'ROOT="$(cd "$(dirname "$0")" && pwd)"',
			'rm -rf "$ROOT/build" "$ROOT/bin"',
		})
	elseif build_system == "make" then
		local makefile = {
			"# Uses GNU Make's default CC=cc unless CC is set in the environment.", "AR ?= ar",
			"CFLAGS ?= -std=c23 -g -O0 -Wall -Wextra -Wpedantic", "",
		}
		if engine then
			vim.list_extend(makefile, {
				"TARGET := bin/" .. name .. "_testbed",
				"ENGINE_SOURCES := $(wildcard engine/src/*.c)",
				"TESTBED_SOURCES := $(wildcard testbed/src/*.c)",
				"ENGINE_OBJECTS := $(patsubst engine/src/%.c,build/engine/%.o,$(ENGINE_SOURCES))",
				"TESTBED_OBJECTS := $(patsubst testbed/src/%.c,build/testbed/%.o,$(TESTBED_SOURCES))",
				"DEPS := $(ENGINE_OBJECTS:.o=.d) $(TESTBED_OBJECTS:.o=.d)", "",
				".PHONY: all clean", "all: $(TARGET)", "",
				"$(TARGET): $(ENGINE_OBJECTS) $(TESTBED_OBJECTS)",
				"	mkdir -p bin",
				"	$(CC) $(LDFLAGS) $^ $(LDLIBS) -o $@", "",
				"build/engine/%.o: engine/src/%.c",
				"	mkdir -p build/engine",
				"	$(CC) $(CPPFLAGS) $(CFLAGS) -Iengine/include -Itestbed/include -MMD -MP -MF $(@:.o=.d) -c $< -o $@", "",
				"build/testbed/%.o: testbed/src/%.c",
				"	mkdir -p build/testbed",
				"	$(CC) $(CPPFLAGS) $(CFLAGS) -Iengine/include -Itestbed/include -MMD -MP -MF $(@:.o=.d) -c $< -o $@", "",
				"-include $(DEPS)", "",
				"clean:", "	rm -rf build bin",
			})
		else
			vim.list_extend(makefile, {
				"CPPFLAGS += -Iinclude",
				"TARGET := bin/" .. name,
				"SOURCES := $(wildcard src/*.c)",
				"OBJECTS := $(patsubst src/%.c,build/%.o,$(SOURCES))",
				"DEPS := $(OBJECTS:.o=.d)", "",
				".PHONY: all clean", "all: $(TARGET)", "",
				"$(TARGET): $(OBJECTS)",
				"	mkdir -p bin",
				"	$(CC) $(LDFLAGS) $(OBJECTS) $(LDLIBS) -o $@", "",
				"build/%.o: src/%.c",
				"	mkdir -p build",
				"	$(CC) $(CPPFLAGS) $(CFLAGS) -MMD -MP -MF $(@:.o=.d) -c $< -o $@", "",
				"-include $(DEPS)", "",
				"clean:", "	rm -rf build bin",
			})
		end
		files["Makefile"] = join(makefile)
	elseif build_system == "cmake" then
		local root = {
			"cmake_minimum_required(VERSION 3.21)",
			"project(" .. name .. " VERSION 0.1.0 LANGUAGES C)", "",
			"set(CMAKE_C_STANDARD 23)", "set(CMAKE_C_STANDARD_REQUIRED ON)",
			"set(CMAKE_C_EXTENSIONS OFF)", "set(CMAKE_EXPORT_COMPILE_COMMANDS ON)", "",
		}
		if engine then
			vim.list_extend(root, { "add_subdirectory(engine)", "add_subdirectory(testbed)" })
			files["engine/CMakeLists.txt"] = join({
				"file(GLOB_RECURSE ENGINE_SOURCES CONFIGURE_DEPENDS src/*.c)",
				"add_library(" .. name .. "_engine STATIC ${ENGINE_SOURCES})",
				"target_include_directories(" .. name .. "_engine PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/include)",
				"if(CMAKE_C_COMPILER_ID MATCHES \"Clang|GNU\")",
				"	target_compile_options(" .. name .. "_engine PRIVATE -Wall -Wextra -Wpedantic)",
				"endif()",
			})
			files["testbed/CMakeLists.txt"] = join({
				"add_executable(" .. name .. "_testbed src/main.c src/testbed.c)",
				"target_include_directories(" .. name .. "_testbed PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)",
				"target_link_libraries(" .. name .. "_testbed PRIVATE " .. name .. "_engine)",
				"set_target_properties(" .. name .. "_testbed PROPERTIES RUNTIME_OUTPUT_DIRECTORY \"${CMAKE_BINARY_DIR}/bin\")",
				"if(CMAKE_C_COMPILER_ID MATCHES \"Clang|GNU\")",
				"	target_compile_options(" .. name .. "_testbed PRIVATE -Wall -Wextra -Wpedantic)",
				"endif()",
			})
		else
			vim.list_extend(root, {
				"file(GLOB_RECURSE PROJECT_LIBRARY_SOURCES CONFIGURE_DEPENDS \"${CMAKE_CURRENT_SOURCE_DIR}/src/*.c\")",
				"list(REMOVE_ITEM PROJECT_LIBRARY_SOURCES \"${CMAKE_CURRENT_SOURCE_DIR}/src/main.c\")",
				"add_library(" .. name .. "_core STATIC ${PROJECT_LIBRARY_SOURCES})",
				"target_include_directories(" .. name .. "_core PUBLIC \"${CMAKE_CURRENT_SOURCE_DIR}/include\")",
				"add_executable(" .. name .. " src/main.c)",
				"target_link_libraries(" .. name .. " PRIVATE " .. name .. "_core)",
				"set_target_properties(" .. name .. " PROPERTIES RUNTIME_OUTPUT_DIRECTORY \"${CMAKE_BINARY_DIR}/bin\")",
				"if(CMAKE_C_COMPILER_ID MATCHES \"Clang|GNU\")",
				"	target_compile_options(" .. name .. "_core PRIVATE -Wall -Wextra -Wpedantic)",
				"	target_compile_options(" .. name .. " PRIVATE -Wall -Wextra -Wpedantic)",
				"endif()",
			})
		end
		files["CMakeLists.txt"] = join(root)
	end
end

local function ctest_registration(name, engine)
	local library = engine and (name .. "_engine") or (name .. "_core")
	return join({
		"# Each test directory is compiled as an independent executable.",
		"# A suite is registered only when it contains exactly one main() function.",
		"function(yap_register_c_test_suite suite_name suite_sources)",
		"\tset(main_count 0)",
		"\tforeach(source IN LISTS suite_sources)",
		'\t\tfile(STRINGS "${source}" main_match REGEX "main[ \\t]*[(]")',
		"\t\tif(main_match)",
		'\t\t\tmath(EXPR main_count "${main_count} + 1")',
		"\t\tendif()",
		"\tendforeach()",
		"\tif(main_count EQUAL 1)",
		'\t\tfile(GLOB_RECURSE YAP_SHARED_TEST_SUPPORT CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/support/*.c")',
		"\t\tlist(APPEND suite_sources ${YAP_SHARED_TEST_SUPPORT})",
		'\t\tstring(REGEX REPLACE "[^A-Za-z0-9_]" "_" target_suffix "${suite_name}")',
		'\t\tset(test_target "yap_${target_suffix}_tests")',
		"\t\tadd_executable(${test_target} ${suite_sources})",
		"\t\ttarget_link_libraries(${test_target} PRIVATE " .. library .. ")",
		'\t\tif(CMAKE_C_COMPILER_ID MATCHES "Clang|GNU")',
		"\t\t\ttarget_compile_options(${test_target} PRIVATE -Wall -Wextra -Wpedantic)",
		"\t\tendif()",
		"\t\tadd_test(NAME ${test_target} COMMAND ${test_target})",
		"\telseif(main_count GREATER 1)",
		'\t\tmessage(WARNING "Skipping C test suite ${suite_name}: found ${main_count} main() functions; use one test directory per runner.")',
		"\tendif()",
		"endfunction()",
		"",
		"# Keep YAP's sample suite separate from user-owned test directories.",
		'file(GLOB_RECURSE YAP_EXAMPLE_TEST_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/yap_example/*.c")',
		"if(YAP_EXAMPLE_TEST_SOURCES)",
		"\tadd_executable(" .. name .. "_tests ${YAP_EXAMPLE_TEST_SOURCES})",
		"\ttarget_link_libraries(" .. name .. "_tests PRIVATE " .. library .. ")",
		'\tif(CMAKE_C_COMPILER_ID MATCHES "Clang|GNU")',
		"\t\ttarget_compile_options(" .. name .. "_tests PRIVATE -Wall -Wextra -Wpedantic)",
		"\tendif()",
		"\tadd_test(NAME " .. name .. "_tests COMMAND " .. name .. "_tests)",
		"endif()",
		"",
		"# Each direct child directory is an independent user test suite.",
		'file(GLOB YAP_TEST_SUITE_DIRS LIST_DIRECTORIES true CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*")',
		"foreach(YAP_TEST_SUITE_DIR IN LISTS YAP_TEST_SUITE_DIRS)",
		'\tif(IS_DIRECTORY "${YAP_TEST_SUITE_DIR}")',
		'\t\tget_filename_component(YAP_TEST_SUITE_NAME "${YAP_TEST_SUITE_DIR}" NAME)',
		'\t\tif(NOT YAP_TEST_SUITE_NAME STREQUAL "yap_example")',
		'\t\t\tfile(GLOB_RECURSE YAP_TEST_SUITE_SOURCES CONFIGURE_DEPENDS "${YAP_TEST_SUITE_DIR}/*.c")',
		"\t\t\tif(YAP_TEST_SUITE_SOURCES)",
		'\t\t\t\tyap_register_c_test_suite("${YAP_TEST_SUITE_NAME}" "${YAP_TEST_SUITE_SOURCES}")',
		"\t\t\tendif()",
		"\t\tendif()",
		"\tendif()",
		"endforeach()",
		"",
		"# C files placed directly in tests/ form their own suite.",
		'file(GLOB YAP_ROOT_TEST_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.c")',
		'if(YAP_ROOT_TEST_SOURCES)',
		'\tyap_register_c_test_suite("root" "${YAP_ROOT_TEST_SOURCES}")',
		"endif()",
	})
end

local function test_files(name, engine)
	local symbol = name:gsub("[^%w_]", "_")
	local files = { ["tests/yap_example/test_main.c"] = join({
		'#include "' .. name .. '.h"', "", "#include <stdio.h>", "",
		"int generated_extra_test(void);", "", "int main(void)", "{",
		"\tif (" .. symbol .. (engine and "_engine_init" or "_run") .. "() != 0 || generated_extra_test() != 1) {",
		'\t\tfputs("A test failed.\\n", stderr);', "\t\treturn 1;", "\t}",
		'\tputs("All tests passed.");', "\treturn 0;", "}",
	}), ["tests/yap_example/nested/extra_test.c"] = join({
		"int generated_extra_test(void)", "{", "\treturn 1;", "}",
	}) }
	if engine then
		files["tests/CMakeLists.txt"] = ctest_registration(name, true)
	else
		files["tests/CMakeLists.txt"] = ctest_registration(name, false)
	end
	return files
end


local function test_runner_file(engine)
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
run_suite() {
  local suite_name="$1"
  shift
  local suite_sources=("$@")
  local main_count=0
  for source in "${suite_sources[@]}"; do
    if grep -Eq '(^|[[:space:]])main[[:space:]]*\(' "$source"; then
      main_count=$((main_count + 1))
    fi
  done
  if (( main_count == 0 )); then
    printf "Skipping %s: no main() entry point found.\n" "$suite_name"
    return 0
  fi
  if (( main_count > 1 )); then
    printf "Error: %s contains %d main() functions. Give each test suite its own directory and one entry point.\n" "$suite_name" "$main_count" >&2
    return 1
  fi
  local target_name
  target_name="$(printf "%s" "$suite_name" | tr -cs '[:alnum:]_' '_')"
  local executable="build/tests/${target_name}_tests"
  echo "==> Building $suite_name"
  "$CC" "${CFLAGS_ARRAY[@]}" -I"@INCLUDE_DIR@" -Itests "${suite_sources[@]}" "${SUPPORT_SOURCES[@]}" "${SOURCES[@]}" -o "$executable"
  echo "==> Running $suite_name"
  "$executable"
}
suite_count=0
ROOT_TEST_SOURCES=(tests/*.c)
if (( ${#ROOT_TEST_SOURCES[@]} > 0 )); then
  run_suite "tests" "${ROOT_TEST_SOURCES[@]}"
  suite_count=$((suite_count + 1))
fi
for suite_dir in tests/*/; do
  [[ -d "$suite_dir" ]] || continue
  suite_name="$(basename "$suite_dir")"
  [[ "$suite_name" == "support" ]] && continue
  TEST_SOURCES=()
  while IFS= read -r -d "" source; do TEST_SOURCES+=("$source"); done < <(find "$suite_dir" -type f -name "*.c" -print0)
  if (( ${#TEST_SOURCES[@]} == 0 )); then continue; fi
  run_suite "tests/$suite_name" "${TEST_SOURCES[@]}"
  suite_count=$((suite_count + 1))
done
if (( suite_count == 0 )); then
  echo "No C test suites found. Add a directory under tests/ with one main() function." >&2
  exit 1
fi
]=]
	return script:gsub("@SOURCE_DIR@", source_dir):gsub("@INCLUDE_DIR@", include_dir)
end

local function make_files(name, build_system, project_type, test_system)
	local engine = project_type == "engine_testbed"
	local files = common_files()
	files = vim.tbl_extend("force", files, engine and engine_testbed_files(name) or app_files(name))
	add_build_files(files, name, build_system, engine)
	if build_system == "make" and test_system == "script" then
		files["Makefile"] = files["Makefile"] .. "\n.PHONY: test\ntest:\n\tbash tests/run.sh\n"
	end
	if test_system == "script" then
		files = vim.tbl_extend("force", files, test_files(name, engine))
		files["tests/run.sh"] = test_runner_file(engine)
	end

	if test_system == "ctest" then
		files = vim.tbl_extend("force", files, test_files(name, engine))
		if engine then
			files["CMakeLists.txt"] = files["CMakeLists.txt"]:gsub("add_subdirectory%(testbed%)", "add_subdirectory(testbed)\ninclude(CTest)\nif(BUILD_TESTING AND EXISTS \"${CMAKE_CURRENT_SOURCE_DIR}/tests/CMakeLists.txt\")\n\tadd_subdirectory(tests)\nendif()")
		else
			files["CMakeLists.txt"] = files["CMakeLists.txt"] .. join({
				"include(CTest)",
				'if(BUILD_TESTING AND EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tests/CMakeLists.txt")',
				"	add_subdirectory(tests)",
				"endif()",
			})
		end
	end

	local readme = { "# " .. name, "", "A C23 project generated by YAP.", "", "## Layout", "" }
	if engine then
		vim.list_extend(readme, {
			"- engine/: reusable engine headers and implementation.",
			"- testbed/: executable that links against the engine.", "",
		})
	else
		vim.list_extend(readme, { "- include/ and src/: application headers, implementation, and entry point.", "" })
	end
	vim.list_extend(readme, { "## Build", "" })
	if build_system == "shell" then
		vim.list_extend(readme, { "    bash build.sh", "" })
	elseif build_system == "cmake" then
		vim.list_extend(readme, { "    cmake -S . -B build -DCMAKE_BUILD_TYPE=Debug", "    cmake --build build", "" })
	else
		vim.list_extend(readme, { "    make", "" })
	end
	if test_system == "ctest" then
		vim.list_extend(readme, {
			"## Tests", "",
			"Tests live under tests/. Each direct child directory with C sources and exactly one main() becomes its own CTest executable. The generated example lives in tests/yap_example/ and is built separately from user suites. Add another suite by creating a directory such as tests/terminal/ with its own test entry point; helper .c files inside that directory are compiled with that suite.",
			"",
			"    cmake -S . -B build",
			"    cmake --build build",
			"    ctest --test-dir build --output-on-failure", "",
		})
	elseif test_system == "script" then
		vim.list_extend(readme, {
			"## Tests", "",
			"Tests live under tests/. Each direct child directory with C sources and exactly one main() is built and run as an independent suite. The generated example is in tests/yap_example/. Put shared helper sources in tests/support/; they are compiled with each suite. Add a separate directory such as tests/terminal/ for another runner.",
			"",
			(build_system == "make" and "    make test" or "    bash tests/run.sh"), "",
			"The test executable is built in build/tests/test_suite. The runner excludes the application's main.c and links the project implementation.",
			"",
		})
	end
	vim.list_extend(readme, {
		"## Run", "",
		(build_system == "cmake" and "    ./build/bin/" or "    ./bin/")
			.. name .. (engine and "_testbed" or ""),
		"", "## Clean", "",
		build_system == "shell" and "    bash clean.sh"
			or build_system == "cmake" and "    cmake --build build --target clean"
			or "    make clean",
	})
	files["README.md"] = join(readme)
	files["compile_flags.txt"] = join(engine and {
		"-std=c23", "-g", "-O0", "-Wall", "-Wextra", "-Wpedantic",
		"-Iengine/include", "-Itestbed/include",
	} or {
		"-std=c23", "-g", "-O0", "-Wall", "-Wextra", "-Wpedantic", "-Iinclude",
	})
	return files
end

function M.render(name, build_system, project_type, test_system)
	if type(name) ~= "string" or not name:match("^[%a_][%w_%-]*$") then
		return nil, "Invalid project name"
	end
	if not vim.tbl_contains({ "shell", "cmake", "make" }, build_system)
		or not vim.tbl_contains({ "application", "engine_testbed" }, project_type)
		or not vim.tbl_contains({ "none", "ctest", "script" }, test_system or (build_system == "cmake" and "ctest" or "script"))
		or ((test_system or (build_system == "cmake" and "ctest" or "script")) == "ctest" and build_system ~= "cmake")
	then
		return nil, "Invalid project template selection"
	end
	return make_files(name, build_system, project_type, test_system or (build_system == "cmake" and "ctest" or "script"))
end

function M.create(name, build_system, project_type, parent_dir, test_system)
	if type(name) ~= "string" or not name:match("^[%a_][%w_%-]*$") then
		vim.notify("Project name must start with a letter or underscore and contain only letters, numbers, underscores, or hyphens.", vim.log.levels.ERROR)
		return
	end
	build_system = build_system or "cmake"
	project_type = project_type or "application"
	test_system = test_system or (build_system == "cmake" and "ctest" or "script")
	if not vim.tbl_contains({ "shell", "cmake", "make" }, build_system)
		or not vim.tbl_contains({ "application", "engine_testbed" }, project_type)
		or not vim.tbl_contains({ "none", "ctest", "script" }, test_system)
		or (test_system == "ctest" and build_system ~= "cmake")
	then
		vim.notify("Invalid project template selection.", vim.log.levels.ERROR)
		return
	end

	local parent = vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(parent_dir or vim.fn.getcwd()), ":p"))
	if vim.fn.mkdir(parent, "p") == 0 and vim.fn.isdirectory(parent) ~= 1 then
		vim.notify("Could not create project directory: " .. parent, vim.log.levels.ERROR)
		return
	end
	local project_dir = vim.fs.joinpath(parent, name)
	if vim.fn.isdirectory(project_dir) == 1 or vim.fn.filereadable(project_dir) == 1 then
		vim.notify("Path already exists: " .. project_dir, vim.log.levels.ERROR); return
	end
	local files, render_err = M.render(name, build_system, project_type, test_system)
	if not files then return vim.notify(render_err, vim.log.levels.ERROR) end
	local staging = vim.fs.joinpath(parent, ".yap-tmp-" .. name .. "-" .. tostring(vim.fn.getpid()) .. "-" .. tostring(vim.uv.hrtime()))
	if vim.fn.mkdir(staging, "p") ~= 1 then return vim.notify("Could not create staging directory: " .. staging, vim.log.levels.ERROR) end
	local function rollback(message) vim.fn.delete(staging, "rf"); vim.notify(message, vim.log.levels.ERROR) end
	for relative, content in pairs(files) do
		local path = vim.fs.joinpath(staging, relative); vim.fn.mkdir(vim.fs.dirname(path), "p")
		local lines = vim.split(content, "\n", { plain = true }); if lines[#lines] == "" then table.remove(lines) end
		if vim.fn.writefile(lines, path) ~= 0 then return rollback("Failed to write generated file: " .. relative) end
	end
	if build_system == "shell" and vim.fn.has("win32") ~= 1 then
		-- YAP invokes these scripts through bash, so chmod is a convenience only.
		-- Some filesystems do not support Unix permission bits; that must not
		-- prevent an otherwise valid project from being created.
		pcall(vim.fn.setfperm, staging .. "/build.sh", "rwxr-xr-x")
		pcall(vim.fn.setfperm, staging .. "/clean.sh", "rwxr-xr-x")
	end
	local config_ok, config_err = require("yap.project_config").save(staging, {
		name=name, language="c", standard="c23", build_system=build_system, build_directory="build",
		executable=(build_system=="cmake" and "build/bin/" or "bin/")..name..(project_type=="engine_testbed" and "_testbed" or ""),
		project_type=project_type, test_system=test_system, compiler=default_compiler(), debugger="lldb-dap",
	})
	if not config_ok then return rollback("Could not write project metadata: "..tostring(config_err)) end
	local renamed, rename_err = vim.uv.fs_rename(staging, project_dir)
	if not renamed then return rollback("Could not publish generated project: "..tostring(rename_err)) end
	if not registry.touch(project_dir) then vim.notify("Project created, but YAP could not update its project registry.", vim.log.levels.WARN) end
	local first_file = project_type == "engine_testbed" and "testbed/src/main.c" or "src/main.c"
	vim.cmd.edit(vim.fn.fnameescape(project_dir .. "/" .. first_file))
	local build_command = build_system == "shell" and "bash build.sh"
		or build_system == "cmake" and "cmake -S . -B build && cmake --build build"
		or "make"
	vim.notify(table.concat({
		"Created " .. name .. " (" .. build_system .. ", " .. project_type .. ", tests: " .. test_system .. ")",
		"Location: " .. project_dir,
		"Entry point: " .. first_file,
		"Next: " .. build_command,
	}, "\n"), vim.log.levels.INFO, { title = "YAP Project Generator" })
end

local function select_option(prompt, options, callback)
	vim.ui.select(options, {
		prompt = prompt,
		format_item = function(item) return item.label end,
	}, function(choice)
		if choice then callback(choice) end
	end)
end

function M.prompt()
	select_option("Choose a build system:", {
		{ label = "Bash scripts", value = "shell" },
		{ label = "CMake", value = "cmake" },
		{ label = "Makefile", value = "make" },
	}, function(build_choice)
		select_option("Choose a project layout:", {
			{ label = "Application only (default)", value = "application" },
			{ label = "Application + engine / testbed", value = "engine_testbed" },
		}, function(type_choice)
			local function choose_tests(test_choice)
			require("yap.project_location").select_parent(function(parent)
				vim.ui.input({ prompt = "Project name: " }, function(value)
					if value == nil then return end
					local name = vim.trim(value)
					if name == "" then return end
					if not name:match("^[%a_][%w_%-]*$") then
						return vim.notify("Use a name starting with a letter or underscore, followed by letters, numbers, underscores, or hyphens.", vim.log.levels.ERROR, { title = "YAP" })
					end

					local destination = vim.fs.joinpath(parent, name)
					if vim.fn.isdirectory(destination) == 1 or vim.fn.filereadable(destination) == 1 then
						return vim.notify("Destination already exists: " .. destination, vim.log.levels.ERROR, { title = "YAP" })
					end

					local required = {}
					if build_choice.value == "shell" then required[#required + 1] = "bash"
					elseif build_choice.value == "cmake" then required[#required + 1] = "cmake"
					else required[#required + 1] = "make" end
					local missing = {}
					for _, tool in ipairs(required) do
						if vim.fn.exepath(tool) == "" then missing[#missing + 1] = tool end
					end
					if not default_compiler() then missing[#missing + 1] = "C compiler (clang, gcc, or cc)" end
					local label = "Create " .. destination
					if #missing > 0 then label = label .. "  (missing: " .. table.concat(missing, ", ") .. ")" end
					local choices = {
						{ label = label, create = true },
						{ label = "Cancel", create = false },
					}
				vim.ui.select(choices, {
						prompt = "Review project destination and requirements",
						format_item = function(item) return item.label end,
					}, function(choice)
						if not choice or not choice.create then return end
						M.create(name, build_choice.value, type_choice.value, parent, test_choice.value)
					end)
				end)
			end, M.projects_dir)
			end
			if build_choice.value == "cmake" then
				select_option("Choose a testing setup:", {
					{ label = "CTest (recommended)", value = "ctest" },
					{ label = "No tests", value = "none" },
				}, choose_tests)
			else
				select_option("Choose a testing setup:", {
					{ label = "Built-in C test runner (recommended)", value = "script" },
					{ label = "No tests", value = "none" },
				}, choose_tests)
			end
		end)
	end)
end

return M
