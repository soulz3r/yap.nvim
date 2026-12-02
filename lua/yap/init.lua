local M = {}
M.config = require("yap.config")
M.projects = require("yap.projects")
M.project_registry = require("yap.project_registry")
M.git = require("yap.git")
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
M.actions = require("yap.actions")
M.health = require("yap.health")

local setup_done = false
local defaults = {
  telescope = false, keymaps = true, projects_dir = M.config.projects_dir, highlights = {},
  dap = { enabled = true }, tasks = { enabled = true }, tests = { enabled = true },
  symbols = { enabled = true }, cmake = { enabled = true },
}
function M.setup(opts)
  if setup_done then return M end
  local config = vim.tbl_deep_extend("force", defaults, opts or {})
  setup_done = true
  M.options = config
  M.c_project.projects_dir = config.projects_dir
  M.git.projects_dir = config.projects_dir
  require("yap.ui").setup(config.highlights)
  M.c.setup({ keymaps = config.keymaps })
  M.cmake.setup(vim.tbl_extend("force", config.cmake, {
    keymaps = config.keymaps,
    tests_enabled = config.tests.enabled ~= false,
  }))
  M.c_extra.setup({ keymaps = config.keymaps })
  M.include_formatter.setup()
  M.dap.setup(vim.tbl_extend("force", config.dap, { keymaps = config.keymaps }))
  M.lsp.setup({ keymaps = config.keymaps })
  M.actions.setup({
    keymaps = config.keymaps,
    projects_dir = config.projects_dir,
    features = {
      tests = config.tests.enabled ~= false,
      tasks = config.tasks.enabled ~= false,
      cmake = config.cmake.enabled ~= false,
      dap = config.dap.enabled ~= false,
      symbols = config.symbols.enabled ~= false,
    },
  })
  M.tasks.setup(vim.tbl_extend("force", config.tasks, {
    keymaps = config.keymaps,
    tests_enabled = config.tests.enabled ~= false,
  }))
  if config.tests.enabled ~= false then M.tests.setup() end
  M.symbols.setup(vim.tbl_extend("force", config.symbols, { keymaps = config.keymaps }))
  vim.api.nvim_create_user_command("CNewProject", function(args) M.c_project.create(args.args) end, {
    nargs = 1, desc = "Generate a C project from a template",
  })
  vim.api.nvim_create_user_command("YapNewProject", M.c_project.prompt, { desc = "Choose a destination and generate a C project" })
  vim.api.nvim_create_user_command("YapClone", M.git.prompt, { desc = "Clone a GitHub repository into a chosen directory" })
  vim.api.nvim_create_user_command("YapProjectsClear", function()
    vim.ui.select({ "Cancel", "Clear YAP project list" }, { prompt = "Forget all projects from the YAP picker?" }, function(choice)
      if choice ~= "Clear YAP project list" then return end
      if M.project_registry.clear() then
        vim.notify("Cleared the YAP project list. Project folders were not deleted.", vim.log.levels.INFO, { title = "YAP" })
      else
        vim.notify("Could not update the YAP project list.", vim.log.levels.ERROR, { title = "YAP" })
      end
    end)
  end, { desc = "Clear saved YAP project entries without deleting folders" })
  vim.api.nvim_create_user_command("YapHealth", M.health.check, { desc = "Check YAP dependencies and project configuration" })
  vim.api.nvim_create_user_command("YapInspect", function() M.actions.inspect(M.projects.get_root()) end, { desc = "Inspect current project languages, build system, tests, and tools" })
  vim.api.nvim_create_user_command("YapProjectsPrune", function()
    local ok, count = M.project_registry.prune()
    vim.notify(ok and ("Removed " .. count .. " stale YAP project entries.") or "Could not prune YAP project entries.",
      ok and vim.log.levels.INFO or vim.log.levels.ERROR, { title = "YAP" })
  end, { desc = "Remove missing projects from the YAP registry" })
  if config.telescope then
    local ok, telescope = pcall(require, "yap.telescope")
    if ok then
      local configured, err = pcall(telescope.setup, config)
      if not configured then
        vim.notify("YAP: Telescope integration could not be loaded; native pickers remain available.\n" .. tostring(err),
          vim.log.levels.WARN, { title = "YAP" })
      end
    else
      vim.notify("YAP: Telescope integration could not be loaded; native pickers remain available.\n" .. tostring(telescope),
        vim.log.levels.WARN, { title = "YAP" })
    end
  end
  return M
end
return M
