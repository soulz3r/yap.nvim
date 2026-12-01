local M = {}

local function normalize_relative(path)
  if type(path) ~= "string" or path == "" or path:match("^[/\\\\]")
    or path:match("^%a:[/\\\\]") then
    return nil
  end
  local normalized = path:gsub("\\", "/")
  for part in normalized:gmatch("[^/]+") do
    if part == ".." or part == "." then return nil end
  end
  return normalized
end

local function exists(path)
  return vim.fn.filereadable(path) == 1 or vim.fn.isdirectory(path) == 1
end

local function within(root, candidate)
  local relative = vim.fs.relpath(root, candidate)
  return relative == "." or (relative ~= nil and relative ~= ".." and not relative:match("^%.%.[/\\\\]"))
end

local function safe_destination(root, relative)
  local root_real = vim.uv.fs_realpath(root) or vim.fs.normalize(root)
  local current = root
  for part in relative:gmatch("[^/]+") do
    current = vim.fs.joinpath(current, part)
    local stat = vim.uv.fs_lstat(current)
    local real = vim.uv.fs_realpath(current)
    -- A dangling symlink has no realpath yet, but mkdir/write operations can
    -- follow it and create files outside the project. Reject unresolved links.
    if stat and stat.type == "link" and not real then return false end
    if real and not within(root_real, real) then return false end
  end
  return true
end

function M.new(root, title, changes, description)
  return {
    root = vim.fs.normalize(root),
    title = title or "YAP project changes",
    description = description or "",
    changes = changes or {},
  }
end

function M.validate(plan)
  if type(plan) ~= "table" or type(plan.root) ~= "string" or type(plan.changes) ~= "table" then
    return false, "Invalid change plan"
  end
  local seen = {}
  for _, change in ipairs(plan.changes) do
    local relative = normalize_relative(change.path)
    if not relative then return false, "Unsafe project-relative path: " .. tostring(change.path) end
    if seen[relative] then return false, "Duplicate change in plan: " .. relative end
    seen[relative] = true
    if change.operation ~= "create" and change.operation ~= "replace" then
      return false, "Unsupported change operation for " .. relative
    end
    if type(change.content) ~= "string" then return false, "Missing content for " .. relative end
    local path = vim.fs.joinpath(plan.root, relative)
    if not safe_destination(plan.root, relative) then
      return false, "Refusing to write through a symlink outside the project or with an unresolved target: " .. relative
    end
    if change.operation == "create" and exists(path) then
      return false, "Refusing to overwrite existing path: " .. relative
    end
    if change.operation == "replace" then
      if vim.fn.filereadable(path) ~= 1 then
        return false, "Cannot modify missing file: " .. relative
      end
      if change.expected_content ~= nil then
        local current = table.concat(vim.fn.readfile(path), "\n") .. "\n"
        if current ~= change.expected_content then
          return false, relative .. " changed after the preview was prepared. Review the project again before applying."
        end
      end
    end
  end
  return true
end

local function write_content(path, content)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local temporary = path .. ".yap-tmp-" .. tostring(vim.fn.getpid())
  local permissions = vim.fn.getfperm(path)
  local lines = vim.split(content, "\n", { plain = true })
  if lines[#lines] == "" then table.remove(lines) end
  if vim.fn.writefile(lines, temporary) ~= 0 then
    return false, "Could not write temporary file for " .. path
  end
  if permissions and permissions ~= "" then pcall(vim.fn.setfperm, temporary, permissions) end
  local renamed, err = vim.uv.fs_rename(temporary, path)
  if not renamed then
    vim.fn.delete(temporary)
    return false, "Could not publish " .. path .. ": " .. tostring(err)
  end
  return true
end

function M.apply(plan)
  local valid, validation_error = M.validate(plan)
  if not valid then return false, validation_error end

  local snapshots, written = {}, {}
  for _, change in ipairs(plan.changes) do
    local path = vim.fs.joinpath(plan.root, change.path)
    if change.operation == "replace" then
      snapshots[path] = table.concat(vim.fn.readfile(path), "\n")
    end
    local ok, err = write_content(path, change.content)
    if not ok then
      for created in pairs(written) do vim.fn.delete(created) end
      for original, content in pairs(snapshots) do write_content(original, content) end
      return false, err
    end
    written[path] = true
  end
  return true
end

function M.preview(plan, callback)
  local valid, err = M.validate(plan)
  if not valid then
    vim.notify(err, vim.log.levels.ERROR, { title = plan.title or "YAP" })
    return false
  end
  local lines = {
    plan.description,
    "",
    "Project: " .. plan.root,
    "Planned changes:",
  }
  for _, change in ipairs(plan.changes) do
    local prefix = change.operation == "create" and "+ Create " or "~ Modify "
    lines[#lines + 1] = prefix .. change.path
    if change.reason then lines[#lines + 1] = "  " .. change.reason end
    local preview = change.preview or change.content
    local shown = 0
    for line in preview:gmatch("[^" .. string.char(10) .. "]+") do
      lines[#lines + 1] = "    " .. line
      shown = shown + 1
      if shown == 6 then break end
    end
    if shown == 6 then lines[#lines + 1] = "    ... (remaining lines omitted)" end
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "No files have been changed yet."
  vim.ui.select({
    { label = "Apply these changes", apply = true },
    { label = "Cancel and leave project unchanged", apply = false },
  }, {
    prompt = table.concat(lines, "\n"),
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice or not choice.apply then return end
    local ok, apply_error = M.apply(plan)
    if not ok then
      vim.notify(apply_error, vim.log.levels.ERROR, { title = plan.title or "YAP" })
      return
    end
    if callback then callback(true) end
  end)
  return true
end

return M
