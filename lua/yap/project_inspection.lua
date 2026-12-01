local M = {}

local excluded = {
  [".git"] = true, ["build"] = true, ["node_modules"] = true,
  ["vendor"] = true, [".venv"] = true, ["target"] = true,
  ["dist"] = true, [".cache"] = true, ["__pycache__"] = true,
  [".pytest_cache"] = true, [".tox"] = true,
}

local function collect(root, predicate)
  local config = require("yap.project_config").load(root) or {}
  local configured_build = vim.fs.relpath(root, vim.fs.joinpath(root, config.build_directory or "build"))
  local found, pending = {}, { root }
  while #pending > 0 and #found < 1000 do
    local directory = table.remove(pending)
    local ok, iterator, state, control = pcall(vim.fs.dir, directory)
    if ok and iterator then
      local directories, files = {}, {}
      for name, kind in iterator, state, control do
        local path = vim.fs.joinpath(directory, name)
        local relative = vim.fs.relpath(root, path)
        local in_build = configured_build and relative and (relative == configured_build
          or relative:sub(1, #configured_build + 1) == configured_build .. "/")
        if kind == "directory" and not excluded[name] and not in_build then
          directories[#directories + 1] = path
        elseif kind == "file" and predicate(name) then
          files[#files + 1] = path
        end
      end
      table.sort(directories)
      table.sort(files)
      for _, path in ipairs(files) do
        found[#found + 1] = path
        if #found >= 1000 then break end
      end
      for index = #directories, 1, -1 do pending[#pending + 1] = directories[index] end
    end
  end
  return found
end
local function languages(root)
  local result = {}
  local has_c_sources, has_cpp_sources, has_c_headers = false, false, false
  local extensions = {
    c = "C", h = "C", cc = "C++", cpp = "C++", cxx = "C++",
    hpp = "C++", hh = "C++", hxx = "C++", sh = "Bash", bash = "Bash", bats = "Bash",
    py = "Python", lua = "Lua", rs = "Rust", go = "Go", js = "JavaScript",
    mjs = "JavaScript", ts = "TypeScript", java = "Java", rb = "Ruby",
    php = "PHP", cs = "C#", swift = "Swift", kt = "Kotlin",
  }
  for _, path in ipairs(collect(root, function() return true end)) do
    local ext = path:match("%.([%w]+)$")
    if ext and ext:lower() == "c" then has_c_sources = true end
    if ext and ext:lower() == "cpp" or ext and ext:lower() == "cc" or ext and ext:lower() == "cxx" then
      has_cpp_sources = true
    end
    local language = ext and extensions[ext:lower()] or nil
    if ext and ext:lower() == "h" then
      has_c_headers = true
    elseif language then
      result[language] = true
    elseif not ext then
      local first = vim.fn.readfile(path, "", 1)[1] or ""
      if first:match("^#!.*bash") then result.Bash = true end
    end
  end
  if has_c_headers then
    if has_c_sources then
      result.C = true
    elseif has_cpp_sources then
      result["C++"] = true
    else
      -- A header-only tree does not reveal whether .h files are C or C++.
      result["C/C++ headers"] = true
    end
  end
  local list = {}
  for name in pairs(result) do list[#list + 1] = name end
  table.sort(list)
  return list, has_c_sources
end

local function tools()
  local names = { "bash", "bats", "clang", "clangd", "clang-format", "gcc", "cc", "cmake", "ctest", "meson", "make", "gmake", "ninja" }
  local result = {}
  for _, name in ipairs(names) do
    local path = vim.fn.exepath(name)
    if path ~= "" then result[name] = path end
  end
  return result
end

function M.inspect(path)
  local projects = require("yap.projects")
  local root = projects.get_root(path)
  local config, config_error = require("yap.project_config").load(root)
  local has_project_config = vim.fn.filereadable(vim.fs.joinpath(root, ".yap", "project.json")) == 1
  config = config or {}
  local detected_languages, has_c_sources = languages(root)
  local cmake_build_directory = vim.fs.joinpath(root, config.build_directory or "build")
  local test_systems = require("yap.test_systems")
  local detected = test_systems.available(root)
  local build_systems = {}
  local _, scripts = projects.list_build_scripts(root)
  if #scripts > 0 then build_systems[#build_systems + 1] = "shell" end
  if require("yap.makefile").find(root) then build_systems[#build_systems + 1] = "make" end
  for _, pair in ipairs({
    { "cmake", "CMakeLists.txt" }, { "meson", "meson.build" },
    { "ninja", "build.ninja" },
  }) do
    local marker = vim.fs.joinpath(root, pair[2])
    local in_build = pair[1] == "ninja" and vim.fs.joinpath(root, config.build_directory or "build", "build.ninja") or nil
    if vim.fn.filereadable(marker) == 1 or (in_build and vim.fn.filereadable(in_build) == 1) then
      build_systems[#build_systems + 1] = pair[1]
    end
  end
  return {
    root = root,
    name = vim.fn.fnamemodify(root, ":t"),
    has_project_config = has_project_config,
    config_error = has_project_config and config_error or nil,
    languages = detected_languages,
    has_c_sources = has_c_sources,
    build_systems = build_systems,
    build_system = projects.detect_build_system(root),
    configured_build_system = config.build_system,
    test_systems = detected,
    preferred_test_system = config.test_system,
    tools = tools(),
    has_cmake = vim.fn.filereadable(vim.fs.joinpath(root, "CMakeLists.txt")) == 1,
    cmake_configured = vim.fn.filereadable(vim.fs.joinpath(cmake_build_directory, "CMakeCache.txt")) == 1,
    has_meson = vim.fn.filereadable(vim.fs.joinpath(root, "meson.build")) == 1,
    has_makefile = require("yap.makefile").find(root) ~= nil,
    makefile_path = require("yap.makefile").find(root),
  }
end

function M.has_language(info, language)
  return vim.tbl_contains(info.languages or {}, language)
end

return M
