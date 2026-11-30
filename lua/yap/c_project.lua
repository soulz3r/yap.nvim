local M = {}

local function make_files(name)
	local symbol = name:gsub("[^%w_]", "_")
	local guard = name:upper():gsub("[^%w]", "_") .. "_H"
	local header = name .. ".h"

	return {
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
			"-std=c23",
			"-g",
			"-O0",
			"-Wall",
			"-Wextra",
			"-Wpedantic",
			"-Iinclude",
			"-Isrc",
			"",
		}, "\n"),
		["CMakeLists.txt"] = table.concat({
			"cmake_minimum_required(VERSION 3.21)",
			"",
			"project(" .. name .. " VERSION 0.1.0 LANGUAGES C)",
			"",
			"set(CMAKE_C_STANDARD 23)",
			"set(CMAKE_C_STANDARD_REQUIRED ON)",
			"set(CMAKE_C_EXTENSIONS OFF)",
			"set(CMAKE_EXPORT_COMPILE_COMMANDS ON)",
			"",
			"add_library(${PROJECT_NAME}_lib",
			"    src/" .. name .. ".c",
			")",
			"",
			"target_include_directories(${PROJECT_NAME}_lib PUBLIC include)",
			"",
			"add_executable(${PROJECT_NAME}",
			"    src/main.c",
			")",
			"",
			"target_link_libraries(${PROJECT_NAME} PRIVATE ${PROJECT_NAME}_lib)",
			"",
			"set_target_properties(${PROJECT_NAME} PROPERTIES",
			"    RUNTIME_OUTPUT_DIRECTORY \"${CMAKE_BINARY_DIR}/bin\"",
			")",
			"",
			"if(CMAKE_C_COMPILER_ID MATCHES \"Clang|GNU\")",
			"    foreach(target ${PROJECT_NAME}_lib ${PROJECT_NAME})",
			"        target_compile_options(${target} PRIVATE -Wall -Wextra -Wpedantic)",
			"    endforeach()",
			"endif()",
			"",
			"include(CTest)",
			"if(BUILD_TESTING)",
			"    add_executable(${PROJECT_NAME}_tests tests/test_" .. symbol .. ".c)",
			"    target_link_libraries(${PROJECT_NAME}_tests PRIVATE ${PROJECT_NAME}_lib)",
			"    add_test(NAME ${PROJECT_NAME}_tests COMMAND ${PROJECT_NAME}_tests)",
			"endif()",
			"",
		}, "\n"),
		[".gitignore"] = table.concat({
			"build/", "cmake-build-*/", "CMakeFiles/", "CMakeCache.txt",
			"cmake_install.cmake", "compile_commands.json", "",
		}, "\n"),
		["README.md"] = table.concat({
			"# " .. name, "", "A small C23 project built with CMake.", "",
			"## Build", "", "    cmake -S . -B build -DCMAKE_BUILD_TYPE=Debug",
			"    cmake --build build", "", "## Run", "",
			"    ./build/bin/" .. name, "", "## Test", "",
			"    ctest --test-dir build --output-on-failure", "",
			"## Format and lint", "",
			"    clang-format -i src/*.c include/*.h tests/*.c",
			"    clang-tidy src/*.c -- -Iinclude -std=c23", "",
		}, "\n"),
		["include/" .. header] = table.concat({
			"#ifndef " .. guard, "#define " .. guard, "",
			"int " .. symbol .. "_run(void);", "",
			"#endif /* " .. guard .. " */", "",
		}, "\n"),
		["src/main.c"] = table.concat({
			'#include "' .. header .. '"', "", "int main(void)", "{",
			"    return " .. symbol .. "_run();", "}", "",
		}, "\n"),
		["src/" .. name .. ".c"] = table.concat({
			'#include "' .. header .. '"', "", "#include <stdio.h>", "",
			"int " .. symbol .. "_run(void)", "{",
			'    puts("Hello from ' .. name .. '!");', "    return 0;", "}", "",
		}, "\n"),
		["tests/test_" .. symbol .. ".c"] = table.concat({
			'#include "' .. header .. '"', "",
			"#include <assert.h>", "",
			"int main(void)", "{",
			"    assert(" .. symbol .. "_run() == 0);",
			"    return 0;", "}", "",
		}, "\n"),
	}
end

function M.create(name)
	if type(name) ~= "string" or not name:match("^[%a_][%w_%-]*$") then
		vim.notify("Usage: :CNewProject project_name (must start with a letter or underscore)", vim.log.levels.ERROR)
		return
	end

	local project_dir = vim.fn.getcwd() .. "/" .. name
	if vim.fn.isdirectory(project_dir) == 1 or vim.fn.filereadable(project_dir) == 1 then
		vim.notify("Path already exists: " .. project_dir, vim.log.levels.ERROR)
		return
	end

	for _, directory in ipairs({ "include", "src", "tests" }) do
		vim.fn.mkdir(project_dir .. "/" .. directory, "p")
	end

	for relative, file_content in pairs(make_files(name)) do
		local path = project_dir .. "/" .. relative
		local result = vim.fn.writefile(vim.split(file_content, "\n", { plain = true, trimempty = true }), path)
		if result ~= 0 then
			vim.notify("Failed to write project file: " .. path, vim.log.levels.ERROR)
			return
		end
	end

	vim.cmd.edit(vim.fn.fnameescape(project_dir .. "/src/main.c"))
	vim.notify("Created C23 + CMake project: " .. project_dir)
end

return M
