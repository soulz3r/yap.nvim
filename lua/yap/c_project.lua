local M = {}

local function make_files(name, build_system, project_type)
	local symbol = name:gsub("[^%w_]", "_")
	local guard = name:upper():gsub("[^%w]", "_") .. "_H"
	local header = name .. ".h"
	local has_library = project_type ~= "application"
	local has_app = project_type ~= "library"
	local files = {
		[".clang-format"] = table.concat({
			"BasedOnStyle: WebKit",
			"IndentWidth: 8",
			"TabWidth: 8",
			"AccessModifierOffset: -8",
			"UseTab: ForIndentation",
			"BreakBeforeBraces: Attach",
			"SortIncludes: false",
			"IncludeBlocks: Preserve",
			"AlignAfterOpenBracket: DontAlign",
			"",
		}, "\n"),
		[".clang-tidy"] = table.concat({
			"Checks: '-*,readability-identifier-naming'",
			"",
			"CheckOptions:",
			"  - key: readability-identifier-naming.FunctionCase",
			"    value: lower_case",
			"  - key: readability-identifier-naming.VariableCase",
			"    value: lower_case",
			"  - key: readability-identifier-naming.GlobalConstantCase",
			"    value: UPPER_CASE",
			"",
		}, "\n"),
		["compile_flags.txt"] = table.concat({
			"-std=c23", "-g", "-O0", "-Wall", "-Wextra", "-Wpedantic",
			"-Iinclude", "-Isrc", "",
		}, "\n"),
		[".gitignore"] = table.concat({
			"build/", "bin/", "cmake-build-*/", "CMakeFiles/", "CMakeCache.txt",
			"cmake_install.cmake", "compile_commands.json", "",
		}, "\n"),
	}
	if has_library then
		files["include/" .. header] = table.concat({
			"#ifndef " .. guard, "#define " .. guard, "",
			"int " .. symbol .. "_run(void);", "",
			"#endif /* " .. guard .. " */", "",
		}, "\n")
		files["src/" .. name .. ".c"] = table.concat({
			'#include "' .. header .. '"', "", "#include <stdio.h>", "",
			"int " .. symbol .. "_run(void)", "{",
			'    puts("Hello from ' .. name .. '!");',
			"    return 0;", "}", "",
		}, "\n")
	end
	if has_app then
		if has_library then
			files["src/main.c"] = table.concat({
				'#include "' .. header .. '"', "",
				"int main(void)", "{",
				"    return " .. symbol .. "_run();", "}", "",
			}, "\n")
		else
			files["src/main.c"] = table.concat({
				"#include <stdio.h>", "",
				"int main(void)", "{",
				'    puts("Hello from ' .. name .. '!");',
				"    return 0;", "}", "",
			}, "\n")
		end
	end
	if has_library then
		files["tests/test_" .. symbol .. ".c"] = table.concat({
			'#include "' .. header .. '"', "", "#include <assert.h>", "",
			"int main(void)", "{",
			"    assert(" .. symbol .. "_run() == 0);",
			"    return 0;", "}", "",
		}, "\n")
	end

	if build_system == "cmake" then
		local lines = {
			"cmake_minimum_required(VERSION 3.21)", "",
			"project(" .. name .. " VERSION 0.1.0 LANGUAGES C)", "",
			"set(CMAKE_C_STANDARD 23)",
			"set(CMAKE_C_STANDARD_REQUIRED ON)",
			"set(CMAKE_C_EXTENSIONS OFF)",
			"set(CMAKE_EXPORT_COMPILE_COMMANDS ON)", "",
		}
		if has_library then
			vim.list_extend(lines, {
				"add_library(${PROJECT_NAME}_lib STATIC src/" .. name .. ".c)",
				"target_include_directories(${PROJECT_NAME}_lib PUBLIC include)", "",
			})
		end
		if has_app then
			vim.list_extend(lines, {
				"add_executable(${PROJECT_NAME} src/main.c)",
				"set_target_properties(${PROJECT_NAME} PROPERTIES",
				'    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin"',
				")",
			})
			if has_library then
				lines[#lines + 1] = "target_link_libraries(${PROJECT_NAME} PRIVATE ${PROJECT_NAME}_lib)"
			end
			lines[#lines + 1] = ""
		end
		local targets = {}
		if has_app then targets[#targets + 1] = "${PROJECT_NAME}" end
		if has_library then targets[#targets + 1] = "${PROJECT_NAME}_lib" end
		vim.list_extend(lines, {
			"if(CMAKE_C_COMPILER_ID MATCHES \"Clang|GNU\")",
			"    foreach(target " .. table.concat(targets, " ") .. ")",
			"        target_compile_options(${target} PRIVATE -Wall -Wextra -Wpedantic)",
			"    endforeach()",
			"endif()", "",
		})
		if has_library then
			vim.list_extend(lines, {
				"include(CTest)",
				"if(BUILD_TESTING)",
				"    add_executable(${PROJECT_NAME}_tests tests/test_" .. symbol .. ".c)",
				"    target_link_libraries(${PROJECT_NAME}_tests PRIVATE ${PROJECT_NAME}_lib)",
				"    add_test(NAME ${PROJECT_NAME}_tests COMMAND ${PROJECT_NAME}_tests)",
				"endif()", "",
			})
		end
		files["CMakeLists.txt"] = table.concat(lines, "\n")
	elseif build_system == "make" then
		local lines = {
			"CC ?= clang",
			"CFLAGS ?= -std=c23 -g -O0 -Wall -Wextra -Wpedantic",
			"CPPFLAGS += -Iinclude -Isrc",
			"AR ?= ar",
			"",
		}
		if has_app then
			local sources = has_library and ("src/main.c src/" .. name .. ".c") or "src/main.c"
			vim.list_extend(lines, {
				"TARGET := bin/" .. name,
				"SOURCES := " .. sources,
				"",
				".PHONY: all clean",
				"all: $(TARGET)",
				"",
				"$(TARGET): $(SOURCES)",
				"\tmkdir -p bin",
				"\t$(CC) $(CPPFLAGS) $(CFLAGS) $(SOURCES) -o $@",
				"",
			})
		else
			vim.list_extend(lines, {
				"TARGET := build/lib" .. name .. ".a",
				"OBJECT := build/" .. name .. ".o",
				"",
				".PHONY: all clean",
				"all: $(TARGET)",
				"",
				"$(OBJECT): src/" .. name .. ".c include/" .. header,
				"\tmkdir -p build",
				"\t$(CC) $(CPPFLAGS) $(CFLAGS) -c $< -o $@",
				"",
				"$(TARGET): $(OBJECT)",
				"\t$(AR) rcs $@ $<",
				"",
			})
		end
		vim.list_extend(lines, {
			"clean:",
			"\trm -rf build bin",
			"",
		})
		files["Makefile"] = table.concat(lines, "\n")
	elseif build_system == "shell" then
		local lines = {
			"#!/usr/bin/env bash",
			"set -euo pipefail",
			"",
			'ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"',
			'cd "$ROOT"',
			'CC="${CC:-clang}"',
			'CFLAGS="${CFLAGS:--std=c23 -g -O0 -Wall -Wextra -Wpedantic}"',
			'mkdir -p build',
			"",
		}
		if has_app then
			local sources = has_library and ("src/main.c src/" .. name .. ".c") or "src/main.c"
			vim.list_extend(lines, {
				'mkdir -p bin',
				'$CC $CFLAGS -Iinclude -Isrc ' .. sources .. ' -o "bin/' .. name .. '"',
				"",
			})
		else
			vim.list_extend(lines, {
				'$CC $CFLAGS -Iinclude -Isrc -c "src/' .. name .. '.c" -o "build/' .. name .. '.o"',
				'ar rcs "build/lib' .. name .. '.a" "build/' .. name .. '.o"',
				"",
			})
		end
		files["build.sh"] = table.concat(lines, "\n")
		files["clean.sh"] = table.concat({
			"#!/usr/bin/env bash", "set -euo pipefail",
			'ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"',
			'rm -rf "$ROOT/build" "$ROOT/bin"', "",
		}, "\n")
	end

	local readme = {
		"# " .. name, "",
		"A C23 project generated by YAP.", "",
		"## Project layout", "",
		"- Project type: " .. (project_type == "app_library" and "Application + library" or project_type == "application" and "Application" or "Library"),
		"- Build system: " .. (build_system == "shell" and "Bash build scripts" or build_system == "cmake" and "CMake" or "Make"),
		"",
		"## Build", "",
	}
	if build_system == "shell" then
		vim.list_extend(readme, { "    chmod +x build.sh clean.sh", "    ./build.sh", "" })
	elseif build_system == "cmake" then
		vim.list_extend(readme, { "    cmake -S . -B build -DCMAKE_BUILD_TYPE=Debug", "    cmake --build build", "" })
	else
		vim.list_extend(readme, { "    make", "" })
	end
	if has_app then
		vim.list_extend(readme, { "## Run", "", "    ./bin/" .. name, "" })
	end
	if has_library then
		vim.list_extend(readme, { "## Tests", "", "The generated library includes a small assertion-based test program.", "" })
	end
	vim.list_extend(readme, {
		"## Format and lint", "",
		"    clang-format -i src/*.c include/*.h tests/*.c",
		"    clang-tidy src/*.c -- -Iinclude -std=c23", "",
	})
	files["README.md"] = table.concat(readme, "\n")
	return files
end

function M.create(name, build_system, project_type)
	if type(name) ~= "string" or not name:match("^[%a_][%w_%-]*$") then
		vim.notify("Project name must start with a letter or underscore and contain only letters, numbers, underscores, or hyphens.", vim.log.levels.ERROR)
		return
	end

	build_system = build_system or "cmake"
	project_type = project_type or "app_library"
	if not vim.tbl_contains({ "shell", "cmake", "make" }, build_system)
		or not vim.tbl_contains({ "app_library", "application", "library" }, project_type)
	then
		vim.notify("Invalid project template selection.", vim.log.levels.ERROR)
		return
	end

	local project_dir = vim.fn.getcwd() .. "/" .. name
	if vim.fn.isdirectory(project_dir) == 1 or vim.fn.filereadable(project_dir) == 1 then
		vim.notify("Path already exists: " .. project_dir, vim.log.levels.ERROR)
		return
	end

	local files = make_files(name, build_system, project_type)
	for relative, file_content in pairs(files) do
		local path = project_dir .. "/" .. relative
		vim.fn.mkdir(vim.fs.dirname(path), "p")
		local result = vim.fn.writefile(vim.split(file_content, "\n", { plain = true, trimempty = true }), path)
		if result ~= 0 then
			vim.notify("Failed to write project file: " .. path, vim.log.levels.ERROR)
			return
		end
	end
	if build_system == "shell" then
		vim.fn.setfperm(project_dir .. "/build.sh", "rwxr-xr-x")
		vim.fn.setfperm(project_dir .. "/clean.sh", "rwxr-xr-x")
	end

	local first_file = project_type == "library" and ("src/" .. name .. ".c") or "src/main.c"
	vim.cmd.edit(vim.fn.fnameescape(project_dir .. "/" .. first_file))
	vim.notify("Created " .. name .. " (" .. build_system .. ", " .. project_type .. "): " .. project_dir)
end

local function select_option(prompt, options, callback)
	vim.ui.select(options, { prompt = prompt, format_item = function(item) return item.label end }, function(choice)
		if choice then
			callback(choice)
		end
	end)
end

function M.prompt()
	select_option("Choose a build system:", {
		{ label = "Bash scripts", value = "shell" },
		{ label = "CMake", value = "cmake" },
		{ label = "Makefile", value = "make" },
	}, function(build_choice)
		select_option("Choose a project type:", {
			{ label = "Application + library (default)", value = "app_library" },
			{ label = "Application only", value = "application" },
			{ label = "Library only", value = "library" },
		}, function(type_choice)
			vim.ui.input({ prompt = "Project name: " }, function(name)
				name = name and vim.trim(name) or ""
				if name == "" then
					return
				end
				M.create(name, build_choice.value, type_choice.value)
			end)
		end)
	end)
end

return M
