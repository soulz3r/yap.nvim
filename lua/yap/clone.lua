local M = {}
local registry = require("yap.project_registry")
local location = require("yap.project_location")

local function parse_github_url(input)
  if type(input) ~= "string" then return nil, "Enter a GitHub repository URL or owner/repo." end
  local value = vim.trim(input)
  if value == "" then return nil, "Repository URL is empty." end

  if value:match("^[%w_.-]+/[%w_.-]+$") then
    value = "https://github.com/" .. value .. ".git"
  end

  local path
  if value:match("^https://github%.com/") then
    path = value:gsub("^https://github%.com/", "")
  elseif value:match("^ssh://git@github%.com/") then
    path = value:gsub("^ssh://git@github%.com/", "")
  elseif value:match("^git@github%.com:") then
    path = value:gsub("^git@github%.com:", "")
  else
    return nil, "Only GitHub HTTPS or SSH repository URLs are supported."
  end

  path = path:gsub("%.git$", ""):gsub("/+$", "")
  local owner, repo = path:match("^([%w_.-]+)/([%w_.-]+)$")
  if not owner or not repo or repo == "." or repo == ".." then
    return nil, "Use a GitHub URL in the form https://github.com/owner/repo."
  end

  local clone_url = value
  if value:match("^[%w_.-]+/[%w_.-]+$") then
    clone_url = "https://github.com/" .. owner .. "/" .. repo .. ".git"
  end
  return clone_url, repo
end

function M.clone(input, parent)
  local url, name_or_error = parse_github_url(input)
  if not url then
    vim.notify(name_or_error, vim.log.levels.ERROR, { title = "YAP Clone" })
    return false
  end
  local name = name_or_error
  parent = vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(parent or vim.fn.getcwd()), ":p"))
  if vim.fn.isdirectory(parent) ~= 1 then
    vim.notify("Destination directory does not exist: " .. parent, vim.log.levels.ERROR, { title = "YAP Clone" })
    return false
  end

  local destination = vim.fs.joinpath(parent, name)
  if vim.fn.filereadable(destination) == 1 or vim.fn.isdirectory(destination) == 1 then
    vim.notify("Destination already exists: " .. destination, vim.log.levels.ERROR, { title = "YAP Clone" })
    return false
  end

  local git = vim.fn.exepath("git")
  if git == "" then
    vim.notify("Git was not found in PATH.", vim.log.levels.ERROR, { title = "YAP Clone" })
    return false
  end

  vim.notify("Cloning " .. url .. " into " .. destination, vim.log.levels.INFO, { title = "YAP Clone" })
  vim.system({ git, "clone", "--", url, destination }, { text = true }, function(result)
    vim.schedule(function()
      if result.code ~= 0 then
        local detail = vim.trim((result.stderr or "") .. "\n" .. (result.stdout or ""))
        vim.notify("Clone failed (exit " .. result.code .. ").\n" .. detail, vim.log.levels.ERROR, {
          title = "YAP Clone",
        })
        return
      end
      registry.touch(destination)
      vim.notify("Cloned repository: " .. destination, vim.log.levels.INFO, { title = "YAP Clone" })
    end)
  end)
  return true
end

function M.prompt()
  vim.ui.input({ prompt = "GitHub repository (owner/repo or URL): " }, function(value)
    if not value or vim.trim(value) == "" then return end
    local url, err = parse_github_url(value)
    if not url then
      vim.notify(err, vim.log.levels.ERROR, { title = "YAP Clone" })
      return
    end
    location.select_parent(function(parent)
      M.clone(value, parent)
    end, M.projects_dir)
  end)
end

M.parse_github_url = parse_github_url
return M
