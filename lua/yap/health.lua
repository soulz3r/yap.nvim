local M = {}

local function report(level, message)
  local fn = vim.health[level]
  if fn then fn(message) end
end

local function executable(name, required)
  local path = vim.fn.exepath(name)
  if path ~= "" then
    report("ok", name .. ": " .. path)
  elseif required then
    report("warn", name .. " was not found in PATH.")
  else
    report("info", name .. " is optional and was not found.")
  end
end

function M.check()
  vim.health.start("YAP")
  local version = vim.version()
  if version.major > 0 or (version.major == 0 and version.minor >= 11) then
    report("ok", ("Neovim %d.%d.%d"):format(version.major, version.minor, version.patch))
  else
    report("warn", ("Neovim %d.%d.%d detected; YAP is tested with Neovim 0.11+."):format(version.major, version.minor, version.patch))
  end

  local config = require("yap.config")
  report(vim.fn.isdirectory(config.projects_dir) == 1 and "ok" or "warn",
    "Projects directory: " .. config.projects_dir)

  local git = vim.fn.exepath("git")
  report(git ~= "" and "ok" or "info", git ~= ""
    and ("Git (used only for repository cloning): " .. git)
    or "Git is optional and only needed to clone repositories.")
  executable("clang", false)
  executable("cc", false)
  executable("bash", false)
  executable("cmake", false)
  executable("ctest", false)
  executable("make", false)
  executable("gmake", false)
  executable("ninja", false)
  executable("meson", false)

  local telescope_ok, telescope = pcall(require, "telescope")
  local project_ok, project = pcall(require, "telescope._extensions.project")
  if telescope_ok and project_ok then
    report("ok", "Telescope and telescope-project are available.")
  else
    report("error", "Telescope and telescope-project are required. Install nvim-telescope/telescope.nvim and nvim-telescope/telescope-project.nvim.")
    if not telescope_ok then report("error", "Could not load Telescope: " .. tostring(telescope)) end
    if not project_ok then report("error", "Could not load telescope-project: " .. tostring(project)) end
  end

  local registry_ok, registry = pcall(require, "yap.project_registry")
  if registry_ok then
    local valid, count_or_error = registry.check()
    report(valid and "ok" or "error", valid
      and ("Project registry is readable (%d saved projects)."):format(count_or_error)
      or ("Project registry problem: " .. tostring(count_or_error)))
  else
    report("error", "Could not load the project registry: " .. tostring(registry))
  end

  local projects = require("yap.projects")
  local root = projects.get_root()
  if vim.fn.isdirectory(root) == 1 then
    report("ok", "Current project: " .. root)
    report(projects.detect_build_system(root) and "ok" or "info",
      "Build system: " .. (projects.detect_build_system(root) or "not detected"))
  else
    report("info", "No current project directory could be detected.")
  end
end

return M
