local M = {}
local projects = require("yap.projects")
local registry = require("yap.project_registry")
local projects_dir
local project_actions

local function add_project(path, open_after_add)
  local ok, result = registry.add(path)
  if not ok then return vim.notify(result, vim.log.levels.ERROR, { title = "YAP" }) end
  vim.notify("Added project: " .. result, vim.log.levels.INFO, { title = "YAP" })
  if open_after_add then
    vim.cmd.cd(vim.fn.fnameescape(result))
    project_actions(result)
  end
end

local function choose(items, prompt, format, callback)
  if #items == 0 then return vim.notify("No matching YAP entries found.", vim.log.levels.INFO, { title = "YAP" }) end
  vim.ui.select(items, { prompt = prompt, format_item = format }, function(item)
    if item then callback(item) end
  end)
end

local function arguments(callback)
  vim.ui.input({ prompt = "Program arguments: " }, function(value)
    if value == nil then return end
    local args, err = projects.parse_args(value)
    if not args then return vim.notify(err, vim.log.levels.ERROR, { title = "YAP" }) end
    callback(args)
  end)
end

local function run(root)
  arguments(function(args) projects.run(root, args) end)
end

local function executable(root)
  local _, files = projects.list_executables(root)
  choose(files, "Choose executable", function(path)
    return vim.fn.fnamemodify(path, ":t") .. "  " .. path
  end, function(path)
    arguments(function(args) projects.run_binary(path, root, args) end)
  end)
end

local function build_script(root)
  local _, files = projects.list_build_scripts(root)
  choose(files, "Choose build script", function(path) return vim.fn.fnamemodify(path, ":t") end,
    function(path) projects.build(root, path) end)
end

project_actions = function(root)
  root = projects.get_root(root)
  local items = {}
  local build_system = projects.detect_build_system(root)
  if build_system then
    vim.list_extend(items, {
      { "Build and run", function() run(root) end },
      { "Build", function() projects.build(root) end },
      { "Run existing executable", function() executable(root) end },
      { "Clean", function() projects.clean(root) end },
      { "Clean and rebuild", function() projects.rebuild(root) end },
    })
    if build_system == "shell" then
      items[#items + 1] = { "Choose build script", function() build_script(root) end }
    end
    if build_system == "cmake" or build_system == "meson" then
      items[#items + 1] = { "Run tests", function() require("yap.tests").open(root) end }
    end
    if pcall(require, "dap") then items[#items + 1] = { "Build and debug", function() require("yap.dap").launch() end } end
  end
  local config = require("yap.project_config").load(root)
  if config and config.tasks and next(config.tasks) then
    items[#items + 1] = { "Run project tasks", function() require("yap.tasks").open(root) end }
  end
  items[#items + 1] = { "Open project directory", function() vim.cmd("edit " .. vim.fn.fnameescape(root)) end }
  items[#items + 1] = { "Show project information", function()
    require("yap.ui").open_text({
      "PROJECT", string.rep("─", 48), "Root: " .. root,
      "Build system: " .. (build_system or "Not detected"),
      "Last executable: " .. ((registry.get(root) or {}).last_executable or "Not recorded"),
    }, " YAP Project ")
  end }
  items[#items + 1] = { "Stop process", projects.stop }
  items[#items + 1] = { "Rerun last executable", projects.rerun }
  items[#items + 1] = { "Forget project (keep files)", function()
    if registry.remove(root) then vim.notify("Project removed from YAP's list; files were kept.", vim.log.levels.INFO) end
  end }
  choose(items, "Project actions · " .. vim.fn.fnamemodify(root, ":t"),
    function(item) return item[1] end, function(item) item[2]() end)
end

local function project_picker()
  local found, seen = {}, {}
  local markers = { ".git", ".yap/project.json", "compile_commands.json", "compile_flags.txt",
    "CMakeLists.txt", "meson.build", "Makefile", "build.sh", "build.bat", "build_all.sh",
    "build_all.bat", "build.ninja" }
  local function add(path)
    if type(path) ~= "string" or path == "" or vim.fn.isdirectory(path) ~= 1 then return end
    path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
    if seen[path] or registry.is_ignored(path) then return end
    seen[path] = true
    found[#found + 1] = path
  end
  for _, entry in ipairs(registry.list()) do add(entry.root) end
  local base = projects_dir or require("yap.config").projects_dir
  if vim.fn.isdirectory(base) == 1 then
    for _, path in ipairs(vim.fn.globpath(base, "*", false, true)) do
      if vim.fn.isdirectory(path) == 1 then
        for _, marker in ipairs(markers) do
          local candidate = vim.fs.joinpath(path, marker)
          if vim.fn.isdirectory(candidate) == 1 or vim.fn.filereadable(candidate) == 1 then add(path); break end
        end
      end
    end
  end
  table.sort(found, function(a, b) return a:lower() < b:lower() end)
  table.insert(found, 1, { add_directory = true })
  choose(found, "YAP projects", function(path)
    if type(path) == "table" then return "+ Add directory..." end
    return vim.fn.fnamemodify(path, ":t") .. "  " .. path
  end, function(path)
    if type(path) == "table" and path.add_directory then
      vim.ui.input({ prompt = "Project directory: ", default = vim.fn.getcwd() .. "/" }, function(value)
        if value and vim.trim(value) ~= "" then add_project(value, true) end
      end)
      return
    end
    vim.cmd.cd(vim.fn.fnameescape(path))
    registry.touch(path)
    project_actions(path)
  end)
end

local function action_palette()
  local cmake = require("yap.cmake")
  local items = {
    { "Projects · Open project picker", project_picker },
    { "Projects · Add current directory", function() add_project(vim.fn.getcwd()) end },
    { "Projects · Add directory...", function()
      vim.ui.input({ prompt = "Project directory: ", default = vim.fn.getcwd() .. "/" }, function(value)
        if value and vim.trim(value) ~= "" then add_project(value) end
      end)
    end },
    { "Projects · Generate project", function() require("yap.c_project").prompt() end },
    { "Projects · Clone GitHub repository", function() require("yap.git").prompt() end },
    { "Projects · Clear saved project list", function() vim.cmd("YapProjectsClear") end },
    { "Projects · Prune missing projects", function() vim.cmd("YapProjectsPrune") end },
    { "Project · Build and run", function() run() end },
    { "Project · Build", projects.build }, { "Project · Clean", projects.clean },
    { "Project · Clean and rebuild", projects.rebuild },
    { "Project · Select executable", function() executable() end },
    { "Project · Choose build script", function() build_script() end },
    { "Project · Tasks", function() require("yap.tasks").open() end },
    { "Project · Tests", function() require("yap.tests").open() end },
    { "Project · Debug", function() require("yap.dap").launch() end },
    { "Project · Stop process", projects.stop }, { "Project · Rerun last executable", projects.rerun },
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
    { "CMake · Configure", cmake.configure }, { "CMake · Build", cmake.build },
    { "CMake · Run", cmake.run }, { "CMake · Clean", cmake.clean },
    { "CMake · Tests", cmake.test }, { "CMake · List targets", cmake.targets },
  }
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
return M
