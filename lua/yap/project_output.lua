local M = {}

local output_width
local output_paths
local stop_job

local function section_separator(label)
	local width = output_width or vim.o.columns
	local text = " " .. label .. " "
	local remaining = math.max(0, width - vim.fn.strdisplaywidth(text))
	local left = math.floor(remaining / 2)
	local right = remaining - left

	return string.rep("─", left) .. text .. string.rep("─", right)
end

local function open_output(root, title, initial_section)
	local floats = require("yap.ui")
	local output_lines = {}
	local buf = vim.api.nvim_create_buf(false, true)
	local width = math.max(1, math.min(vim.o.columns - 4, math.floor(vim.o.columns * 0.82)))
	local height = math.max(1, math.min(vim.o.lines - 4, math.floor(vim.o.lines * 0.72)))
	local win = vim.api.nvim_open_win(buf, true, {
		relative = "editor",
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height) / 2),
		col = math.floor((vim.o.columns - width) / 2),
		style = "minimal",
		border = floats.border,
		title = " " .. title .. " ",
		title_pos = "center",
	})

	vim.wo[win].number = false
	vim.wo[win].relativenumber = false
	vim.wo[win].signcolumn = "no"
	vim.wo[win].foldcolumn = "0"
	vim.wo[win].statuscolumn = ""

	local content_width = vim.api.nvim_win_get_width(win)
	output_width = content_width
	local separator = string.rep("─", content_width)

	vim.bo[buf].buftype = "nofile"
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].filetype = "project-output"
	vim.bo[buf].swapfile = false
	vim.bo[buf].readonly = true
	vim.bo[buf].modifiable = false

	vim.wo[win].wrap = true
	vim.wo[win].cursorline = true
	floats.apply(win)

	local function apply_semantic_highlight(line, row)
		local trimmed = vim.trim(line)
		local group

		if trimmed == "YAP / PROJECT WORKFLOW" then
			group = "YapPhase"
		elseif trimmed:match("^─+ .- ─*$") then
			group = "YapPhase"
		elseif trimmed:match("^─+$") then
			group = "YapMuted"
		elseif trimmed:match("^%$ ") or trimmed:match("^Command:") then
			group = "YapCommand"
		elseif trimmed:match("^Project:") or trimmed:match("^Root:") then
			group = "YapPath"
		elseif trimmed:match("^Build script:") or trimmed:match("^Clean script:")
			or trimmed:match("^Executable:") or trimmed:match("^Directory:")
		then
			group = "YapPath"
		elseif trimmed:match("^Duration:") or trimmed:match("^Exit code:")
			or trimmed:match("^Arguments:") or trimmed:match("^Platform:")
		then
			group = "YapMetadata"
		elseif trimmed:match("^BUILD$") or trimmed:match("^CLEAN$")
			or trimmed:match("^EXECUTION$") or trimmed:match("^PROJECT$")
			or trimmed:match("^RUN SUMMARY$")
			or trimmed:match("^Build%s+SUCCESS") or trimmed:match("^Run%s+SUCCESS")
			or trimmed:match("^Clean%s+SUCCESS") or trimmed:match("^Build%s+FAILED")
			or trimmed:match("^Run%s+FAILED") or trimmed:match("^Clean%s+FAILED")
		then
			group = "YapPhase"
		elseif trimmed:match("SUCCESS") or trimmed:match("succeeded")
			or trimmed:match("successfully") or trimmed:match("^Build completed")
		then
			group = "YapSuccess"
		elseif trimmed:match("FAILED") or trimmed:match("failed") or trimmed:match("Could not")
			or trimmed:match("No supported") or trimmed:match("No .* found")
		then
			group = "YapError"
		elseif trimmed:match("warning:")
			or trimmed:match("Warning:")
		then
			group = "YapWarning"
		elseif trimmed:match("error:")
			or trimmed:match("Error:")
		then
			group = "YapError"
		elseif trimmed:match("^%s*[%w_.%-]+%.[ch]%w*:%d+:%d+:") then
			group = "YapDiagnostic"
		end

		if group then
			vim.api.nvim_buf_add_highlight(buf, -1, group, row, 0, -1)
		end
	end

	local ansi_palette = {
		"#000000", "#cc6666", "#b5bd68", "#f0c674",
		"#81a2be", "#b294bb", "#8abeb7", "#c5c8c6",
		"#666666", "#d54e53", "#b9ca4a", "#e7c547",
		"#7aa6da", "#c397d8", "#70c0b1", "#eaeaea",
	}
	local ansi_groups = {}
	local ansi_state = {
		bold = false,
		italic = false,
		underline = false,
	}

	local function ansi_color(index)
		if index < 16 then
			return ansi_palette[index + 1]
		end

		if index < 232 then
			local value = index - 16
			local red = math.floor(value / 36)
			local green = math.floor(value % 36 / 6)
			local blue = value % 6
			local function channel(component)
				return component == 0 and 0 or 55 + component * 40
			end

			return string.format("#%02x%02x%02x", channel(red), channel(green), channel(blue))
		end

		local gray = 8 + (index - 232) * 10
		return string.format("#%02x%02x%02x", gray, gray, gray)
	end

	local function ansi_group()
		if not ansi_state.fg and not ansi_state.bg
			and not ansi_state.bold and not ansi_state.italic and not ansi_state.underline
		then
			return
		end

		local key = table.concat({
			ansi_state.fg or "",
			ansi_state.bg or "",
			ansi_state.bold and "b" or "",
			ansi_state.italic and "i" or "",
			ansi_state.underline and "u" or "",
		}, ":")
		if not ansi_groups[key] then
			local group = "YapProjectAnsi" .. (#vim.tbl_keys(ansi_groups) + 1)
			local highlight = {
				bold = ansi_state.bold,
				italic = ansi_state.italic,
				underline = ansi_state.underline,
			}

			if ansi_state.fg then
				highlight.fg = ansi_state.fg
			end
			if ansi_state.bg then
				highlight.bg = ansi_state.bg
			end

			vim.api.nvim_set_hl(0, group, highlight)
			ansi_groups[key] = group
		end

		return ansi_groups[key]
	end

	local function apply_sgr(parameters)
		local codes = {}
		for value in (parameters .. ";"):gmatch("(.-);") do
			codes[#codes + 1] = tonumber(value) or 0
		end

		local index = 1
		while index <= #codes do
			local code = codes[index]

			if code == 0 then
				ansi_state = { bold = false, italic = false, underline = false }
			elseif code == 1 then
				ansi_state.bold = true
			elseif code == 2 then
				ansi_state.bold = false
			elseif code == 3 then
				ansi_state.italic = true
			elseif code == 4 then
				ansi_state.underline = true
			elseif code == 22 then
				ansi_state.bold = false
			elseif code == 23 then
				ansi_state.italic = false
			elseif code == 24 then
				ansi_state.underline = false
			elseif code == 39 then
				ansi_state.fg = nil
			elseif code == 49 then
				ansi_state.bg = nil
			elseif code >= 30 and code <= 37 then
				ansi_state.fg = ansi_palette[code - 29]
			elseif code >= 90 and code <= 97 then
				ansi_state.fg = ansi_palette[code - 81]
			elseif code >= 40 and code <= 47 then
				ansi_state.bg = ansi_palette[code - 39]
			elseif code >= 100 and code <= 107 then
				ansi_state.bg = ansi_palette[code - 91]
			elseif code == 38 or code == 48 then
				local target = code == 38 and "fg" or "bg"
				local mode = codes[index + 1]

				if mode == 5 and codes[index + 2] then
					ansi_state[target] = ansi_color(math.max(0, math.min(255, codes[index + 2])))
					index = index + 2
				elseif mode == 2 and codes[index + 4] then
					ansi_state[target] = string.format(
						"#%02x%02x%02x",
						math.max(0, math.min(255, codes[index + 2])),
						math.max(0, math.min(255, codes[index + 3])),
						math.max(0, math.min(255, codes[index + 4]))
					)
					index = index + 4
				end
			end

			index = index + 1
		end
	end

	local function parse_output_line(line)
		local clean = {}
		local highlights = {}
		local position = 1
		local column = 0
		local segment_group = ansi_group()

		while position <= #line do
			local first, last, parameters, intermediate, final =
				line:find("\27%[([%d;?]*)([ -/]*)([@-~])", position)

			if not first then
				local text = line:sub(position):gsub("\r", "")
				if #text > 0 then
					clean[#clean + 1] = text
					local finish = column + #text
					if segment_group then
						highlights[#highlights + 1] = { column, finish, segment_group }
					end
					column = finish
				end
				break
			end

			local text = line:sub(position, first - 1):gsub("\r", "")
			if #text > 0 then
				clean[#clean + 1] = text
				local finish = column + #text
				if segment_group then
					highlights[#highlights + 1] = { column, finish, segment_group }
				end
				column = finish
			end

			if final == "m" then
				apply_sgr(parameters)
			end
			position = last + 1
			segment_group = ansi_group()
		end

		return table.concat(clean), highlights
	end

	local function append(lines)
		if not vim.api.nvim_buf_is_valid(buf) then
			return
		end

		local clean_lines = {}
		local line_highlights = {}
		for _, line in ipairs(lines) do
			local clean, highlights = parse_output_line(line)
			clean_lines[#clean_lines + 1] = clean
			line_highlights[#line_highlights + 1] = highlights
			output_lines[#output_lines + 1] = clean
		end

		local replacing_placeholder = vim.api.nvim_buf_line_count(buf) == 1
			and vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1] == ""
		local start_line = replacing_placeholder and 0 or vim.api.nvim_buf_line_count(buf)

		vim.bo[buf].readonly = false
		vim.bo[buf].modifiable = true

		if replacing_placeholder then
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, clean_lines)
		else
			vim.api.nvim_buf_set_lines(buf, -1, -1, false, clean_lines)
		end

		for line_index, highlights in ipairs(line_highlights) do
			apply_semantic_highlight(clean_lines[line_index], start_line + line_index - 1)
			for _, highlight in ipairs(highlights) do
				vim.api.nvim_buf_add_highlight(
					buf,
					-1,
					highlight[3],
					start_line + line_index - 1,
					highlight[1],
					highlight[2]
				)
			end
		end

		vim.bo[buf].modifiable = false
		vim.bo[buf].readonly = true

		if vim.api.nvim_win_is_valid(win) then
			local line_count = vim.api.nvim_buf_line_count(buf)
			vim.api.nvim_win_set_cursor(win, { line_count, 0 })
		end
	end

	local function close()
		if vim.api.nvim_win_is_valid(win) then
			vim.api.nvim_win_close(win, true)
		end
	end

	for _, key in ipairs({ "q", "<Esc>" }) do
		vim.keymap.set("n", key, close, {
			buffer = buf,
			silent = true,
			nowait = true,
			desc = "Close project output",
		})
	end

	local function notify_readonly()
		vim.notify("Project output is read-only.", vim.log.levels.INFO, {
			title = "Project Runner",
		})
	end

	for _, key in ipairs({
		"i", "I", "a", "A", "o", "O", "s", "S", "R",
		"r", "x", "X", "d", "D", "c", "C", "p", "P",
		"J", "u", "<C-r>", ">", "<",
	}) do
		vim.keymap.set("n", key, notify_readonly, {
			buffer = buf,
			silent = true,
			desc = "Project output is read-only",
		})
	end

	vim.keymap.set("n", "<C-c>", function()
		if not stop_job() then
			vim.notify("No project process is running.", vim.log.levels.INFO)
		end
	end, {
		buffer = buf,
		silent = true,
		desc = "Stop project process",
	})

	vim.keymap.set("n", "<leader>pq", function()
		local items = {}

		for _, line in ipairs(output_lines) do
			local filename, row, column, severity, message =
				line:match("^(.-):(%d+):(%d+):%s*([^:]+):%s*(.*)$")

			if not filename then
				filename, row, column, severity, message =
					line:match("^(.-)%((%d+),(%d+)%)%s*:%s*([^:]+):%s*(.*)$")
			end

			if filename and row and column then
				local absolute = (filename:match("^%a:[/\\\\]") or filename:match("^[/\\\\]"))
					and filename
					or (root .. "/" .. filename)

				items[#items + 1] = {
					filename = absolute,
					lnum = tonumber(row),
						col = tonumber(column),
						text = severity .. ": " .. message,
				}
			end
		end

		if #items == 0 then
			vim.notify("No compiler diagnostics found in project output.", vim.log.levels.INFO)
			return
		end

		vim.fn.setqflist({}, " ", {
			title = "Project Diagnostics",
			items = items,
		})
		vim.cmd.copen()
	end, {
		buffer = buf,
		silent = true,
		desc = "Open project diagnostics",
	})

	append({
		"YAP / PROJECT WORKFLOW",
		separator,
		"PROJECT",
		"  Name       " .. vim.fn.fnamemodify(root, ":t"),
		"  Root       " .. root,
		"  Platform   " .. (output_paths.is_windows and "Windows" or "Unix"),
		"  Started    " .. os.date("%Y-%m-%d %H:%M:%S"),
		"",
		section_separator(initial_section or "PROJECT"),
	})

	return append
end

local function result_lines(ok, code, elapsed, subject)
	local status = ok and "SUCCESS" or "FAILED"
	local label = subject == "EXECUTION" and "Run" or subject:sub(1, 1) .. subject:sub(2):lower()
	local lines = {
		"",
		string.format("%-12s  %-8s  %6.2fs", label, status, elapsed),
	}
	if not ok then
		lines[#lines + 1] = "Exit code: " .. tostring(code)
	end
	return lines
end


M.configure = function(paths, stop_active_job)
	output_paths = paths
	stop_job = stop_active_job
end
M.open = open_output
M.result_lines = result_lines
M.separator = section_separator

return M
