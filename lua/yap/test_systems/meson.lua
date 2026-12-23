local M = {}
local projects = require("yap.projects")

local function build_directory(root)
  local config = require("yap.project_config").load(root)
  return vim.fs.joinpath(root, (config and config.build_directory) or "build")
end

function M.detect(root, config)
  local files = vim.fs.find("meson.build", { path = root, type = "file", follow = true })
  local ignored = { [".git"] = true, ["build"] = true, ["node_modules"] = true, ["vendor"] = true,
    [".venv"] = true, ["target"] = true, ["dist"] = true, [".cache"] = true }
  local configured_build = vim.fs.relpath(root, build_directory(root))
  for _, path in ipairs(files) do
    local relative = vim.fs.relpath(root, path) or ""
    relative = relative:gsub("\\", "/")
    local first = relative:match("^([^/]+)")
    local in_build = configured_build and (relative == configured_build
      or relative:sub(1, #configured_build + 1) == configured_build .. "/")
    if not in_build and not ignored[first] then
      local content = table.concat(vim.fn.readfile(path), "\n")
      if content:match("^%s*test%s*%(") or content:match("\n%s*test%s*%(") then return true end
    end
  end
  return false
end

function M.discover(root)
  local directory = build_directory(root)
  if vim.fn.isdirectory(directory) ~= 1
    or vim.fn.filereadable(vim.fs.joinpath(directory, "meson-private", "coredata.dat")) ~= 1 then
    return {}
  end
  local meson = vim.fn.exepath("meson")
  if meson == "" then return {}, "meson is not installed or available in PATH" end

  local configure = vim.system({ meson, "setup", "--reconfigure", directory, root }, {
    cwd = root, text = true,
  }):wait()
  if configure.code ~= 0 then
    return {}, vim.trim((configure.stderr or "") .. "\n" .. (configure.stdout or ""))
  end
  local result = vim.system({ meson, "introspect", "--tests", directory }, {
    cwd = root, text = true,
  }):wait()
  if result.code ~= 0 then return {}, vim.trim(result.stderr or "Meson test discovery failed") end

  local ok, data = pcall(vim.json.decode, result.stdout or "")
  if not ok or type(data) ~= "table" then return {}, "Meson returned invalid test discovery data" end
  local names = {}
  for _, test in ipairs(data) do
    if type(test.name) == "string" then names[#names + 1] = test.name end
  end
  table.sort(names)
  if #names == 0 then return {} end
  return names
end

function M.discover_async(root, callback)
  local directory = build_directory(root)
  if vim.fn.isdirectory(directory) ~= 1
    or vim.fn.filereadable(vim.fs.joinpath(directory, "meson-private", "coredata.dat")) ~= 1 then
    return callback({})
  end
  local meson = vim.fn.exepath("meson")
  if meson == "" then return callback({}, "meson is not installed or available in PATH") end
  vim.system({ meson, "setup", "--reconfigure", directory, root }, { cwd = root, text = true }, function(configure)
    vim.schedule(function()
      if configure.code ~= 0 then
        return callback({}, vim.trim((configure.stderr or "") .. "\n" .. (configure.stdout or "")))
      end
      vim.system({ meson, "introspect", "--tests", directory }, { cwd = root, text = true }, function(result)
        vim.schedule(function()
          if result.code ~= 0 then return callback({}, vim.trim(result.stderr or "Meson test discovery failed")) end
          local ok, data = pcall(vim.json.decode, result.stdout or "")
          if not ok or type(data) ~= "table" then return callback({}, "Meson returned invalid test discovery data") end
          local names = {}
          for _, test in ipairs(data) do
            if type(test.name) == "string" then names[#names + 1] = test.name end
          end
          table.sort(names)
          callback(names)
        end)
      end)
    end)
  end)
end

function M.run(root, selected)
  local meson = vim.fn.exepath("meson")
  if meson == "" then return vim.notify("meson is not installed or available in PATH", vim.log.levels.ERROR) end
  local directory = build_directory(root)
  local configured = vim.fn.filereadable(vim.fs.joinpath(directory, "meson-private", "coredata.dat")) == 1
  local setup = { meson, "setup" }
  if configured then setup[#setup + 1] = "--reconfigure" end
  setup[#setup + 1] = directory
  setup[#setup + 1] = root
  local function fail(stage, result)
    local detail = vim.trim((result.stderr or "") .. "\n" .. (result.stdout or ""))
    vim.notify(stage .. " failed.\n" .. detail, vim.log.levels.ERROR, { title = "YAP Tests" })
  end
  vim.system(setup, { cwd = root, text = true }, function(configure)
    vim.schedule(function()
      if configure.code ~= 0 then return fail("Meson configuration", configure) end
      vim.system({ meson, "compile", "-C", directory }, { cwd = root, text = true }, function(build)
        vim.schedule(function()
          if build.code ~= 0 then return fail("Meson build", build) end
          local args = { "test", "-C", directory, "--print-errorlogs" }
          if selected and selected ~= "" and selected ~= "All tests" then args[#args + 1] = selected end
          projects.run_task({ command = meson, args = args, label = "Meson tests" }, root)
        end)
      end)
    end)
  end)
end

return M
