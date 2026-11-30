local M = {}
M.config = require("yap.config")
M.projects = require("yap.projects")
M.project_registry = require("yap.project_registry")
M.c = require("yap.c")
M.cmake = require("yap.cmake")
M.c_extra = require("yap.c_extra")
M.c_project = require("yap.c_project")
M.include_formatter = require("yap.include_formatter")
M.dap = require("yap.dap")
M.lsp = require("yap.lsp")
local defaults = { telescope = false, keymaps = true, projects_dir = M.config.projects_dir, highlights = {} }
function M.setup(opts)
	local config = vim.tbl_deep_extend("force", defaults, opts or {})
	require("yap.ui").setup(config.highlights)
	M.c.setup()
  M.cmake.setup()
  M.c_extra.setup()
  M.include_formatter.setup()
  M.dap.setup()
  M.lsp.setup()
  vim.api.nvim_create_user_command("CNewProject", function(args) M.c_project.create(args.args) end, { nargs = 1, desc = "Generate C23 CMake project" })
\tif config.keymaps ~= false then
\t\tvim.keymap.set("n", "<leader>pn", function()
\t\t\tvim.ui.input({ prompt = "New C project name: " }, function(name)
\t\t\t\tif name and vim.trim(name) ~= "" then
\t\t\t\t\tvim.cmd("CNewProject " .. vim.fn.fnameescape(vim.trim(name)))
\t\t\t\tend
\t\t\tend)
\t\tend, { desc = "YAP: Generate C project" })
\tend
\tif config.telescope then require("yap.telescope").setup(config) end
	return M
end
return M
