local M = {}

local function make_files(name)
	local symbol = name:gsub("[^%w_]", "_")
	local guard = name:upper():gsub("[^%w]", "_") .. "_H"
	local header = name .. ".h"

	return {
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
			"add_executable(${PROJECT_NAME}",
			"    src/main.c",
			"    src/" .. name .. ".c",
			")",
			"",
			"target_include_directories(${PROJECT_NAME} PRIVATE include)",
			"",
			"if(CMAKE_C_COMPILER_ID MATCHES \"Clang|GNU\")",
			"    target_compile_options(${PROJECT_NAME} PRIVATE -Wall -Wextra -Wpedantic)",
			"endif()",
			"",
			"set_target_properties(${PROJECT_NAME} PROPERTIES",
			"    RUNTIME_OUTPUT_DIRECTORY \"${CMAKE_BINARY_DIR}/bin\"",
			")",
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
			"    ./build/bin/" .. name, "",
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

	vim.fn.mkdir(project_dir .. "/include", "p")
	vim.fn.mkdir(project_dir .. "/src", "p")
	for relative, content in pairs(make_files(name)) do
		local path = project_dir .. "/" .. relative
		local result = vim.fn.writefile(vim.split(content, "\n", { plain = true, trimempty = true }), path)
		if result ~= 0 then
			vim.notify("Failed to write project file: " .. path, vim.log.levels.ERROR)
			return
		end
	end

	vim.cmd.edit(vim.fn.fnameescape(project_dir .. "/src/main.c"))
	vim.notify("Created C23 + CMake project: " .. project_dir)
end

return M
