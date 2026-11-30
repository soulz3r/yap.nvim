local M = {}
local configured = false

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

function M.setup(opts)
  opts = opts or {}
  if opts.enabled == false then return false end
  local ok, dap = pcall(require, "dap")
  if not ok then
    if opts.notify_missing then vim.notify("YAP: nvim-dap is not installed; debugging integration is disabled", vim.log.levels.INFO) end
    return false
  end
  local lldb, codelldb = vim.fn.exepath("lldb-dap"), vim.fn.exepath("codelldb")
  if lldb ~= "" then
    dap.adapters.yap_lldb = { type = "executable", command = lldb, name = "lldb" }
  elseif codelldb ~= "" then
    dap.adapters.yap_lldb = { type = "server", port = "${port}", executable = { command = codelldb, args = { "--port", "${port}" } } }
  else
    vim.notify("YAP: install lldb-dap or codelldb for C/C++ debugging", vim.log.levels.WARN)
    return false
  end
  local function root() return require("yap.projects").get_root() end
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
  dap.configurations.c, dap.configurations.cpp = configs, vim.deepcopy(configs)
  configured = true
  return true
end
function M.is_configured() return configured end
return M
