local M = {}
local string_fields = { "name", "language", "standard", "build_system", "build_directory", "executable", "compiler", "debugger" }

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
  for _, key in ipairs({ "build_directory", "executable" }) do
    local value = config[key]
    if value ~= nil then
      local normalized = value:gsub("\\\\", "/")
      if normalized == "" or normalized:sub(1, 1) == "/" or normalized:match("^%a:/")
        or normalized == ".." or normalized:match("^%.%./")
        or normalized:match("/%.%./") or normalized:match("/%.%.$")
      then
        return false, key .. " must be a relative path inside the project"
      end
    end
  end
  if config.tasks ~= nil and type(config.tasks) ~= "table" then return false, "tasks must be an object" end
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
  local file = M.path(root)
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  local ok, encoded = pcall(vim.json.encode, config)
  if not ok then return false, tostring(encoded) end
  local temporary = file .. ".tmp"
  if vim.fn.writefile({ encoded }, temporary) ~= 0 then return false, "could not write temporary project configuration" end
  local renamed, rename_err = vim.uv.fs_rename(temporary, file)
  if not renamed then vim.fn.delete(temporary); return false, rename_err or "could not replace project configuration" end
  return true
end

function M.update(root, fields)
  if type(fields) ~= "table" then return false, "fields must be a table" end
  local config = M.load(root) or { version = 1 }
  for key, value in pairs(fields) do config[key] = vim.deepcopy(value) end
  return M.save(root, config)
end
return M
