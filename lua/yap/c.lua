local M = {}
local configured = false

local function root()
	local file = vim.api.nvim_buf_get_name(0)
	return require("yap.projects").get_root(file ~= "" and file or vim.fn.getcwd())
end

local function change_to_file_directory()
	local file = vim.api.nvim_buf_get_name(0)
	if file == "" then
		return vim.notify("Current buffer has no file", vim.log.levels.WARN)
	end
	vim.cmd.cd(vim.fn.fnameescape(vim.fn.fnamemodify(file, ":p:h")))
end

local function change_to_git_root()
	local project = vim.fs.root(0, { ".git" })
	if not project then
		return vim.notify("No Git project root found", vim.log.levels.WARN)
	end
	vim.cmd.cd(vim.fn.fnameescape(project))
end

local function copy_file_path()
	local file = vim.api.nvim_buf_get_name(0)
	if file == "" then
		return vim.notify("Current buffer has no file", vim.log.levels.WARN)
	end
	vim.fn.setreg("+", file)
	vim.notify(file, vim.log.levels.INFO, { title = "Copied file path" })
end

local function switch_header_source()
	local file = vim.api.nvim_buf_get_name(0)
	if file == "" then
		return vim.notify("Current buffer has no file.", vim.log.levels.WARN)
	end

	local extension = vim.fn.fnamemodify(file, ":e"):lower()
	local candidates = ({
		c = { "h", "hpp" },
		h = { "c", "cpp" },
		cc = { "h", "hpp" },
		cpp = { "h", "hpp" },
		hpp = { "cpp", "cc" },
	})[extension]

	if not candidates then
		return vim.notify("No source/header counterpart for ." .. extension, vim.log.levels.INFO)
	end

	local base = vim.fn.fnamemodify(file, ":r")
	for _, candidate in ipairs(candidates) do
		local path = base .. "." .. candidate
		if vim.fn.filereadable(path) == 1 then
			vim.cmd.edit(vim.fn.fnameescape(path))
			return
		end
	end

	local project = root()
	local stem = vim.fn.fnamemodify(file, ":t:r")
	local found = vim.fn.globpath(project, "**/" .. stem .. ".{" .. table.concat(candidates, ",") .. "}", false, true)
	if #found == 1 then
		vim.cmd.edit(vim.fn.fnameescape(found[1]))
	elseif #found > 1 then
		vim.ui.select(found, {
			prompt = "Choose source/header",
			format_item = function(path)
				return vim.fn.fnamemodify(path, ":~:.")
			end,
		}, function(choice)
			if choice then
				vim.cmd.edit(vim.fn.fnameescape(choice))
			end
		end)
	else
		vim.notify("No matching source/header file found.", vim.log.levels.INFO)
	end
end

local function insert_include()
	local buf = vim.api.nvim_get_current_buf()
	local row = vim.api.nvim_win_get_cursor(0)[1] - 1

	vim.ui.input({ prompt = "Header to include: " }, function(value)
		if not value or vim.trim(value) == "" or not vim.api.nvim_buf_is_valid(buf) then
			return
		end
		value = vim.trim(value):gsub('[<>"\r\n]', "")
		local line = "#include <" .. value .. ">"
		vim.api.nvim_buf_set_lines(buf, row, row, false, { line })
	end)
end

local function compile_metadata()
	local project = root()
	local lines = {
		"C / C++ PROJECT",
		string.rep("─", 48),
		"Root: " .. project,
		"",
	}

	for _, name in ipairs({ "compile_commands.json", "compile_flags.txt", ".clangd", "CMakeLists.txt" }) do
		local path = project .. "/" .. name
		lines[#lines + 1] = (vim.fn.filereadable(path) == 1 and "✓ " or "· ") .. name
	end

	lines[#lines + 1] = ""
	lines[#lines + 1] = "Attached language servers:"
	local clients = vim.lsp.get_clients({ bufnr = 0 })
	if #clients == 0 then
		lines[#lines + 1] = "  None"
	else
		for _, client in ipairs(clients) do
			lines[#lines + 1] = "  " .. client.name
		end
	end

	local makefile = require("yap.makefile").find(project)
	lines[#lines + 1] = (makefile and "✓ " or "· ") .. (makefile and vim.fn.fnamemodify(makefile, ":t") or "Makefile")

	local flags = project .. "/compile_flags.txt"
	if vim.fn.filereadable(flags) == 1 then
		lines[#lines + 1] = ""
		lines[#lines + 1] = "Compile flags:"
		vim.list_extend(lines, vim.fn.readfile(flags))
	end

	require("yap.ui").open_text(
		lines,
		" C Project ",
		{ width = math.floor(vim.o.columns * 0.68), height = math.min(#lines + 1, 24) }
	)
end

function M.setup(opts)
  opts=opts or {}
  if configured then return M end
  configured=true
  if opts.keymaps ~= false then
    vim.keymap.set("n", "<leader>cd", change_to_file_directory, { desc = "Change cwd to file directory" })
    vim.keymap.set("n", "<leader>cr", change_to_git_root, { desc = "Change cwd to Git root" })
    vim.keymap.set("n", "<leader>cf", copy_file_path, { desc = "Copy current file path" })
  end

	local group = vim.api.nvim_create_augroup("YapCTools", { clear = true })
	local function attach(args)
		if opts.keymaps == false then return end
		vim.keymap.set("n", "<leader>ch", switch_header_source, {
			buffer = args.buf, desc = "C: Switch source/header",
		})
		vim.keymap.set("n", "<leader>ci", insert_include, { buffer = args.buf, desc = "C: Insert include" })
		vim.keymap.set("n", "<leader>cp", compile_metadata, { buffer = args.buf, desc = "C: Project information" })
	end
	local filetypes = { "c", "cpp", "h", "hpp", "hh", "hxx" }
	vim.api.nvim_create_autocmd("FileType", {
		group = group, pattern = filetypes, callback = attach,
	})
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) and vim.tbl_contains(filetypes, vim.bo[buf].filetype) then
			attach({ buf = buf })
		end
	end

	vim.api.nvim_create_user_command("CProjectInfo", compile_metadata, { desc = "Show C project metadata" })
	vim.api.nvim_create_user_command("CSwitchHeader", switch_header_source, { desc = "Switch C source/header" })
	vim.api.nvim_create_user_command("YapInsertInclude", insert_include, { desc = "Insert a C/C++ include directive" })
end
return M