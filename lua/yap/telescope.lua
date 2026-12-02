local M = {}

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
	local yap_actions = require("yap.actions")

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
					registry.update(root, { last_args = vim.deepcopy(args) })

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

	local function use_telescope_project_actions(path, items)
		for _, item in ipairs(items) do
			local label = item.label:gsub("^Project · ", "")
			local run = item.run
			if label:match("^Build and run") then
				run = function() open_project_run_picker(path) end
			elseif label:match("^Run executable") then
				run = function() open_executable_picker(path) end
			elseif label:match("^Choose build script") then
				run = function() open_build_script_picker(path) end
			end
			item.run = run
		end
		return items
	end

	local function open_action_picker(title, items)
		pickers.new(dropdown_theme(), {
			prompt_title = title,
			finder = finders.new_table({
				results = items,
				entry_maker = function(item)
					local display = item.label .. (item.description and "  ·  " .. item.description or "")
					return {
						value = item,
						display = display,
						ordinal = display,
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

	local function open_yap_actions()
		local items = require("yap.actions").palette_items({ open_projects = open_project_picker })
		items = use_telescope_project_actions(projects.get_root(), items)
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

	local function project_directories()
		return require("yap.project_discovery").list(opts.projects_dir or require("yap.config").projects_dir)
	end

	local show_project_actions

	local function open_project_picker()
		local directories = project_directories()
		pickers.new(dropdown_theme(), {
			prompt_title = "YAP Projects",
			finder = finders.new_table({
				results = directories,
				entry_maker = function(path)
					local root = path.root
					local name = vim.fn.fnamemodify(root, ":t")
					local detail = path.build_system or "folder"
					if path.last_opened > 0 then detail = detail .. " · " .. os.date("%b %d", path.last_opened) end
					return {
						value = root,
						ordinal = name .. " " .. detail .. " " .. root,
						display = name .. "  [" .. detail .. "]  " .. root,
					}
				end,
			}),
			sorter = conf.generic_sorter({}),
			previewer = false,
			attach_mappings = function(prompt_bufnr)
				actions.select_default:replace(function()
					local selected = action_state.get_selected_entry()
					if not selected then return end
					with_project(prompt_bufnr, function(path) show_project_actions(path) end)
				end)
				return true
			end,
		}):find()
	end

	show_project_actions = function(path)
		local metadata = registry.get(path) or {}
		local summary = metadata.last_executable
			and ("Last executable: " .. vim.fn.fnamemodify(metadata.last_executable, ":t"))
			or "No executable recorded yet"
		local items = {}
		for _, item in ipairs(require("yap.actions").project_items(path)) do
			items[#items + 1] = {
				label = item.label .. (item.description and "  ·  " .. item.description or ""),
				run = item.run,
			}
		end
		items = use_telescope_project_actions(path, items)
		open_action_picker("Project actions · " .. vim.fn.fnamemodify(path, ":t") .. " · " .. summary, items)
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
			},
		},
	})

	telescope.load_extension("project")

	vim.api.nvim_create_user_command("YapActions", open_yap_actions, { desc = "Browse YAP actions" })
	vim.api.nvim_create_user_command("YapProjects", open_project_picker, { desc = "Browse YAP projects" })

	if opts.keymaps ~= false then
		vim.keymap.set("n", "<leader>pa", open_yap_actions, { silent = true, desc = "YAP: Action palette" })
		vim.keymap.set("n", "<leader>pp", open_project_picker, { silent = true, desc = "YAP: Project picker" })
		vim.keymap.set("n", "<leader>pr", open_project_run_picker, { silent = true, desc = "YAP: Build and run" })
		vim.keymap.set("n", "<leader>pb", projects.build, { silent = true, desc = "YAP: Build" })
		if opts.tests_enabled ~= false then
			vim.keymap.set("n", "<leader>pt", function() require("yap.tests").open() end, { silent = true, desc = "YAP: Project tests" })
		end
		vim.keymap.set("n", "<leader>ps", projects.stop, { silent = true, desc = "YAP: Stop process" })
	end
end

return M
