local M = {}
local configured = false
local enabled = true
local commands_registered = false
local active_root

local function project_program(root)
  local config = require("yap.project_config").load(root)
  if config and config.executable and config.executable ~= "" then
    local path = vim.fs.normalize(vim.fs.joinpath(root, config.executable))
    if vim.fn.executable(path) == 1 then return path end
  end
  local path = require("yap.projects").project_executable(root)
  if vim.fn.executable(path) == 1 then return path end
  local selected = vim.fn.input("Executable: ", root .. "/", "file")
  if selected ~= "" and vim.fn.executable(selected) == 1 then return selected end
  vim.notify("No executable selected or executable is not runnable", vim.log.levels.WARN)
  return nil
end

local function configure_adapter(dap, root)
  local config = require("yap.project_config").load(root) or {}
  local candidates = {}
  if config.debugger and config.debugger ~= "" then candidates[#candidates + 1] = config.debugger end
  candidates[#candidates + 1] = "lldb-dap"
  candidates[#candidates + 1] = "codelldb"
  for _, candidate in ipairs(candidates) do
    if candidate == "lldb" then candidate = "lldb-dap" end
    if candidate == "codelldb" then
      local path = vim.fn.exepath("codelldb")
      if path ~= "" then
        dap.adapters.yap_lldb = {
          type = "server", port = "${port}",
          executable = { command = path, args = { "--port", "${port}" } },
        }
        return true
      end
    elseif type(candidate) == "string" and candidate ~= "" then
      local path = vim.fn.executable(candidate) == 1 and candidate or vim.fn.exepath(candidate)
      if path ~= "" then
        dap.adapters.yap_lldb = { type = "executable", command = path, name = "lldb" }
        return true
      end
    end
  end
  vim.notify("YAP: install lldb-dap or codelldb, or set project debugger in .yap/project.json", vim.log.levels.WARN)
  return false
end

function M.setup(opts)
  opts = opts or {}
  enabled = opts.enabled ~= false
  if not enabled then return false end
  if configured then return true end
  local ok, dap = pcall(require, "dap")
  if not ok then
    if opts.notify_missing then vim.notify("YAP: nvim-dap is not installed; debugging integration is disabled", vim.log.levels.INFO) end
    return false
  end
  if not configure_adapter(dap, require("yap.projects").get_root()) then return false end
  local function root() return active_root or require("yap.projects").get_root() end
  local function arguments()
    local metadata = require("yap.project_registry").get(root()) or {}
    if type(metadata.last_args) == "table" then return vim.deepcopy(metadata.last_args) end
    local args, err = require("yap.projects").parse_args(vim.fn.input("Arguments: "))
    if not args then vim.notify(err, vim.log.levels.ERROR); return {} end
    return args
  end
  local configs = {
    { name = "Launch C/C++ project", type = "yap_lldb", request = "launch", program = function() return project_program(root()) end, args = {}, cwd = root, stopOnEntry = false },
    { name = "Launch with arguments", type = "yap_lldb", request = "launch", program = function() return project_program(root()) end, args = arguments, cwd = root, stopOnEntry = false },
    { name = "Attach to process", type = "yap_lldb", request = "attach", pid = function() return require("dap.utils").pick_process() end, cwd = root },
  }
  dap.configurations = dap.configurations or {}
  for _, ft in ipairs({ "c", "cpp" }) do
    dap.configurations[ft] = dap.configurations[ft] or {}
    local existing = {}
    for _, item in ipairs(dap.configurations[ft]) do
      if type(item.name) == "string" then existing[item.name] = true end
    end
    for _, item in ipairs(configs) do if not existing[item.name] then dap.configurations[ft][#dap.configurations[ft]+1] = vim.deepcopy(item) end end
  end
  configured = true
  if not commands_registered then
    vim.api.nvim_create_user_command("YapDebug", function() M.launch() end, {
      desc = "Build and debug the current C/C++ project",
    })
    commands_registered = true
  end
  return true
end

function M.available()
  return enabled and configured
end

function M.launch(path)
  if not enabled then return vim.notify("YAP debugging is disabled in the plugin configuration", vim.log.levels.INFO) end
  local ok, dap = pcall(require, "dap")
  if not ok then return vim.notify("Install nvim-dap to use YAP debugging", vim.log.levels.WARN) end
  if not configured and not M.setup({ keymaps = false }) then return end
  active_root = require("yap.projects").get_root(path)
  if not configure_adapter(dap, active_root) then active_root = nil; return end
  return require("yap.projects").build(active_root, nil, function(success)
    if success then
      dap.continue()
    else
      active_root = nil
    end
  end)
end

function M.stop()
  local ok, dap = pcall(require, "dap")
  if not ok then return false end
  dap.terminate()
  active_root = nil
  return true
end

function M.is_configured() return configured end
return M
