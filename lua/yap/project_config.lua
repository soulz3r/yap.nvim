local M = {}
local string_fields = { "name", "language", "standard", "build_system", "build_directory", "executable", "compiler", "debugger", "test_system" }

local function path(root)
  return vim.fs.joinpath(root, ".yap", "project.json")
end

local function validate(config)
  if type(config) ~= "table" then return false, "project configuration must be an object" end
  if config.version ~= nil and config.version ~= 1 then return false, "unsupported YAP project configuration version" end
  for _, key in ipairs(string_fields) do
    if config[key] ~= nil and type(config[key]) ~= "string" then return false, key .. " must be a string" end
  end
  if config.build_system ~= nil and not vim.tbl_contains({ "shell", "cmake", "meson", "make", "ninja" }, config.build_system) then
    return false, "build_system must be shell, cmake, meson, make, or ninja"
  end
  if config.test_system ~= nil and not vim.tbl_contains({ "none", "ctest", "meson", "bats", "bash", "script", "make" }, config.test_system) then
    return false, "test_system must be none, ctest, meson, make, bats, or script"
  end
  if config.test_system == "ctest" and config.build_system ~= "cmake" then
    return false, "CTest requires the CMake build system"
  end
  if config.test_system == "meson" and config.build_system ~= "meson" then
    return false, "Meson tests require the Meson build system"
  end
  for _, key in ipairs({ "build_directory", "executable" }) do
    local value = config[key]
    if value ~= nil then
      local normalized = value:gsub("\\", "/")
      if normalized == "" or normalized:find("%z") or normalized:sub(1, 1) == "/" or normalized:match("^%a:") or normalized:match("^//") then
        return false, key .. " must be a relative path inside the project"
      end
      for component in normalized:gmatch("[^/]+") do
        if component == ".." or component == "." then return false, key .. " must not contain dot or parent components" end
      end
    end
  end
  if config.tasks ~= nil then
    if type(config.tasks) ~= "table" then return false, "tasks must be an object" end
    for name, task in pairs(config.tasks) do
      if type(name) ~= "string" or name == "" or type(task) ~= "table" then return false, "invalid task entry" end
      if type(task.command) ~= "string" or vim.trim(task.command) == "" then return false, "each task requires a command" end
      if task.args ~= nil then
        if type(task.args) ~= "table" then return false, "task args must be an array" end
        local count, maximum = 0, 0
        for index, arg in pairs(task.args) do
          if type(index) ~= "number" or index < 1 or index % 1 ~= 0 then return false, "task args must be a dense array" end
          if type(arg) ~= "string" then return false, "task args must be strings" end
          count, maximum = count + 1, math.max(maximum, index)
        end
        if count ~= maximum then return false, "task args must not contain missing entries" end
      end
      if task.cwd ~= nil and type(task.cwd) ~= "string" then return false, "task cwd must be a string" end
      if task.env ~= nil then
        if type(task.env) ~= "table" then return false, "task env must be an object" end
        for k,v in pairs(task.env) do if type(k) ~= "string" or type(v) ~= "string" then return false, "task env must contain strings" end end
      end
    end
  end
  return true
end

function M.validate(config) return validate(config) end
function M.path(root) return path(vim.fs.normalize(vim.fn.fnamemodify(root, ":p"))) end

function M.load(root)
  if type(root) ~= "string" or root == "" then return nil, "project root is required" end
  local file = M.path(root)
  if vim.fn.filereadable(file) ~= 1 then return nil, "project configuration not found" end
  local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(file), "\n"))
  if not ok then return nil, "invalid project configuration JSON: " .. tostring(data) end
  local valid, err = validate(data)
  if not valid then return nil, err end
  data.version = 1
  return data
end

function M.save(root, config)
  if type(root) ~= "string" or root == "" then return false, "project root is required" end
  config = vim.deepcopy(config or {})
  config.version = 1
  local valid, err = validate(config)
  if not valid then return false, err end
  local normalized_root = vim.fs.normalize(vim.fn.fnamemodify(root, ":p"))
  if vim.fn.isdirectory(normalized_root) ~= 1 then return false, "project directory does not exist" end
  local file = M.path(normalized_root)
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  local ok, encoded = pcall(vim.json.encode, config)
  if not ok then return false, tostring(encoded) end
  local temporary = file .. ".tmp-" .. tostring(vim.fn.getpid()) .. "-" .. tostring(vim.uv.hrtime())
  if vim.fn.writefile({ encoded }, temporary) ~= 0 then return false, "could not write temporary project configuration" end
  local renamed, rename_err = vim.uv.fs_rename(temporary, file)
  if not renamed then vim.fn.delete(temporary); return false, rename_err or "could not replace project configuration" end
  return true
end

function M.update(root, fields)
  if type(fields) ~= "table" then return false, "fields must be a table" end
  local config, load_err = M.load(root)
  if not config then
    if load_err ~= "project configuration not found" then return false, "refusing to overwrite invalid project configuration: " .. tostring(load_err) end
    config = { version = 1 }
  end
  for key, value in pairs(fields) do config[key] = vim.deepcopy(value) end
  return M.save(root, config)
end
return M
