local M = {}
M.config = require("yap.config")
M.projects = require("yap.projects")
M.project_registry = require("yap.project_registry")
M.project_config = require("yap.project_config")
M.tasks = require("yap.tasks")
M.tests = require("yap.tests")
M.symbols = require("yap.symbols")
M.c = require("yap.c")
M.cmake = require("yap.cmake")
M.c_extra = require("yap.c_extra")
M.c_project = require("yap.c_project")
M.include_formatter = require("yap.include_formatter")
M.dap = require("yap.dap")
M.lsp = require("yap.lsp")

local defaults = {
  telescope = false, keymaps = true, projects_dir = M.config.projects_dir, highlights = {},
  dap = { enabled = true }, tasks = { enabled = true }, tests = { enabled = true },
  symbols = { enabled = true }, cmake = { enabled = true },
}
function M.setup(opts)
  local config = vim.tbl_deep_extend("force", defaults, opts or {})
  require("yap.ui").setup(config.highlights)
  M.c.setup()
  M.cmake.setup(vim.tbl_extend("force", config.cmake, { keymaps = config.keymaps }))
  M.c_extra.setup()
  M.include_formatter.setup()
  M.dap.setup(vim.tbl_extend("force", config.dap, { keymaps = config.keymaps }))
  M.lsp.setup()
  M.tasks.setup(vim.tbl_extend("force", config.tasks, { keymaps = config.keymaps }))
  if config.tests.enabled ~= false then M.tests.setup() end
  M.symbols.setup(vim.tbl_extend("force", config.symbols, { keymaps = config.keymaps }))
  vim.api.nvim_create_user_command("CNewProject", function(args) M.c_project.create(args.args) end, {
    nargs = 1, desc = "Generate a C project from a template",
  })
  vim.api.nvim_create_user_command("YapNewProject", M.c_project.prompt, { desc = "Choose a project template and generate a C project" })
  if config.keymaps ~= false then vim.keymap.set("n", "<leader>pn", M.c_project.prompt, { desc = "YAP: Generate project" }) end
  if config.telescope then require("yap.telescope").setup(config) end
  return M
end
return M
