local M = {}

local function map_opts(desc)
	return { desc = desc, silent = true, noremap = true }
end

function M.setup(opts)
	opts = opts or {}
	local telescope = require("telescope")
	local actions = require("telescope.actions")
	local action_state = require("telescope.actions.state")
	local finders = require("telescope.finders")
	local pickers = require("telescope.pickers")
	local conf = require("telescope.config").values
	local themes = require("telescope.themes")
	local function dropdown_theme()
		return themes.get_dropdown({
			width = 0.68,
			height = 0.72,
			previewer = false,
		})
	end
	local projects = require("yap.projects")
	local registry = require("yap.project_registry")

	local function normalize_path(path)
		local normalized = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))

		if vim.fn.has("win32") == 1 then
			normalized = normalized:lower()
		end

		return normalized
	end

	local function argument_history(root, executable)
		local directory = vim.fn.stdpath("data") .. "/yap/argument-history"
		local legacy_directory = vim.fn.stdpath("data") .. "/soul/argument-history"
		vim.fn.mkdir(directory, "p")

		local key = vim.fn.sha256(normalize_path(root) .. "\\0" .. normalize_path(executable))
		local path = directory .. "/" .. key .. ".txt"
		local history = {}
		local seen = {}
		local legacy_paths = {}

		local root_variants = {
			root,
			root:gsub("/", "\\"),
			root:gsub("\\", "/"),
		}
		local executable_variants = {
			executable,
			executable:gsub("/", "\\"),
			executable:gsub("\\", "/"),
		}

		for _, root_variant in ipairs(root_variants) do
			for _, executable_variant in ipairs(executable_variants) do
				local legacy_key = vim.fn.sha256(root_variant .. "\\0" .. executable_variant)
				local legacy_path = legacy_directory .. "/" .. legacy_key .. ".txt"

				if legacy_path ~= path then
					legacy_paths[legacy_path] = true
				end
			end
		end

		local function merge_history(entries)
			for _, value in ipairs(entries) do
				if not seen[value] then
					seen[value] = true
					history[#history + 1] = value
				end
			end
		end

		for legacy_path in pairs(legacy_paths) do
			if vim.fn.filereadable(legacy_path) == 1 then
				merge_history(vim.fn.readfile(legacy_path))
			end
		end

		if vim.fn.filereadable(path) == 1 then
			merge_history(vim.fn.readfile(path))
		end

		if #history > 0 then
			vim.fn.writefile(history, path)
		end

		return path, history
	end

	local function save_argument(path, history, input)
		if input == "" then
			return
		end

		history = vim.tbl_filter(function(value)
			return value ~= input
		end, history)
		table.insert(history, input)

		while #history > 100 do
			table.remove(history, 1)
		end

		vim.fn.writefile(history, path)
	end

	local function prompt_arguments(root, executable, build_first)
		local history_path, history = argument_history(root, executable)
		local suggestions = {}

		for index = #history, 1, -1 do
			table.insert(suggestions, history[index])
		end

		pickers.new(dropdown_theme(), {
			prompt_title = "Arguments: " .. vim.fn.fnamemodify(executable, ":t"),
			finder = finders.new_table({
				results = suggestions,
			}),
			sorter = conf.generic_sorter({}),
			previewer = false,
			attach_mappings = function(prompt_bufnr)
				actions.select_default:replace(function()
					local entry = action_state.get_selected_entry()
					local input = action_state.get_current_line()

					if input == "" and entry then
						input = entry.value
					end

					local selected_history = entry and input == entry.value
					local args, err = projects.parse_args(input)

					if not args then
						vim.notify(err, vim.log.levels.ERROR)
						return
					end

					if not selected_history then
						save_argument(history_path, history, input)
					end

					actions.close(prompt_bufnr)

					vim.schedule(function()
						if build_first then
							projects.run(root, args)
						else
							projects.run_binary(executable, root, args)
						end
					end)
				end)

				return true
			end,
		}):find()
	end

	local function open_executable_picker(path)
		local root, executables = projects.list_executables(path)

		if #executables == 0 then
			vim.notify("No executables found in bin/ or build/bin/.", vim.log.levels.WARN)
			return
		end

		pickers.new(dropdown_theme(), {
			prompt_title = "Project Executables",
			finder = finders.new_table({
				results = executables,
				entry_maker = function(file)
					local name = vim.fn.fnamemodify(file, ":t")
					local relative = file:match("/build/bin/") and "build/bin/" .. name or "bin/" .. name

					return {
						value = file,
						ordinal = name .. " " .. relative,
						display = name,
						filename = file,
					}
				end,
			}),
			sorter = conf.generic_sorter({}),
			previewer = false,
			attach_mappings = function(prompt_bufnr)
				actions.select_default:replace(function()
					local entry = action_state.get_selected_entry()

					if not entry then
						return
					end

					actions.close(prompt_bufnr)

					vim.schedule(function()
						prompt_arguments(root, entry.value)
					end)
				end)

				return true
			end,
		}):find()
	end

	local function open_project_run_picker(path)
		local root = projects.get_root(path)
		local executable = projects.project_executable(root)

		prompt_arguments(root, executable, true)
	end

	local function open_build_script_picker(path)
		local root, scripts = projects.list_build_scripts(path)

		if #scripts == 0 then
			vim.notify("No shell build scripts found. Use Project · Build to auto-detect CMake or Make.", vim.log.levels.INFO)
			return
		end

		if #scripts == 1 then
			projects.build(root, scripts[1])
			return
		end

		pickers.new(dropdown_theme(), {
			prompt_title = "Build Script",
			finder = finders.new_table({
				results = scripts,
			}),
			sorter = conf.generic_sorter({}),
			previewer = false,
			attach_mappings = function(prompt_bufnr)
				actions.select_default:replace(function()
					local entry = action_state.get_selected_entry()

					if not entry then
						return
					end

					actions.close(prompt_bufnr)

					vim.schedule(function()
						projects.build(root, entry.value)
					end)
				end)

				return true
			end,
		}):find()
	end

	local function open_action_picker(title, items)
		pickers.new(dropdown_theme(), {
			prompt_title = title,
			finder = finders.new_table({
				results = items,
				entry_maker = function(item)
					return {
						value = item,
						display = item.label,
						ordinal = item.label,
					}
				end,
			}),
			sorter = conf.generic_sorter({}),
			previewer = false,
			attach_mappings = function(prompt_bufnr)
				actions.select_default:replace(function()
					local entry = action_state.get_selected_entry()
					if not entry then return end
					actions.close(prompt_bufnr)
					vim.schedule(entry.value.run)
				end)
				return true
			end,
		}):find()
	end

	local function prompt_command(command, prompt)
		vim.ui.input({ prompt = prompt }, function(value)
			if value and vim.trim(value) ~= "" then
				vim.cmd(command .. " " .. vim.fn.fnameescape(vim.trim(value)))
			end
		end)
	end

	local function open_yap_actions()
		local cmake = require("yap.cmake")
		local items = {
			{ label = "Projects · Open project picker", run = open_project_picker },
			{ label = "Projects · Add current directory", run = function()
				local ok, path = registry.add(vim.fn.getcwd())
				if ok then vim.notify("Added project: " .. path, vim.log.levels.INFO, { title = "YAP Projects" })
				else vim.notify(path, vim.log.levels.ERROR, { title = "YAP Projects" }) end
			end },
			{ label = "Projects · Add directory...", run = function()
				vim.ui.input({ prompt = "Project directory: ", default = vim.fn.getcwd() .. "/", completion = "dir" }, function(value)
					if not value or vim.trim(value) == "" then return end
					local ok, path = registry.add(value)
					if ok then vim.notify("Added project: " .. path, vim.log.levels.INFO, { title = "YAP Projects" })
					else vim.notify(path, vim.log.levels.ERROR, { title = "YAP Projects" }) end
				end)
			end },
			{ label = "Projects · Clone GitHub repository", run = function() require("yap.git").prompt() end },
			{ label = "Projects · Clear saved project list", run = function() vim.cmd("YapProjectsClear") end },
			{ label = "Projects · Prune missing projects", run = function() vim.cmd("YapProjectsPrune") end },
			{ label = "Project · Build and run", run = open_project_run_picker },
			{ label = "Project · Build", run = projects.build },
			{ label = "Project · Clean", run = projects.clean },
			{ label = "Project · Clean and rebuild", run = projects.rebuild },
			{ label = "Project · Choose shell build script", run = open_build_script_picker },
			{ label = "Project · Select executable", run = open_executable_picker },
			{ label = "Project · Stop process", run = projects.stop },
			{ label = "Project · Rerun last executable", run = projects.rerun },
			{ label = "Project · Generate new project", run = function() require("yap.c_project").prompt() end },
			{ label = "C · Create module", run = function() prompt_command("CNewModule", "New module name: ") end },
			{ label = "C · Switch source/header", run = function() vim.cmd("CSwitchHeader") end },
			{ label = "C · Insert include", run = function() vim.cmd("YapInsertInclude") end },
			{ label = "C · Project information", run = function() vim.cmd("CProjectInfo") end },
			{ label = "C · Extract function definition", run = function() vim.cmd("CExtractDefinition") end },
			{ label = "C · Generate struct initializer", run = function() vim.cmd("CStructInit") end },
			{ label = "C · Format buffer", run = function() vim.cmd("CFormat") end },
			{ label = "C · Format includes", run = function() vim.cmd("CIncludeFormat") end },
			{ label = "CMake · Configure", run = cmake.configure },
			{ label = "CMake · Build", run = cmake.build },
			{ label = "CMake · Run", run = cmake.run },
			{ label = "CMake · Clean", run = cmake.clean },
			{ label = "CMake · Run tests", run = cmake.test },
			{ label = "CMake · List targets", run = cmake.targets },
			{ label = "Debug · Start or continue", run = function() require("dap").continue() end },
			{ label = "Debug · Toggle breakpoint", run = function() require("dap").toggle_breakpoint() end },
			{ label = "Debug · Step over", run = function() require("dap").step_over() end },
			{ label = "Debug · Step into", run = function() require("dap").step_into() end },
			{ label = "Debug · Step out", run = function() require("dap").step_out() end },
			{ label = "Debug · Terminate", run = function() require("dap").terminate() end },
		}
		open_action_picker("YAP Actions", items)
	end

	local function with_project(prompt_bufnr, callback)
		local entry = action_state.get_selected_entry()

		if not entry or type(entry.value) ~= "string" or entry.value == "" then
			return
		end

		local path = entry.value
		actions.close(prompt_bufnr)

		vim.schedule(function()
			vim.cmd.cd(vim.fn.fnameescape(path))
			registry.touch(path)
			callback(path)
		end)
	end

	local function run_project(prompt_bufnr)
		with_project(prompt_bufnr, open_project_run_picker)
	end

	local function build_project(prompt_bufnr)
		with_project(prompt_bufnr, projects.build)
	end

	local function select_project_executable(prompt_bufnr)
		with_project(prompt_bufnr, open_executable_picker)
	end

	local function clean_project(prompt_bufnr)
		with_project(prompt_bufnr, projects.clean)
	end

	local function rebuild_project(prompt_bufnr)
		with_project(prompt_bufnr, projects.rebuild)
	end

	local function select_build_script(prompt_bufnr)
		with_project(prompt_bufnr, open_build_script_picker)
	end

	local function project_directories()
		local found = {}
		local seen = {}
		local markers = {
			".git", "build.sh", "build.bat", "build_all.sh", "build_all.bat",
			"compile_commands.json", "compile_flags.txt", "CMakeLists.txt",
			"meson.build", "Makefile", "build.ninja",
		}

		local function add(path)
			if type(path) ~= "string" or path == "" or vim.fn.isdirectory(path) ~= 1 then
				return
			end
			path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
			if seen[path] or registry.is_ignored(path) then return end
			seen[path] = true
			found[#found + 1] = path
		end

		for _, entry in ipairs(registry.list()) do
			add(entry.root)
		end

		local base_dirs = {
			opts.projects_dir or require("yap.config").projects_dir,
		}
		for _, base in ipairs(base_dirs) do
			if vim.fn.isdirectory(base) == 1 then
				for _, path in ipairs(vim.fn.globpath(base, "*", false, true)) do
					if vim.fn.isdirectory(path) == 1 then
						for _, marker in ipairs(markers) do
							local candidate = path .. "/" .. marker
							if vim.fn.isdirectory(candidate) == 1 or vim.fn.filereadable(candidate) == 1 then
								add(path)
								break
							end
						end
					end
				end
			end
		end

		table.sort(found, function(a, b)
			return a:lower() < b:lower()
		end)
		return found
	end

	local show_project_actions

	local function open_project_picker()
		local directories = project_directories()
		table.insert(directories, 1, { yap_add_directory = true })
		pickers.new(dropdown_theme(), {
			prompt_title = "YAP Projects",
			finder = finders.new_table({
				results = directories,
				entry_maker = function(path)
					if type(path) == "table" and path.yap_add_directory then
						return { value = path, ordinal = "+ Add directory...", display = "+ Add directory..." }
					end
					local name = vim.fn.fnamemodify(path, ":t")
					return {
						value = path,
						ordinal = name .. " " .. path,
						display = name .. "  " .. path,
					}
				end,
			}),
			sorter = conf.generic_sorter({}),
			previewer = false,
			attach_mappings = function(prompt_bufnr)
				actions.select_default:replace(function()
					local selected = action_state.get_selected_entry()
					if not selected then return end
					if type(selected.value) == "table" and selected.value.yap_add_directory then
						actions.close(prompt_bufnr)
						vim.ui.input({ prompt = "Project directory: ", default = vim.fn.getcwd() .. "/", completion = "dir" }, function(value)
							if not value or vim.trim(value) == "" then return end
							local ok, path = registry.add(value)
							if not ok then return vim.notify(path, vim.log.levels.ERROR, { title = "YAP Projects" }) end
							vim.cmd.cd(vim.fn.fnameescape(path))
							vim.notify("Added project: " .. path, vim.log.levels.INFO, { title = "YAP Projects" })
							vim.schedule(function() show_project_actions(path) end)
						end)
						return
					end
					with_project(prompt_bufnr, function(path) show_project_actions(path) end)
				end)
				local function forget_selected()
					local entry = action_state.get_selected_entry()
					if not entry or type(entry.value) ~= "string" then return end
					local path = entry.value
					actions.close(prompt_bufnr)
					if registry.remove(path) then
						vim.notify("Forgot " .. path .. " (files kept).", vim.log.levels.INFO, { title = "YAP Projects" })
						vim.schedule(open_project_picker)
					else
						vim.notify("Could not update the YAP project list.", vim.log.levels.ERROR)
					end
				end
				vim.keymap.set("i", "<C-f>", forget_selected, { buffer = prompt_bufnr, silent = true, desc = "Forget selected project" })
				vim.keymap.set("n", "gF", forget_selected, { buffer = prompt_bufnr, silent = true, desc = "Forget selected project" })
				return true
			end,
		}):find()
	end

	show_project_actions = function(path)
		local metadata = registry.get(path) or {}
		local summary = metadata.last_executable
			and ("Last executable: " .. vim.fn.fnamemodify(metadata.last_executable, ":t"))
			or "No executable recorded yet"
		local actions_list = {}
		if projects.detect_build_system(path) then
			vim.list_extend(actions_list, {
				{ label = "Build and run", run = function() open_project_run_picker(path) end },
				{ label = "Build only", run = function() projects.build(path) end },
				{ label = "Run executable", run = function() open_executable_picker(path) end },
				{ label = "Clean", run = function() projects.clean(path) end },
				{ label = "Clean and rebuild", run = function() projects.rebuild(path) end },
			})
			if projects.detect_build_system(path) == "shell" then
				actions_list[#actions_list + 1] = { label = "Choose shell build script", run = function() open_build_script_picker(path) end }
			end
			local build_system = projects.detect_build_system(path)
			if build_system == "cmake" or build_system == "meson" then
				actions_list[#actions_list + 1] = { label = "Run tests", run = function() require("yap.tests").open(path) end }
			end
			if pcall(require, "dap") then
				actions_list[#actions_list + 1] = { label = "Build and debug", run = function() require("yap.dap").launch() end }
			end
		end
		local config = require("yap.project_config").load(path)
		if config and config.tasks and next(config.tasks) then
			actions_list[#actions_list + 1] = { label = "Run project tasks", run = function() require("yap.tasks").open(path) end }
		end
		actions_list[#actions_list + 1] = { label = "Open project directory", run = function() vim.cmd("edit " .. vim.fn.fnameescape(path)) end }
		actions_list[#actions_list + 1] = { label = "Show project information", run = function()
			require("yap.ui").open_text({
				"PROJECT", string.rep("─", 48), "Root: " .. path,
				"Build system: " .. (projects.detect_build_system(path) or "Not detected"),
				"Last executable: " .. (metadata.last_executable or "Not recorded"),
			}, " YAP Project ")
		end }
		actions_list[#actions_list + 1] = { label = "Forget project from YAP list", run = function()
			if registry.remove(path) then vim.notify("Forgot " .. path .. " (files kept).", vim.log.levels.INFO, { title = "YAP Projects" }) end
		end }
		open_action_picker("Project actions · " .. vim.fn.fnamemodify(path, ":t") .. " · " .. summary, actions_list)
	end

	local function open_project_actions(prompt_bufnr)
		with_project(prompt_bufnr, show_project_actions)
	end

	telescope.setup({
		extensions = {
			project = {
				base_dirs = {
					(opts.projects_dir or require("yap.config").projects_dir),
				},
				ignore_missing_dirs = true,
				hidden_files = true,
				order_by = "recent",
				search_by = { "title", "path" },
				theme = "dropdown",
				on_project_selected = function(prompt_bufnr)
					require("telescope._extensions.project.actions")
						.change_working_directory(prompt_bufnr, false)
				end,
				mappings = {
					i = {
						["<C-g>"] = run_project,
						["<C-y>"] = build_project,
						["<C-e>"] = select_project_executable,
						["<C-a>"] = open_project_actions,
					},
					n = {
						["gR"] = run_project,
						["gB"] = build_project,
						["gE"] = select_project_executable,
						["gC"] = clean_project,
						["gX"] = rebuild_project,
						["gS"] = select_build_script,
						["gA"] = open_project_actions,
					},
				},
			},
		},
	})

	telescope.load_extension("project")

	vim.api.nvim_create_user_command("YapActions", open_yap_actions, { desc = "Browse YAP project and C/C++ actions" })

	if opts.keymaps ~= false then
		vim.keymap.set("n", "<leader>pa", open_yap_actions, map_opts("YAP actions"))
		vim.keymap.set("n", "<leader>pp", open_project_picker, map_opts("Projects"))

		vim.keymap.set("n", "<leader>pr", open_project_run_picker, map_opts("Build and run project"))
		vim.keymap.set("n", "<leader>pb", projects.build, map_opts("Build project"))
		vim.keymap.set("n", "<leader>pc", projects.clean, map_opts("Clean project"))
		vim.keymap.set("n", "<leader>pB", projects.rebuild, map_opts("Clean and rebuild project"))
		vim.keymap.set("n", "<leader>pS", open_build_script_picker, map_opts("Select shell build script"))
		vim.keymap.set("n", "<leader>pe", open_executable_picker, map_opts("Select project executable"))
		vim.keymap.set("n", "<leader>ps", projects.stop, map_opts("Stop project process"))
		vim.keymap.set("n", "<leader>pR", projects.rerun, map_opts("Rerun last executable"))
	end
end

return M
