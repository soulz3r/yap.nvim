local M = {}
local projects = require("yap.projects")
local registry = require("yap.project_registry")
local discovery = require("yap.project_discovery")

local projects_dir

local function notify_error(message)
  vim.notify(message, vim.log.levels.ERROR, { title = "YAP" })
end

local function add_project(path, open_after_add)
  local ok, result = registry.add(path)
  if not ok then return notify_error(result) end
  vim.notify("Added project: " .. result, vim.log.levels.INFO, { title = "YAP" })
  if open_after_add then
    vim.cmd.cd(vim.fn.fnameescape(result))
    M.project_actions(result)
  end
end

local function choose(items, prompt, format, callback)
  if #items == 0 then
    return vim.notify("No matching YAP entries found.", vim.log.levels.INFO, { title = "YAP" })
  end
  vim.ui.select(items, { prompt = prompt, format_item = format }, function(item)
    if item then callback(item) end
  end)
end

local function format_arguments(args)
  local values = {}
  for _, value in ipairs(args or {}) do
    if value == "" or value:find("[%s\\\"']") then
      values[#values + 1] = '"' .. value:gsub("\\\\", "\\\\\\\\"):gsub('"', '\\\"') .. '"'
    else
      values[#values + 1] = value
    end
  end
  return table.concat(values, " ")
end

local function arguments(root, executable_path, callback)
  local metadata = registry.get(root) or {}
  local default = format_arguments(metadata.last_args)
  vim.ui.input({ prompt = "Program arguments: ", default = default }, function(value)
    if value == nil then return end
    local args, err = projects.parse_args(value)
    if not args then return notify_error(err) end
    registry.update(root, { last_args = vim.deepcopy(args) })
    callback(args)
  end)
end

local function run(root)
  root = projects.get_root(root)
  arguments(root, projects.project_executable(root), function(args) projects.run(root, args) end)
end

local function executable(root)
  root = projects.get_root(root)
  local _, files = projects.list_executables(root)
  choose(files, "Choose executable", function(path)
    return vim.fn.fnamemodify(path, ":t") .. "  " .. path
  end, function(path)
    arguments(root, path, function(args) projects.run_binary(path, root, args) end)
  end)
end

local function build_script(root)
  local _, files = projects.list_build_scripts(root)
  choose(files, "Choose build script", function(path)
    return vim.fn.fnamemodify(path, ":t")
  end, function(path)
    projects.build(root, path)
  end)
end

local function open_directory(root)
  vim.cmd("edit " .. vim.fn.fnameescape(root))
end

local function project_info(root)
  local metadata = registry.get(root) or {}
  local build_system = projects.detect_build_system(root)
  local lines = {
    "PROJECT", string.rep("─", 52),
    "Name: " .. vim.fn.fnamemodify(root, ":t"),
    "Root: " .. root,
    "Build system: " .. (build_system or "Not detected"),
    "Last opened: " .. (metadata.last_opened and os.date("%Y-%m-%d %H:%M", metadata.last_opened) or "Not recorded"),
    "Last executable: " .. (metadata.last_executable or "Not recorded"),
  }
  require("yap.ui").open_text(lines, " YAP Project ")
end

function M.project_items(root)
  root = projects.get_root(root)
  local items = {}
  local build_system = projects.detect_build_system(root)
  local metadata = registry.get(root) or {}

  if build_system then
    local _, available_executables = projects.list_executables(root)
    vim.list_extend(items, {
      { label = "Build and run", description = "Build the project, then launch its executable", run = function() run(root) end },
      { label = "Build only", description = "Compile without running", run = function() projects.build(root) end },
      { label = "Clean", description = "Remove generated build artifacts", run = function() projects.clean(root) end },
      { label = "Clean and rebuild", description = "Clean, then compile from scratch", run = function() projects.rebuild(root) end },
    })
    if #available_executables > 0 then
      items[#items + 1] = { label = "Run executable", description = "Choose an executable from the output directories", run = function() executable(root) end }
    end
    if build_system == "shell" then
      items[#items + 1] = { label = "Choose build script", description = "Select a project shell build script", run = function() build_script(root) end }
    end
    local dap_ok, dap = pcall(require, "yap.dap")
    if dap_ok and dap.available and dap.available() then
      items[#items + 1] = { label = "Build and debug", description = "Build the project and launch nvim-dap", run = dap.launch }
    end
  end

  -- Test suites can exist independently of a build system (for example,
  -- a Bash-only repository containing Bats tests).
  local test_systems = require("yap.test_systems")
  local test_system = test_systems.detect(root)
  if test_system then
    items[#items + 1] = {
      label = "Run tests",
      description = "Run " .. test_systems.label(test_system) .. " tests",
      run = function() require("yap.tests").open(root) end,
    }
  end

  local config = require("yap.project_config").load(root) or {}
  if build_system == "cmake" and not require("yap.test_systems.ctest").detect(root, config) then
    items[#items + 1] = {
      label = "Enable CTest",
      description = "Add CTest support to the existing CMake project",
      run = function() require("yap.test_systems.ctest").enable(root) end,
    }
  end

  local config = require("yap.project_config").load(root)
  if config and type(config.tasks) == "table" and next(config.tasks) then
    items[#items + 1] = { label = "Run project tasks", description = "Open tasks defined in .yap/project.json", run = function() require("yap.tasks").open(root) end }
  end

  items[#items + 1] = { label = "Open project directory", description = "Open the project root in the current window", run = function() open_directory(root) end }
  items[#items + 1] = { label = "Show project information", description = "View paths, build system, and recent executable", run = function() project_info(root) end }
  if metadata.last_executable and vim.fn.filereadable(metadata.last_executable) == 1 then
    items[#items + 1] = { label = "Rerun last executable", description = "Run the most recently launched binary", run = projects.rerun }
  end
  if registry.get(root) then
    items[#items + 1] = { label = "Forget project (keep files)", description = "Remove it from YAP without deleting its folder", run = function()
      if registry.remove(root) then
        vim.notify("Project removed from YAP's list; files were kept.", vim.log.levels.INFO, { title = "YAP" })
      else
        notify_error("Could not update the YAP project list.")
      end
    end }
  end
  return items
end

function M.project_actions(root)
  root = projects.get_root(root)
  local items = M.project_items(root)
  choose(items, "Project actions · " .. vim.fn.fnamemodify(root, ":t"), function(item)
    return item.label .. (item.description and "  ·  " .. item.description or "")
  end, function(item)
    item.run()
  end)
end

local add_directory_prompt

local function project_picker()
  local found = discovery.list(projects_dir)
  table.insert(found, 1, { add_directory = true })
  choose(found, "YAP projects", function(item)
    if item.add_directory then return "+ Add directory..." end
    local details = item.build_system or "folder"
    if item.last_opened > 0 then details = details .. " · opened " .. os.date("%b %d", item.last_opened) end
    return vim.fn.fnamemodify(item.root, ":t") .. "  [" .. details .. "]  " .. item.root
  end, function(item)
    if item.add_directory then
      add_directory_prompt(true)
      return
    end
    vim.cmd.cd(vim.fn.fnameescape(item.root))
    registry.touch(item.root)
    M.project_actions(item.root)
  end)
end

add_directory_prompt = function(open_after_add)
  vim.ui.input({
    prompt = "Project directory: ",
    default = vim.fn.getcwd() .. "/",
    completion = "dir",
  }, function(value)
    if value and vim.trim(value) ~= "" then add_project(value, open_after_add) end
  end)
end

local function current_project()
  local root = projects.get_root()
  if vim.fn.isdirectory(root) == 1 then return root end
  return nil
end

local function action_palette()
  local items = {
    { "Projects · Open project picker", project_picker },
    { "Projects · Add current directory", function() add_project(vim.fn.getcwd()) end },
    { "Projects · Add directory...", function() add_directory_prompt(false) end },
    { "Projects · Generate project", function() require("yap.c_project").prompt() end },
    { "Projects · Clone GitHub repository", function() require("yap.git").prompt() end },
    { "Projects · Clear saved project list", function() vim.cmd("YapProjectsClear") end },
    { "Projects · Prune missing projects", function() vim.cmd("YapProjectsPrune") end },
    { "YAP · Health check", function() require("yap.health").check() end },
  }

  local root = current_project()
  if root then
    for _, item in ipairs(M.project_items(root)) do
      items[#items + 1] = { "Project · " .. item.label, item.run }
    end
  end

  local ft = vim.bo.filetype
  if vim.tbl_contains({ "c", "cpp", "objc", "objcpp", "h", "hpp" }, ft) then
    vim.list_extend(items, {
      { "C · Switch source/header", function() vim.cmd("CSwitchHeader") end },
      { "C · Insert include", function() vim.cmd("YapInsertInclude") end },
      { "C · Project information", function() vim.cmd("CProjectInfo") end },
      { "C · Extract definition", function() vim.cmd("CExtractDefinition") end },
      { "C · Struct initializer", function() vim.cmd("CStructInit") end },
      { "C · Create module", function()
        vim.ui.input({ prompt = "New C module name: " }, function(name)
          if name and vim.trim(name) ~= "" then vim.cmd("CNewModule " .. vim.fn.fnameescape(vim.trim(name))) end
        end)
      end },
      { "C · Format buffer", function() vim.cmd("CFormat") end },
      { "C · Format includes", function() vim.cmd("CIncludeFormat") end },
    })
  end

  if projects.detect_build_system(root or vim.fn.getcwd()) == "cmake" then
    local cmake = require("yap.cmake")
    vim.list_extend(items, {
      { "CMake · Configure", cmake.configure }, { "CMake · Build", cmake.build },
      { "CMake · Run", cmake.run }, { "CMake · Clean", cmake.clean },
      { "CMake · Tests", cmake.test }, { "CMake · List targets", cmake.targets },
    })
  end

  choose(items, "YAP actions", function(item) return item[1] end, function(item) item[2]() end)
end

function M.setup(opts)
  opts = opts or {}
  projects_dir = opts.projects_dir or require("yap.config").projects_dir
  vim.api.nvim_create_user_command("YapActions", action_palette, { desc = "Browse YAP actions" })
  vim.api.nvim_create_user_command("YapProjects", project_picker, { desc = "Choose a YAP project" })
  vim.api.nvim_create_user_command("YapProjectsAdd", function(args)
    add_project(args.args ~= "" and args.args or vim.fn.getcwd())
  end, { nargs = "?", complete = "dir", desc = "Add a directory to the YAP project list" })
  if opts.keymaps == false then return end
  local map = function(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { silent = true, desc = "YAP: " .. desc })
  end
  map("<leader>pa", action_palette, "Action palette")
  map("<leader>pp", project_picker, "Project picker")
  map("<leader>pA", function() add_project(vim.fn.getcwd()) end, "Add current directory to project list")
  map("<leader>pr", run, "Build and run")
  map("<leader>pb", projects.build, "Build")
  map("<leader>pc", projects.clean, "Clean")
  map("<leader>pB", projects.rebuild, "Clean and rebuild")
  map("<leader>pe", executable, "Select executable")
  map("<leader>pS", build_script, "Choose build script")
  map("<leader>ps", projects.stop, "Stop process")
  map("<leader>pR", projects.rerun, "Rerun last executable")
  map("<leader>pt", function() require("yap.tasks").open() end, "Project tasks")
  map("<leader>pT", function() require("yap.tests").open() end, "Project tests")
  map("<leader>pd", function() require("yap.dap").launch() end, "Build and debug")
end

M.open = action_palette
M.open_projects = project_picker
return M
