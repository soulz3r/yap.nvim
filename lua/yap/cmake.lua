local M = {}
local projects = require("yap.projects")
-- Compatibility facade: all operations share YAP's project process engine and output UI.
function M.configure(path) return projects.configure(path) end
function M.build(path) return projects.build(path) end
function M.clean(path) return require("yap.actions").clean(projects.get_root(path)) end
function M.run(path, args) return projects.run(path, args) end
function M.test(path)
  local root = projects.get_root(path)
  local ctest = require("yap.test_systems.ctest")
  if not ctest.detect(root, require("yap.project_config").load(root)) then
    return vim.notify("No registered CTest suite was detected in this CMake project.", vim.log.levels.INFO, { title = "YAP CMake" })
  end
  return ctest.run(root)
end
function M.targets(path)
  local root = projects.get_root(path)
  local config = require("yap.project_config").load(root)
  local directory = vim.fs.joinpath(root, (config and config.build_directory) or "build")
  if vim.fn.filereadable(vim.fs.joinpath(directory, "CMakeCache.txt")) ~= 1 then
    return vim.notify("Configure the CMake project before listing its targets.", vim.log.levels.INFO, { title = "YAP CMake" })
  end
  local cmake = vim.fn.exepath("cmake")
  if cmake == "" then return vim.notify("cmake is not installed or available in PATH", vim.log.levels.ERROR) end
  return projects.run_task({ command = cmake, args = { "--build", directory, "--target", "help" } }, root)
end
function M.setup(opts)
  opts = opts or {}
  if opts.enabled == false then return end
  local commands = {
    YapCMakeConfigure = M.configure, YapCMakeBuild = M.build, YapCMakeRun = M.run,
    YapCMakeClean = M.clean, YapCMakeTargets = M.targets,
  }
  if opts.tests_enabled ~= false then commands.YapCMakeTest = M.test end
  for name, callback in pairs(commands) do vim.api.nvim_create_user_command(name, callback, { desc = name:gsub("YapCMake", "CMake ") }) end
  if opts.keymaps ~= false then
    vim.keymap.set("n", "<leader>mc", M.configure, { desc = "CMake: Configure project" })
    vim.keymap.set("n", "<leader>mb", M.build, { desc = "CMake: Build project" })
    vim.keymap.set("n", "<leader>mr", M.run, { desc = "CMake: Run project" })
    vim.keymap.set("n", "<leader>mC", M.clean, { desc = "CMake: Clean project" })
    if opts.tests_enabled ~= false then
      vim.keymap.set("n", "<leader>mt", M.test, { desc = "CMake: Run tests" })
    end
    vim.keymap.set("n", "<leader>mT", M.targets, { desc = "CMake: List targets" })
  end
end
return M
