local M = {}
local function registry_path()
  local dir = vim.fn.stdpath("state") .. "/yap"; vim.fn.mkdir(dir, "p"); return dir .. "/projects.json"
end
local function normalize(root)
  root = vim.fs.normalize(vim.uv.fs_realpath(root) or vim.fn.fnamemodify(root, ":p"))
  return vim.fn.has("win32") == 1 and root:lower() or root
end
local function read()
  local path = registry_path()
  if vim.fn.filereadable(path) ~= 1 then
    path = vim.fn.stdpath("state") .. "/soul/projects.json"
    if vim.fn.filereadable(path) ~= 1 then return {} end
  end
  local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))
  if not ok or type(data) ~= "table" then return nil, "YAP project registry is corrupt; refusing to overwrite it: " .. tostring(data) end
  if data._ignored ~= nil and type(data._ignored) ~= "table" then return nil, "YAP registry _ignored field is invalid" end
  for key, entry in pairs(data) do
    if key ~= "_ignored" and (type(key) ~= "string" or type(entry) ~= "table" or type(entry.root) ~= "string") then return nil, "YAP registry contains an invalid entry" end
  end
  return data
end
local function write(data)
  local path = registry_path()
  local temp = path .. ".tmp-" .. tostring(vim.fn.getpid()) .. "-" .. tostring(vim.uv.hrtime())
  local ok, encoded = pcall(vim.json.encode, data)
  if not ok or vim.fn.writefile({encoded}, temp) ~= 0 then return false end
  local renamed = vim.uv.fs_rename(temp, path)
  if not renamed then vim.fn.delete(temp); return false end
  return true
end
local function mutable()
  local data, err = read(); if not data then vim.notify(err, vim.log.levels.ERROR, {title="YAP"}) end; return data
end
function M.check()
  local data, err = read()
  if not data then return false, err end
  local count = 0
  for key in pairs(data) do if key ~= "_ignored" then count = count + 1 end end
  return true, count
end
function M.get(root) if type(root) ~= "string" or root == "" then return nil end; local d=read(); return d and d[normalize(root)] or nil end
function M.update(root, fields)
  if type(root) ~= "string" or root == "" or type(fields) ~= "table" then return false end
  local d=mutable(); if not d then return false end
  local k=normalize(root); d._ignored=d._ignored or {}; d._ignored[k]=nil
  local e=d[k] or {root=k,created_at=os.time()}; for n,v in pairs(fields) do e[n]=v end
  e.root,e.updated_at=k,os.time(); d[k]=e; return write(d)
end
function M.add(root)
  if type(root) ~= "string" or vim.trim(root) == "" then
    return false, "A project directory is required."
  end
  root = normalize(vim.trim(root))
  if vim.fn.isdirectory(root) ~= 1 then
    return false, "Not a directory: " .. root
  end
  if not M.update(root, { last_opened = os.time() }) then
    return false, "Could not save the project in YAP's registry."
  end
  return true, root
end
function M.list()
  local out,d={},read()
  if not d then vim.notify("Could not read YAP project registry; check the state file for corruption.", vim.log.levels.ERROR, {title="YAP"}); return out end
  for k,e in pairs(d) do if k~="_ignored" then out[#out+1]=e end end
  table.sort(out,function(a,b) return (a.last_opened or a.updated_at or 0)>(b.last_opened or b.updated_at or 0) end)
  return out
end
function M.is_ignored(root)
  if type(root)~="string" or root=="" then return false end
  local d=read(); return d and type(d._ignored)=="table" and d._ignored[normalize(root)]==true or false
end
function M.remove(root)
  if type(root)~="string" or root=="" then return false end
  local d=mutable(); if not d then return false end
  local k=normalize(root); d[k]=nil; d._ignored=d._ignored or {}; d._ignored[k]=true; return write(d)
end
function M.clear()
  local d=mutable(); if not d then return false end
  d._ignored=d._ignored or {}
  for k,e in pairs(d) do if k~="_ignored" and type(e)=="table" and type(e.root)=="string" then d._ignored[normalize(e.root)]=true; d[k]=nil end end
  return write(d)
end
function M.prune()
  local d=mutable(); if not d then return false,0 end
  local n=0
  for k,e in pairs(d) do if k~="_ignored" and vim.fn.isdirectory(e.root)~=1 then d[k]=nil; n=n+1 end end
  if type(d._ignored)=="table" then for root in pairs(d._ignored) do if vim.fn.isdirectory(root)~=1 then d._ignored[root]=nil end end end
  return write(d),n
end
function M.status(root)
  root=root or vim.api.nvim_buf_get_name(0); if root=="" then root=vim.fn.getcwd() end
  local markers={".yap/project.json",".git","compile_commands.json","compile_flags.txt","CMakeLists.txt","meson.build","GNUmakefile","makefile","Makefile","build.sh","build.bat","build_all.sh","build_all.bat","build.ninja"}
  local dir=vim.fn.isdirectory(root)==1 and root or vim.fs.dirname(root); local project=vim.fs.root(dir,markers)
  return project and ("󰉋 "..vim.fn.fnamemodify(project,":t")) or ""
end
function M.touch(root) return M.update(root,{last_opened=os.time()}) end
return M
