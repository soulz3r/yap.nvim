local M = {}
local projects = require("yap.projects")
local project_config = require("yap.project_config")
local tests_enabled = true
local builtins = {
  { name = "build", label = "Build", description = "Build the current project" },
  { name = "run", label = "Build and run", description = "Build and execute the project" },
  { name = "clean", label = "Clean", description = "Review and confirm before running the project clean command" },
  { name = "rebuild", label = "Rebuild", description = "Review and confirm before cleaning and rebuilding" },
  { name = "test", label = "Run tests", description = "Discover and run project tests" },
  { name = "debug", label = "Build and debug", description = "Build the project and launch nvim-dap" },
}

local function valid_task(task)
  if type(task) ~= "table" then return false, "task must be an object" end
  if type(task.command) ~= "string" or vim.trim(task.command) == "" then return false, "task.command must be a non-empty executable" end
  if task.args ~= nil then
    if type(task.args) ~= "table" then return false, "task.args must be an array" end
    local count, maximum = 0, 0
    for index, arg in pairs(task.args) do
      if type(index) ~= "number" or index < 1 or index % 1 ~= 0 then return false, "task.args must be a dense array" end
      if type(arg) ~= "string" then return false, "task arguments must be strings" end
      count, maximum = count + 1, math.max(maximum, index)
    end
    if count ~= maximum then return false, "task.args must not contain missing entries" end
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

local function has_clean_action(root, forced_system)
  local config = project_config.load(root) or {}
  local systems = forced_system and { forced_system }
    or config.build_system and { config.build_system }
    or { "shell", "cmake", "meson", "make", "ninja" }
  for _, build_system in ipairs(systems) do
    if build_system == "shell" then
      local names = vim.fn.has("win32") == 1
        and { "clean_all.bat", "clean.bat", "clean_all.sh", "clean.sh" }
        or { "clean_all.sh", "clean.sh" }
      for _, name in ipairs(names) do
        if vim.fn.filereadable(vim.fs.joinpath(root, name)) == 1 then return true end
      end
    elseif build_system == "cmake" then
      local directory = vim.fs.joinpath(root, config.build_directory or "build")
      if vim.fn.filereadable(vim.fs.joinpath(root, "CMakeLists.txt")) == 1
        and vim.fn.filereadable(vim.fs.joinpath(directory, "CMakeCache.txt")) == 1 then return true end
    elseif build_system == "meson" then
      local directory = vim.fs.joinpath(root, config.build_directory or "build")
      if vim.fn.filereadable(vim.fs.joinpath(directory, "meson-private", "coredata.dat")) == 1 then return true end
    elseif build_system == "ninja" then
      local directory = vim.fs.joinpath(root, config.build_directory or "build")
      if vim.fn.filereadable(vim.fs.joinpath(root, "build.ninja")) == 1
        or vim.fn.filereadable(vim.fs.joinpath(directory, "build.ninja")) == 1 then return true end
    elseif build_system == "make" then
      local makefile = require("yap.makefile").find(root)
      if makefile then
        for _, line in ipairs(vim.fn.readfile(makefile)) do
          if line:match("^clean%s*:") then return true end
        end
      end
    end
  end
  return false
end
M.can_clean = has_clean_action

function M.list(root)
  root = projects.get_root(root)
  local build_system = projects.detect_build_system(root)
  local items = {}
  for _, item in ipairs(builtins) do
    if (item.name == "build" or item.name == "run") and build_system then
      items[#items + 1] = vim.deepcopy(item)
    elseif (item.name == "clean" or item.name == "rebuild") and has_clean_action(root) then
      items[#items + 1] = vim.deepcopy(item)
    elseif item.name == "test" and tests_enabled and #require("yap.test_systems").available(root) > 0 then
      items[#items + 1] = vim.deepcopy(item)
    elseif item.name == "debug" then
      local ok, dap = pcall(require, "yap.dap")
      if ok and dap.available and dap.available() then items[#items + 1] = vim.deepcopy(item) end
    end
  end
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
  if name == "clean" then return require("yap.actions").clean(root) end
  if name == "rebuild" then return require("yap.actions").rebuild(root) end
  if name == "test" then
    if not tests_enabled then return vim.notify("YAP tests are disabled in the plugin configuration.", vim.log.levels.INFO, { title = "YAP Tasks" }) end
    return require("yap.tests").open(root)
  end
  if name == "debug" then return require("yap.dap").launch(root) end
  local config, err = project_config.load(root)
  if not config then return vim.notify(err or "No YAP project configuration found", vim.log.levels.WARN) end
  local task = config.tasks and config.tasks[name]
  local valid, validation_err = valid_task(task)
  if not valid then return vim.notify(validation_err or ("Unknown task: " .. name), vim.log.levels.ERROR) end
  return projects.run_task(task, root)
end

function M.open(root)
  root = projects.get_root(root)
  local _, config_error = project_config.load(root)
  if config_error and vim.fn.filereadable(vim.fs.joinpath(root, ".yap", "project.json")) == 1 then
    vim.notify("YAP project configuration is invalid; custom tasks and build preferences may be unavailable. Run :YapInspect for details.\n"
      .. tostring(config_error), vim.log.levels.WARN, { title = "YAP Tasks" })
  end
  vim.ui.select(M.list(root), {
    prompt = "YAP project tasks",
    format_item = function(item) return item.label .. (item.description and "  ·  " .. item.description or "") end,
  }, function(choice) if choice then M.run(choice.name, root) end end)
end

function M.setup(opts)
  opts = opts or {}
  tests_enabled = opts.tests_enabled ~= false
  if opts.enabled == false then return end
  vim.api.nvim_create_user_command("YapTasks", function() M.open() end, { desc = "Choose a YAP project task" })
  vim.api.nvim_create_user_command("YapTask", function(args) M.run(args.args) end, { nargs = 1, desc = "Run a named YAP project task" })
end
return M
