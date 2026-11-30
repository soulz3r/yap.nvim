local M = {}

local function normalize(path)
  return vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(path), ":p"))
end

local function ensure_directory(path, callback)
  path = normalize(path)
  if vim.fn.mkdir(path, "p") == 0 and vim.fn.isdirectory(path) ~= 1 then
    vim.notify("Could not create directory: " .. path, vim.log.levels.ERROR, { title = "YAP" })
    return
  end
  callback(path)
end

local function custom_directory(default, callback)
  vim.ui.input({
    prompt = "Parent directory: ",
    default = default,
    completion = "dir",
  }, function(value)
    if value and vim.trim(value) ~= "" then ensure_directory(value, callback) end
  end)
end

local function browse(path, callback)
  path = normalize(path)
  local entries = {
    { label = "Use this directory  " .. path, path = path, use = true },
    { label = "Enter a custom path…", custom = true },
  }
  local parent = vim.fs.dirname(path)
  if parent and parent ~= path then
    table.insert(entries, 2, { label = "⬆  ..", path = parent })
  end

  local children = vim.fn.globpath(path, "*", false, true)
  table.sort(children, function(a, b) return a:lower() < b:lower() end)
  for _, child in ipairs(children) do
    if vim.fn.isdirectory(child) == 1 then
      entries[#entries + 1] = {
        label = "󰉋  " .. vim.fn.fnamemodify(child, ":t"),
        path = child,
      }
    end
  end

  vim.ui.select(entries, {
    prompt = "Browse destination · " .. path,
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice then return end
    if choice.use then
      ensure_directory(choice.path, callback)
    elseif choice.custom then
      custom_directory(path, callback)
    else
      browse(choice.path, callback)
    end
  end)
end

function M.select_parent(callback, default)
  local config = require("yap.config")
  local base = default or config.projects_dir
  local choices = {
    { label = "Projects directory  " .. normalize(base), path = base },
    { label = "Current working directory  " .. vim.fn.getcwd(), path = vim.fn.getcwd() },
    { label = "Browse directories…", browse = true, path = base },
    { label = "Enter a custom directory…", custom = true },
  }

  vim.ui.select(choices, {
    prompt = "Choose the parent directory",
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice then return end
    if choice.browse then
      browse(choice.path, callback)
    elseif choice.custom then
      custom_directory(base, callback)
    else
      ensure_directory(choice.path, callback)
    end
  end)
end

return M
