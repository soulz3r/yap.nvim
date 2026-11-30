local M = {}

local function registry_path()
  local directory = vim.fn.stdpath("state") .. "/yap"
  vim.fn.mkdir(directory, "p")
  return directory .. "/projects.json"
end

local function normalize(root)
  root = vim.fs.normalize(vim.fn.fnamemodify(root, ":p"))
  return vim.fn.has("win32") == 1 and root:lower() or root
end

local function read()
  local path = registry_path()
  if vim.fn.filereadable(path) ~= 1 then
    path = vim.fn.stdpath("state") .. "/soul/projects.json"
    if vim.fn.filereadable(path) ~= 1 then return {} end
  end
  local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
  if not ok or type(data) ~= "table" then
    return nil, "YAP project registry is invalid JSON; refusing to overwrite it: " .. tostring(data)
  end
  if data._ignored ~= nil and type(data._ignored) ~= "table" then
    return nil, "YAP project registry has an invalid _ignored field"
  end
  for key, entry in pairs(data) do
    if key ~= "_ignored" and (type(key) ~= "string" or type(entry) ~= "table" or type(entry.root) ~= "string") then
      return nil, "YAP project registry contains an invalid project entry"
    end
  end
  return data
end

local function write(data)
  local path = registry_path()
  local temporary = path .. ".tmp-" .. tostring(vim.fn.getpid()) .. "-" .. tostring(vim.uv.hrtime())
  local ok, encoded = pcall(vim.json.encode, data)
  if not ok then return false end
  if vim.fn.writefile({ encoded }, temporary) ~= 0 then return false end
  local renamed = vim.uv.fs_rename(temporary, path)
  return renamed == true
end

function M.get(root)
  if type(root) ~= "string" or root == "" then return nil end
  local data, err = read()
  if not data then return nil, err end
  return data[normalize(root)]
end

function M.update(root, fields)
  if type(root) ~= "string" or root == "" or type(fields) ~= "table" then return false end
  local data, read_err = read()
  if not data then vim.notify(read_err, vim.log.levels.ERROR, { title = "YAP" }); return false end
  local key = normalize(root)
  data._ignored = data._ignored or {}
  data._ignored[key] = nil
  local entry = data[key] or { root = key, created_at = os.time() }
  for name, value in pairs(fields) do entry[name] = value end
  entry.root = key
  entry.updated_at = os.time()
  data[key] = entry
  return write(data)
end

function M.list()
  local entries = {}
  local data, err = read()
  if not data then return entries, err end
  for key, entry in pairs(data) do
    if key ~= "_ignored" and type(entry) == "table" and type(entry.root) == "string" then
      entries[#entries + 1] = entry
    end
  end
  table.sort(entries, function(a, b)
    return (a.last_opened or a.updated_at or 0) > (b.last_opened or b.updated_at or 0)
  end)
  return entries
end

function M.is_ignored(root)
  if type(root) ~= "string" or root == "" then return false end
  local data = read()
  local ignored = data and data._ignored
  return type(ignored) == "table" and ignored[normalize(root)] == true or false
end

-- Forget a project from YAP's picker without touching its files.
function M.remove(root)
  if type(root) ~= "string" or root == "" then return false end
  local data, read_err = read()
  if not data then vim.notify(read_err, vim.log.levels.ERROR, { title = "YAP" }); return false end
  local key = normalize(root)
  data[key] = nil
  data._ignored = data._ignored or {}
  data._ignored[key] = true
  return write(data)
end

-- Clear the visible project list while remembering discovered directories as ignored.
function M.clear()
  local data, read_err = read()
  if not data then vim.notify(read_err, vim.log.levels.ERROR, { title = "YAP" }); return false end
  data._ignored = data._ignored or {}
  for key, entry in pairs(data) do
    if key ~= "_ignored" and type(entry) == "table" and type(entry.root) == "string" then
      data._ignored[normalize(entry.root)] = true
      data[key] = nil
    end
  end
  return write(data)
end

-- Remove registry records whose project directories no longer exist.
function M.prune()
  local data, read_err = read()
  if not data then vim.notify(read_err, vim.log.levels.ERROR, { title = "YAP" }); return false end
  local removed = 0
  for key, entry in pairs(data) do
    if key ~= "_ignored" and type(entry) == "table" and type(entry.root) == "string"
      and vim.fn.isdirectory(entry.root) ~= 1
    then
      data[key] = nil
      removed = removed + 1
    end
  end
  if type(data._ignored) == "table" then
    for root in pairs(data._ignored) do
      if vim.fn.isdirectory(root) ~= 1 then data._ignored[root] = nil end
    end
  end
  return write(data), removed
end

function M.status(root)
  root = root or vim.api.nvim_buf_get_name(0)
  if root == "" then root = vim.fn.getcwd() end
  local markers = { ".git", "compile_commands.json", "compile_flags.txt", "CMakeLists.txt", "Makefile", "build.sh", "build.bat", "build_all.sh", "build_all.bat" }
  local directory = vim.fn.isdirectory(root) == 1 and root or vim.fs.dirname(root)
  local project = vim.fs.root(directory, markers)
  if not project then return "" end
  return "󰉋 " .. vim.fn.fnamemodify(project, ":t")
end

function M.touch(root)
  return M.update(root, { last_opened = os.time() })
end

return M
