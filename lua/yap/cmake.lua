local M = {}
local projects = require("yap.projects")
-- Compatibility facade: all operations share YAP's project process engine and output UI.
function M.configure(path) return projects.configure(path) end
function M.build(path) return projects.build_cmake(path) end
function M.clean(path)
  local root = projects.get_root(path)
  if vim.fn.exepath("cmake") == "" then
    return vim.notify("cmake is not installed or available in PATH.", vim.log.levels.ERROR, { title = "YAP CMake" })
  end
  if not require("yap.tasks").can_clean(root, "cmake") then
    return vim.notify("Configure this CMake project before cleaning its build directory.", vim.log.levels.INFO, { title = "YAP CMake" })
  end
  vim.ui.select({ { label = "Cancel", confirm = false }, { label = "Clean CMake build", confirm = true } }, {
    prompt = "Clean the CMake build directory?\n" .. root .. "\nGenerated binaries and object files will be removed; the CMake cache and project sources are kept.",
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice and choice.confirm then projects.clean_cmake(root) end
  end)
end
function M.run(path) return projects.run_cmake(path) end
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
    -- The <leader>p group uses the project's preferred build system.
    -- The <leader>m group always targets CMake explicitly.
    vim.keymap.set("n", "<leader>mc", M.configure, { desc = "CMake: Configure project" })
    vim.keymap.set("n", "<leader>mb", M.build, { desc = "CMake: Build project" })
    vim.keymap.set("n", "<leader>mr", M.run, { desc = "CMake: Build and run executable" })
    vim.keymap.set("n", "<leader>mC", M.clean, { desc = "CMake: Clean build directory (confirm)" })
    if opts.tests_enabled ~= false then
      vim.keymap.set("n", "<leader>mt", M.test, { desc = "CMake: Run CTest" })
    end
    vim.keymap.set("n", "<leader>mT", M.targets, { desc = "CMake: List targets" })
  end
end
return M
