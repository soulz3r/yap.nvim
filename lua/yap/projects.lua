-- lua/soul/core/projects.lua
local M = {}

local paths = require("yap.config")
local registry = require("yap.project_registry")
local makefile = require("yap.makefile")
local output = require("yap.project_output")

local root_markers = {
	".yap/project.json",
	"build.sh",
	"build.bat",
	"build_all.sh",
	"build_all.bat",
	"compile_commands.json",
	"compile_flags.txt",
	"CMakeLists.txt",
	"meson.build",
	"GNUmakefile",
	"makefile",
	"Makefile",
	"build.ninja",
}

local active_job
local last_runs = {}
local output_width

local function run_records_path()
	local directory = vim.fn.stdpath("data") .. "/yap/project-runs"
	vim.fn.mkdir(directory, "p")

	local platform = paths.is_windows and "windows" or "unix"
	return directory .. "/" .. platform .. ".json"
end

local function load_run_records()
	local path = run_records_path()

	if vim.fn.filereadable(path) ~= 1 then
		local platform = paths.is_windows and "windows" or "unix"
		local legacy = vim.fn.stdpath("data") .. "/soul/project-runs/" .. platform .. ".json"
		if vim.fn.filereadable(legacy) == 1 then path = legacy else return {} end
	end

	local lines = vim.fn.readfile(path)
	if #lines == 0 then
		return {}
	end

	local ok, saved = pcall(vim.json.decode, table.concat(lines, "\n"))
	if not ok or type(saved) ~= "table" then
		return {}
	end

	-- Migrate the previous single-project record format.
	if type(saved.file) == "string" and type(saved.root) == "string" then
		return {
			[vim.fs.normalize(saved.root)] = saved,
		}
	end

	return saved
end

local function save_run_records()
	local ok, encoded = pcall(vim.json.encode, last_runs)
	if not ok then
		return false
	end

	return vim.fn.writefile({ encoded }, run_records_path()) == 0
end

last_runs = load_run_records()

local function build_directory(root)
	local config = require("yap.project_config").load(root)
	return vim.fs.normalize(vim.fs.joinpath(root, (config and config.build_directory) or "build"))
end

local function registered_project_root(path)
  local path_real = vim.uv.fs_realpath(path) or vim.fs.normalize(path)
  if paths.is_windows then path_real = path_real:lower() end

  local best
  for _, entry in ipairs(registry.list()) do
    local candidate = vim.uv.fs_realpath(entry.root) or entry.root
    candidate = vim.fs.normalize(candidate)
    local comparable = paths.is_windows and candidate:lower() or candidate
    local relative = vim.fs.relpath(comparable, path_real)
    if relative == "." or (relative and relative ~= ".." and not relative:match("^%.%.[/\\]")) then
      if not best or #candidate > #best then best = candidate end
    end
  end
  return best
end

local function project_root(path)
	if path == nil or path == "" then
		local buffer_path = vim.api.nvim_buf_get_name(0)
		path = buffer_path ~= "" and not buffer_path:match("^%a[%w+.-]*://") and buffer_path or vim.fn.getcwd()
	end
	path = vim.fn.fnamemodify(path, ":p")

	if vim.fn.isdirectory(path) ~= 1 then
		path = vim.fs.dirname(path)
	end

	local root = vim.fs.root(path, root_markers)
	local registered = registered_project_root(path)
	if registered then
		local marker_root = root and (vim.uv.fs_realpath(root) or root) or nil
		local relative = marker_root and vim.fs.relpath(marker_root, registered) or nil
		if not root or (relative and relative ~= "." and relative ~= ".." and not relative:match("^%.%.[/\\]")) then
			root = registered
		end
	end
	root = root or path
	if vim.fs.basename(root) == ".yap" and vim.fn.filereadable(root .. "/project.json") == 1 then
		root = vim.fs.dirname(root)
	end

	-- A generated Ninja file inside build/ is not the source project root.
	if vim.fs.basename(root) == "build" and vim.fn.filereadable(root .. "/build.ninja") == 1 then
		local parent = vim.fs.dirname(root)
		for _, marker in ipairs(root_markers) do
			if vim.fn.isdirectory(parent .. "/" .. marker) == 1
				or vim.fn.filereadable(parent .. "/" .. marker) == 1
			then
				return parent
			end
		end
	end

	return root
end

local function path_is_within(root, candidate)
  local root_real = vim.uv.fs_realpath(root) or vim.fs.normalize(vim.fn.fnamemodify(root, ":p"))
  local candidate_real = vim.uv.fs_realpath(candidate)
  if not candidate_real then return false end
  root_real, candidate_real = vim.fs.normalize(root_real), vim.fs.normalize(candidate_real)
  if paths.is_windows then root_real, candidate_real = root_real:lower(), candidate_real:lower() end
  local relative = vim.fs.relpath(root_real, candidate_real)
  return relative == "." or (relative ~= nil and relative ~= ".." and not relative:match("^%.%.[/\\\\]"))
end

local function stop_active_job()
	if not active_job then
		return false
	end

	local job = active_job
	local stopped = vim.fn.jobstop(job)

	if stopped > 0 then
		return true
	end

	active_job = nil
	return false
end

output.configure(paths, stop_active_job)

local function list_build_scripts(root)
	local patterns = paths.is_windows and { "build*.bat", "build*.sh" } or { "build*.sh" }
	local found = {}

	for _, pattern in ipairs(patterns) do
		for _, file in ipairs(vim.fn.globpath(root, pattern, false, true)) do
			if vim.fn.filereadable(file) == 1 then
				found[#found + 1] = vim.fn.fnamemodify(file, ":t")
			end
		end
	end

	table.sort(found)
	return found
end

local function build_script(root, selected)
	if selected and vim.fn.filereadable(root .. "/" .. selected) == 1 then
		return selected
	end

	local scripts = paths.is_windows
		and { "build_all.bat", "build.bat", "build_all.sh", "build.sh" }
		or { "build_all.sh", "build.sh" }

	for _, name in ipairs(scripts) do
		if vim.fn.filereadable(root .. "/" .. name) == 1 then
			return name
		end
	end
end

local function clean_script(root)
	local scripts = paths.is_windows
		and { "clean_all.bat", "clean.bat", "clean_all.sh", "clean.sh" }
		or { "clean_all.sh", "clean.sh" }

	for _, name in ipairs(scripts) do
		if vim.fn.filereadable(root .. "/" .. name) == 1 then
			return name
		end
	end
end

local function script_command(script)
	if script:match("%.bat$") then
		local cmd = vim.fn.exepath("cmd.exe")
		if cmd == "" then
			cmd = "cmd.exe"
		end

		return { cmd, "/d", "/c", "call", script }
	end

	local shell = vim.fn.exepath("bash")
	if shell == "" then
		shell = vim.fn.exepath("sh")
	end

	if shell == "" then
		return nil
	end

	return { shell, "./" .. script }
end

local function run_command(command, root, append, callback, output_label, options)
	if active_job and vim.fn.jobwait({ active_job }, 0)[1] == -1 then
		append({ "", "Another project process is already running.", "Stop it before starting another." })
		return false
	end
	active_job = nil
	append({ "", "Command: " .. table.concat(command, " "), output.separator(output_label or "PROCESS OUTPUT") })
	local started_at = vim.uv.hrtime()
	local pending = { stdout = "", stderr = "" }
	local function consume(stream, data, flush)
		if not data or #data == 0 then return end
		if flush and pending[stream] == "" then return end
		local lines = vim.deepcopy(data)
		if not flush and lines[#lines] == "" then table.remove(lines) end
		if #lines == 0 then return end
		lines[1] = pending[stream] .. (lines[1] or "")
		pending[stream] = ""
		if not flush and data[#data] ~= "" then pending[stream] = table.remove(lines) end
		if #lines > 0 then append(lines) end
	end
	local job = vim.fn.jobstart(command, {
		cwd = root, env = options and options.env or nil,
		stdout_buffered = false, stderr_buffered = false,
		on_stdout = function(_, data) vim.schedule(function() consume("stdout", data, false) end) end,
		on_stderr = function(_, data) vim.schedule(function() consume("stderr", data, false) end) end,
		on_exit = function(job_id, code)
			vim.schedule(function()
				consume("stdout", { pending.stdout }, true)
				consume("stderr", { pending.stderr }, true)
				if active_job == job_id then active_job = nil end
				local exit_code = tonumber(code) or -1
				callback(exit_code, (vim.uv.hrtime() - started_at) / 1000000000)
			end)
		end,
	})
	if job <= 0 then append({ "Could not start process. jobstart returned " .. job }); return false end
	active_job = job
	return true
end

local function get_build_command(root, append, selected_script, forced_system)
	local config = require("yap.project_config").load(root) or {}
	local preferred = forced_system or config.build_system
	local script = (not preferred or preferred == "shell") and build_script(root, selected_script) or nil
	if script then
		local command = script_command(script)
		if not command then
			append({ "", "No sh or bash executable was found to run " .. script })
			return nil
		end
		append({
			"Action: Compile project",
			"Build system: Shell script",
			"Build script: " .. script,
		})
		return command, "build"
	end

	if (not preferred or preferred == "cmake") and vim.fn.filereadable(root .. "/CMakeLists.txt") == 1 then
		local cmake = vim.fn.exepath("cmake")
		if cmake == "" then
			append({ "", "This project uses CMake, but CMake is not installed or available in PATH." })
			return nil
		end

		local build_dir = build_directory(root)
		if vim.fn.filereadable(build_dir .. "/CMakeCache.txt") ~= 1 then
			append({
				"Action: Configure CMake project",
				"Build system: CMake",
				"Build directory: " .. build_dir,
			})
			local command = {
				cmake, "-S", root, "-B", build_dir,
				"-DCMAKE_BUILD_TYPE=Debug",
				"-DCMAKE_EXPORT_COMPILE_COMMANDS=ON",
			}
			if vim.fn.exepath("ninja") ~= "" then vim.list_extend(command, { "-G", "Ninja" }) end
			return command, "configure"
		end

		append({ "Action: Compile project", "Build system: CMake", "Build directory: " .. build_dir })
		return { cmake, "--build", build_dir, "--parallel" }, "build"
	end

	if (not preferred or preferred == "meson") and vim.fn.filereadable(root .. "/meson.build") == 1 then
		local meson = vim.fn.exepath("meson")
		if meson == "" then
			append({ "", "This project uses Meson, but meson is not installed or available in PATH." })
			return nil
		end

		local build_dir = build_directory(root)
		if vim.fn.filereadable(build_dir .. "/meson-private/coredata.dat") ~= 1 then
			append({ "Action: Configure Meson project", "Build system: Meson", "Build directory: " .. build_dir })
			return { meson, "setup", build_dir, root }, "configure"
		end
		append({ "Action: Compile project", "Build system: Meson", "Build directory: " .. build_dir })
		return { meson, "compile", "-C", build_dir }, "build"
	end

	if (not preferred or preferred == "make") and makefile.find(root) then
		local make = vim.fn.exepath("make")
		if make == "" then make = vim.fn.exepath("gmake") end
		if make == "" then
			append({ "", "This project has a Makefile, but make is not installed or available in PATH." })
			return nil
		end
		append({ "Action: Compile project", "Build system: Make", "Build file: " .. vim.fn.fnamemodify(makefile.find(root), ":t") })
		return { make, "-j" }, "build"
	end

	local configured_ninja = build_directory(root) .. "/build.ninja"
	local ninja_file = (not preferred or preferred == "ninja") and (
		vim.fn.filereadable(root .. "/build.ninja") == 1 and root .. "/build.ninja"
		or (vim.fn.filereadable(configured_ninja) == 1 and configured_ninja)
	) or nil
	if ninja_file then
		local ninja = vim.fn.exepath("ninja")
		if ninja == "" then
			append({ "", "This project uses Ninja, but ninja is not installed or available in PATH." })
			return nil
		end
		local build_dir = vim.fs.dirname(ninja_file)
		append({ "Action: Compile project", "Build system: Ninja", "Build file: " .. ninja_file })
		return build_dir == root and { ninja } or { ninja, "-C", build_dir }, "build"
	end

	append({
		"",
		"No build configuration detected.",
		"YAP supports shell scripts, CMake, Meson, Makefiles, and Ninja.",
		"Add a build script, CMakeLists.txt, meson.build, Makefile, or build.ninja to the project root.",
	})
	return nil
end

local function build_configurations(root)
  local cache = vim.fs.joinpath(build_directory(root), "CMakeCache.txt")
  local configurations = {}
  if vim.fn.filereadable(cache) == 1 then
    for _, line in ipairs(vim.fn.readfile(cache)) do
      local values = line:match("^CMAKE_CONFIGURATION_TYPES:[^=]*=(.*)$")
      local build_type = line:match("^CMAKE_BUILD_TYPE:[^=]*=(.*)$")
      if values and values ~= "" then
        for value in values:gmatch("[^;]+") do configurations[#configurations + 1] = value end
      elseif build_type and build_type ~= "" then
        configurations[#configurations + 1] = build_type
      end
    end
  end
  if #configurations == 0 and paths.is_windows then
    configurations = { "Debug", "Release", "RelWithDebInfo", "MinSizeRel" }
  end
  return configurations
end

local function executable_directories(root)
  local build = build_directory(root)
  local directories = { root, root .. "/bin", build .. "/bin", build }
  for _, configuration in ipairs(build_configurations(root)) do
    directories[#directories + 1] = build .. "/bin/" .. configuration
    directories[#directories + 1] = build .. "/" .. configuration .. "/bin"
    directories[#directories + 1] = build .. "/" .. configuration
  end
  return directories
end

local function binary_directories(root)
  local build = build_directory(root)
  local directories = { root .. "/bin", build .. "/bin" }
  for _, configuration in ipairs(build_configurations(root)) do
    directories[#directories + 1] = build .. "/bin/" .. configuration
    directories[#directories + 1] = build .. "/" .. configuration .. "/bin"
    directories[#directories + 1] = build .. "/" .. configuration
  end
  return directories
end

local function find_project_executable(root)
	local config = require("yap.project_config").load(root)
	if config and config.executable and config.executable ~= "" then
		local configured = vim.fs.normalize(vim.fs.joinpath(root, config.executable))
		if vim.fn.filereadable(configured) == 1 then return configured end
	end
	local name = vim.fn.fnamemodify(root, ":t")
	local suffix = paths.is_windows and ".exe" or ""
	for _, executable_name in ipairs({ name, name .. "_testbed" }) do
		for _, directory in ipairs(executable_directories(root)) do
			local executable = vim.fs.joinpath(directory, executable_name .. suffix)
			if vim.fn.filereadable(executable) == 1 then return executable end
		end
	end
end

local function find_bin_executables(root)
	local found, seen, seen_names = {}, {}, {}
	for _, directory in ipairs(binary_directories(root)) do
		local ok, iterator, state, control = pcall(vim.fs.dir, directory)
		if ok and iterator then
			for name, kind in iterator, state, control do
				if kind == "file" then
					local file = vim.fs.joinpath(directory, name)
					local valid = paths.is_windows
						and name:lower():match("%.exe$") ~= nil
						or (not paths.is_windows and vim.fn.executable(file) == 1)
					local name_key = paths.is_windows and name:lower() or name
					if valid and not seen[file] and not seen_names[name_key] then
						found[#found + 1] = file
						seen[file], seen_names[name_key] = true, true
					end
				end
			end
		end
	end
	table.sort(found)
	return found
end

local function launch(file, root, append, args)
	file = vim.fs.normalize(vim.fn.fnamemodify(file, ":p"))
	root = vim.fs.normalize(vim.fn.fnamemodify(root, ":p"))

	local state = {
		file = file,
		root = root,
		args = vim.deepcopy(args or {}),
		last_run = os.time(),
	}

	append({
		"",
		"Action: Run project executable",
		"Executable: " .. vim.fn.fnamemodify(file, ":t"),
		"Path: " .. file,
		"Arguments: " .. (#(args or {}) > 0 and table.concat(args, " ") or "(none)"),
	})

	local command = { file }
	vim.list_extend(command, args or {})

	local started = run_command(command, root, append, function(code, elapsed)
		append(output.result_lines(code == 0, code, elapsed, "EXECUTION"))
	end, "OUTPUT")

	if started then
		last_runs[vim.fs.normalize(root)] = state
		save_run_records()
		registry.update(root, {
			last_executable = file,
			last_args = vim.deepcopy(args or {}),
			last_run = os.time(),
		})
	end
end

local function build(root, append, callback, selected_script, forced_system)
	local command, action = get_build_command(root, append, selected_script, forced_system)
	if not command then
		callback(false)
		return
	end
	local config = require("yap.project_config").load(root) or {}
	local options = config.compiler and config.compiler ~= "" and { env = { CC = config.compiler } } or nil

	local started = run_command(command, root, append, function(code, elapsed)
		append(output.result_lines(code == 0, code, elapsed, action == "configure" and "CONFIGURATION" or "BUILD"))
		if code == 0 and action == "configure" then
			build(root, append, callback, selected_script, forced_system)
			return
		end
		callback(code == 0)
	end, "OUTPUT", options)
	if not started then callback(false) end
end

local function clean(root, append, callback, forced_system)
	local config = require("yap.project_config").load(root) or {}
	local preferred = forced_system or config.build_system
	local script = (not preferred or preferred == "shell") and clean_script(root) or nil
	local command
	if script then
		command = script_command(script)
		append({ "Action: Remove generated build artifacts", "Clean script: " .. script })
	elseif (not preferred or preferred == "cmake") and vim.fn.filereadable(root .. "/CMakeLists.txt") == 1
		and vim.fn.filereadable(build_directory(root) .. "/CMakeCache.txt") == 1
	then
		local cmake = vim.fn.exepath("cmake")
		if cmake ~= "" then
			command = { cmake, "--build", build_directory(root), "--target", "clean" }
			append({ "Action: Remove generated build artifacts", "Build system: CMake" })
		end
	elseif (not preferred or preferred == "meson") and vim.fn.filereadable(root .. "/meson.build") == 1
		and vim.fn.filereadable(build_directory(root) .. "/meson-private/coredata.dat") == 1
	then
		local meson = vim.fn.exepath("meson")
		if meson ~= "" then
			command = { meson, "compile", "-C", build_directory(root), "--clean" }
			append({ "Action: Remove generated build artifacts", "Build system: Meson" })
		end
	elseif (not preferred or preferred == "make") and makefile.find(root) then
		local make = vim.fn.exepath("make")
		if make == "" then make = vim.fn.exepath("gmake") end
		if make ~= "" then
			command = { make, "clean" }
			append({ "Action: Remove generated build artifacts", "Build system: Make" })
		end
	elseif (not preferred or preferred == "ninja") and (
		vim.fn.filereadable(root .. "/build.ninja") == 1
		or vim.fn.filereadable(build_directory(root) .. "/build.ninja") == 1
	)
	then
		local ninja = vim.fn.exepath("ninja")
		if ninja ~= "" then
			local build_dir = vim.fn.filereadable(root .. "/build.ninja") == 1 and root or build_directory(root)
			command = build_dir == root and { ninja, "-t", "clean" }
				or { ninja, "-C", build_dir, "-t", "clean" }
			append({ "Action: Remove generated build artifacts", "Build system: Ninja" })
		end
	end

	if not command then
		append({ "", "No clean operation is available for this project." })
		callback(false, false)
		return
	end

	local started = run_command(command, root, append, function(code, elapsed)
		append(output.result_lines(code == 0, code, elapsed, "CLEAN"))
		callback(code == 0, true)
	end, "OUTPUT")
	if not started then callback(false, true) end
end

function M.stop()
	if not stop_active_job() then vim.notify("No project process is running.", vim.log.levels.INFO) end
end

function M.run_task(task, path)
  if type(task) ~= "table" or type(task.command) ~= "string" or vim.trim(task.command) == "" then
		return vim.notify("Invalid YAP task: a command is required", vim.log.levels.ERROR)
	end
  if task.cwd ~= nil and type(task.cwd) ~= "string" then
    return vim.notify("Task working directory must be a string", vim.log.levels.ERROR)
  end
  local root = project_root(path)
  local cwd = root
  if type(task.cwd) == "string" and task.cwd ~= "" then
		cwd = vim.fs.normalize(vim.fs.joinpath(root, task.cwd))
		if vim.fn.isdirectory(cwd) ~= 1 or not path_is_within(root, cwd) then
			return vim.notify("Task working directory must resolve inside the project", vim.log.levels.ERROR)
		end
	end
  if task.args ~= nil then
    if type(task.args) ~= "table" then return vim.notify("Task arguments must be an array", vim.log.levels.ERROR) end
    local count, maximum = 0, 0
    for index, arg in pairs(task.args) do
      if type(index) ~= "number" or index < 1 or index % 1 ~= 0 then
        return vim.notify("Task arguments must be a dense array", vim.log.levels.ERROR)
      end
      if type(arg) ~= "string" then return vim.notify("Task arguments must contain only strings", vim.log.levels.ERROR) end
      count, maximum = count + 1, math.max(maximum, index)
    end
    if count ~= maximum then return vim.notify("Task arguments must not contain missing entries", vim.log.levels.ERROR) end
  end
  if task.env ~= nil then
    if type(task.env) ~= "table" then return vim.notify("Task environment must be a table", vim.log.levels.ERROR) end
    for key, value in pairs(task.env) do
      if type(key) ~= "string" or type(value) ~= "string" then return vim.notify("Task environment must contain strings", vim.log.levels.ERROR) end
    end
  end
  local command = { task.command }
  for _, arg in ipairs(task.args or {}) do
		if type(arg) ~= "string" then return vim.notify("Task arguments must be strings", vim.log.levels.ERROR) end
		command[#command + 1] = arg
	end
	local append = output.open(root, task.label or task.name or "Run Task", "TASK")
	append({ "Task: " .. (task.label or task.name or task.command), "Directory: " .. cwd })
	run_command(command, cwd, append, function(code, elapsed)
		append(output.result_lines(code == 0, code, elapsed, "TASK"))
	end, "TASK OUTPUT", { env = task.env })
end

function M.configure(path, callback)
	local root = project_root(path)
	if vim.fn.filereadable(root .. "/CMakeLists.txt") ~= 1 then
		return vim.notify("No CMakeLists.txt found in the current project", vim.log.levels.WARN)
	end
	local cmake = vim.fn.exepath("cmake")
	if cmake == "" then return vim.notify("cmake is not installed or available in PATH", vim.log.levels.ERROR) end
	local directory = build_directory(root)
	local command = { cmake, "-S", root, "-B", directory, "-DCMAKE_BUILD_TYPE=Debug", "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON" }
	if vim.fn.exepath("ninja") ~= "" and vim.fn.filereadable(directory .. "/CMakeCache.txt") ~= 1 then
		vim.list_extend(command, { "-G", "Ninja" })
	end
	local append = output.open(root, "Configure CMake", "CONFIGURATION")
	append({ "Build system: CMake", "Build directory: " .. directory })
	local config = require("yap.project_config").load(root) or {}
	local options = config.compiler and config.compiler ~= "" and { env = { CC = config.compiler } } or nil
	run_command(command, root, append, function(code, elapsed)
		append(output.result_lines(code == 0, code, elapsed, "CONFIGURATION"))
		if callback then callback(code == 0) end
	end, "CONFIGURE OUTPUT", options)
end

function M.build(path, selected_script, callback)
	local root = project_root(path)
	local append = output.open(root, "Build Project", "BUILD")

	build(root, append, function(ok)
		if callback then callback(ok) end
	end, selected_script)
end

function M.build_cmake(path, callback)
  local root = project_root(path)
  if vim.fn.filereadable(vim.fs.joinpath(root, "CMakeLists.txt")) ~= 1 then
    return vim.notify("No CMakeLists.txt found in the current project.", vim.log.levels.WARN, { title = "YAP CMake" })
  end
  local append = output.open(root, "Build CMake Project", "BUILD")
  build(root, append, function(ok)
    if callback then callback(ok) end
  end, nil, "cmake")
end

local function format_arguments(args)
  local values = {}
  for _, value in ipairs(args or {}) do
    if value == "" or value:find("[%s\\\"']") then
      values[#values + 1] = '"' .. value:gsub("\\\\", "\\\\\\\\"):gsub('"', '\\\\"') .. '"'
    else
      values[#values + 1] = value
    end
  end
  return table.concat(values, " ")
end

function M.run_cmake(path, args)
  local root = project_root(path)
  if vim.fn.filereadable(vim.fs.joinpath(root, "CMakeLists.txt")) ~= 1 then
    return vim.notify("No CMakeLists.txt found in the current project.", vim.log.levels.WARN, { title = "YAP CMake" })
  end
  if args == nil then
    local metadata = registry.get(root) or {}
    return vim.ui.input({ prompt = "CMake program arguments: ", default = format_arguments(metadata.last_args) }, function(value)
      if value == nil then return end
      local parsed, err = M.parse_args(value)
      if not parsed then
        return vim.notify(err, vim.log.levels.ERROR, { title = "YAP CMake" })
      end
      require("yap.project_registry").update(root, { last_args = vim.deepcopy(parsed) })
      M.run_cmake(root, parsed)
    end)
  end
  local append = output.open(root, "Run CMake Executable", "BUILD")
  build(root, append, function(ok)
    if not ok then return end
    local executable = find_project_executable(root)
    local available = find_bin_executables(root)
    if not executable and #available == 1 then executable = available[1] end
    if not executable then
      append({
        "", "No CMake-built executable was found in the project output directories.",
        "This may be a library-only project. Use the CMake Build action instead of Run.",
      })
      if #available > 1 then
        append({ "Multiple executables found. Use the project executable picker:" })
        for _, file in ipairs(available) do append({ "  " .. vim.fn.fnamemodify(file, ":t") }) end
      end
      return
    end
    append({ "", output.separator("EXECUTION") })
    launch(executable, root, append, args or {})
  end, nil, "cmake")
end

function M.clean_cmake(path)
  local root = project_root(path)
  local append = output.open(root, "Clean CMake Project", "CLEAN")
  clean(root, append, function(ok, found)
    if not found then
      vim.notify("CMake has no configured build directory to clean. Configure the project first.", vim.log.levels.INFO, { title = "YAP CMake" })
    end
  end, "cmake")
end

function M.clean(path)
	local root = project_root(path)
	local append = output.open(root, "Clean Project", "CLEAN")

	clean(root, append, function(ok, found)
		if not found then
			vim.notify("No clean script found for this project.", vim.log.levels.WARN)
		end
	end)
end

function M.rebuild(path)
	local root = project_root(path)
	local append = output.open(root, "Rebuild Project", "CLEAN")

	clean(root, append, function(ok, found)
		if found and not ok then
			return
		end

		append({ "", output.separator("BUILD") })
		build(root, append, function() end)
	end)
end

function M.run(path, args, selected_script)
	local root = project_root(path)
	local append = output.open(root, "Run Executable", "BUILD")

	build(root, append, function(ok)
		if not ok then
			return
		end

		local executable = find_project_executable(root)
		local available = find_bin_executables(root)

		if not executable and #available == 1 then
			executable = available[1]
		end

		if not executable then
			append({
				"",
				"No executable was found in the project output directories.",
				"This may be a library-only project. Use the Build action instead of Run.",
			})

			if #available > 1 then
				append({ "Multiple executables found. Use <leader>pe to select one:" })
				for _, file in ipairs(available) do
					append({ "  " .. vim.fn.fnamemodify(file, ":t") })
				end
			end

			return
		end

		append({ "", output.separator("EXECUTION") })
		launch(executable, root, append, args)
	end, selected_script)
end

local function parse_args(input)
	local args = {}
	local current = {}
	local quote = nil
	local escaped = false
	local token_started = false

	for i = 1, #input do
		local char = input:sub(i, i)

		if escaped then
			current[#current + 1] = char
			escaped = false
		elseif char == "\\" and quote ~= "'" then
			local next_char = input:sub(i + 1, i + 1)

			if next_char == '"' or next_char == "'" or next_char == "\\" or next_char:match("%s") then
				escaped = true
				token_started = true
			else
				current[#current + 1] = char
				token_started = true
			end
		elseif quote then
			if char == quote then
				quote = nil
			else
				current[#current + 1] = char
			end
			token_started = true
		elseif char == "'" or char == '"' then
			quote = char
			token_started = true
		elseif char:match("%s") then
			if token_started then
				args[#args + 1] = table.concat(current)
				current = {}
				token_started = false
			end
		else
			current[#current + 1] = char
			token_started = true
		end
	end

	if escaped then
		current[#current + 1] = "\\"
	end

	if quote then
		return nil, "Unclosed quote in arguments."
	end

	if token_started then
		args[#args + 1] = table.concat(current)
	end

	return args
end

local function detect_build_system(path)
	local root = project_root(path)
	local config = require("yap.project_config").load(root) or {}
	local preferred = config.build_system
	local function available(system)
		if system == "shell" then return #list_build_scripts(root) > 0 end
		if system == "cmake" then return vim.fn.filereadable(root .. "/CMakeLists.txt") == 1 end
		if system == "meson" then return vim.fn.filereadable(root .. "/meson.build") == 1 end
		if system == "make" then return makefile.find(root) ~= nil end
		if system == "ninja" then
			return vim.fn.filereadable(root .. "/build.ninja") == 1
				or vim.fn.filereadable(build_directory(root) .. "/build.ninja") == 1
		end
		return false
	end
	if preferred then return available(preferred) and preferred or nil, root end
	for _, system in ipairs({ "shell", "cmake", "meson", "make", "ninja" }) do
		if available(system) then return system, root end
	end
	return nil, root
end

function M.detect_build_system(path)
	return detect_build_system(path)
end

function M.get_root(path)
	return project_root(path)
end

function M.list_build_scripts(path)
	local root = project_root(path)
	return root, list_build_scripts(root)
end

function M.list_executables(path)
	local root = project_root(path)
	return root, find_bin_executables(root)
end

function M.project_executable(path)
	local root = project_root(path)
	local executable = find_project_executable(root)

	if executable then
		return executable
	end

	local available = find_bin_executables(root)
	if #available == 1 then
		return available[1]
	end

	local name = vim.fn.fnamemodify(root, ":t")
	if vim.fn.isdirectory(root .. "/engine") == 1 and vim.fn.isdirectory(root .. "/testbed") == 1 then
		name = name .. "_testbed"
	end

	return root .. "/bin/" .. name .. (paths.is_windows and ".exe" or "")
end

function M.parse_args(input)
	return parse_args(input)
end

function M.run_binary(file, root, args)
	local append = output.open(root, "Run Executable", "EXECUTION")
	launch(file, root, append, args)
end

function M.rerun(path)
	local previous
	local selected_root = path and project_root(path) or nil
	for root, run in pairs(last_runs) do
		local recorded_root = vim.fs.normalize(root)
		local wanted_root = selected_root and vim.fs.normalize(selected_root) or nil
		if paths.is_windows then
			recorded_root = recorded_root:lower()
			if wanted_root then wanted_root = wanted_root:lower() end
		end
		local matches_root = not wanted_root or recorded_root == wanted_root
		if matches_root and type(run) == "table" then
			local metadata = registry.get(root) or {}
			local timestamp = run.last_run or metadata.last_run or 0
			if not previous or timestamp > previous.last_run then
				previous = vim.deepcopy(run)
				previous.last_run = timestamp
			end
		end
	end
	if not previous then
		vim.notify("No previous project execution was recorded.", vim.log.levels.INFO)
		return
	end
	if vim.fn.isdirectory(previous.root) ~= 1 then
		vim.notify("The last-run project directory no longer exists.", vim.log.levels.WARN)
		return
	end
	local executable_valid = vim.fn.filereadable(previous.file) == 1
	if executable_valid and not paths.is_windows then executable_valid = vim.fn.executable(previous.file) == 1 end
	if not executable_valid then
		vim.notify("The last-run executable is missing or is not executable. Build the project again.", vim.log.levels.WARN)
		return
	end
	M.run_binary(previous.file, previous.root, previous.args)
end

return M
