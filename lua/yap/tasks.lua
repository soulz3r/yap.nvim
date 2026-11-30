local M = {}
local projects = require("yap.projects")
local project_config = require("yap.project_config")
local builtins = {
  { name = "build", label = "Build", description = "Build the current project" },
  { name = "run", label = "Build and run", description = "Build and execute the project" },
  { name = "clean", label = "Clean", description = "Remove generated build artifacts" },
  { name = "rebuild", label = "Rebuild", description = "Clean and build the project" },
  { name = "test", label = "Run tests", description = "Discover and run project tests" },
  { name = "debug", label = "Build and debug", description = "Build the project and launch nvim-dap" },
}

local function valid_task(task)
  if type(task) ~= "table" then return false, "task must be an object" end
  if type(task.command) ~= "string" or vim.trim(task.command) == "" then return false, "task.command must be a non-empty executable" end
  if task.args ~= nil then
    if type(task.args) ~= "table" then return false, "task.args must be an array" end
    for _, arg in ipairs(task.args) do if type(arg) ~= "string" then return false, "task arguments must be strings" end end
  end
  if task.cwd ~= nil and type(task.cwd) ~= "string" then return false, "task.cwd must be a string" end
  if task.label ~= nil and type(task.label) ~= "string" then return false, "task.label must be a string" end
  if task.description ~= nil and type(task.description) ~= "string" then return false, "task.description must be a string" end
  if task.env ~= nil then
    if type(task.env) ~= "table" then return false, "task.env must be an object" end
    for key, value in pairs(task.env) do
      if type(key) ~= "string" or type(value) ~= "string" then return false, "task.env must contain string keys and values" end
    end
  end
  return true
end
M.validate_task = valid_task

function M.list(root)
  root = projects.get_root(root)
  local items = vim.deepcopy(builtins)
  local config = project_config.load(root)
  for name, task in pairs(config and config.tasks or {}) do
    if type(name) == "string" then
      local valid = valid_task(task)
      if valid then items[#items + 1] = { name = name, label = task.label or name, description = task.description or task.command, custom = true } end
    end
  end
  table.sort(items, function(a, b)
    if a.custom ~= b.custom then return not a.custom end
    return a.label:lower() < b.label:lower()
  end)
  return items
end

function M.run(name, root)
  root = projects.get_root(root)
  if name == "build" then return projects.build(root) end
  if name == "run" then return projects.run(root) end
  if name == "clean" then return projects.clean(root) end
  if name == "rebuild" then return projects.rebuild(root) end
  if name == "test" then return require("yap.tests").open(root) end
  if name == "debug" then return require("yap.dap").launch() end
  local config, err = project_config.load(root)
  if not config then return vim.notify(err or "No YAP project configuration found", vim.log.levels.WARN) end
  local task = config.tasks and config.tasks[name]
  local valid, validation_err = valid_task(task)
  if not valid then return vim.notify(validation_err or ("Unknown task: " .. name), vim.log.levels.ERROR) end
  return projects.run_task(task, root)
end

function M.open(root)
  vim.ui.select(M.list(root), {
    prompt = "YAP project tasks",
    format_item = function(item) return item.label .. (item.description and "  ·  " .. item.description or "") end,
  }, function(choice) if choice then M.run(choice.name, root) end end)
end

function M.setup(opts)
  opts = opts or {}
  if opts.enabled == false then return end
  vim.api.nvim_create_user_command("YapTasks", function() M.open() end, { desc = "Choose a YAP project task" })
  vim.api.nvim_create_user_command("YapTask", function(args) M.run(args.args) end, { nargs = 1, desc = "Run a named YAP project task" })
  if opts.keymaps ~= false then vim.keymap.set("n", "<leader>pt", M.open, { desc = "YAP: Project tasks" }) end
end
return M
