local M = {}
local project_config = require("yap.project_config")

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

return M
