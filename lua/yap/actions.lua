local M = {}
local projects = require("yap.projects")
local registry = require("yap.project_registry")
local discovery = require("yap.project_discovery")

local projects_dir
local features = { tests = true, tasks = true, cmake = true, dap = true }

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

local function confirm_cleanup(root, rebuild)
  if not require("yap.tasks").can_clean(root, projects.detect_build_system(root)) then
    return vim.notify("This project has no detected clean script or build-system clean target.", vim.log.levels.INFO, { title = "YAP" })
  end
  local action = rebuild and "clean and rebuild" or "clean"
  vim.ui.select({
    { label = "Cancel", confirm = false },
    { label = "Continue", confirm = true },
  }, {
    prompt = "Run the project's " .. action .. " command?\n"
      .. root .. "\n"
      .. "The project's clean script or target may delete generated files.",
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice or not choice.confirm then return end
    if rebuild then projects.rebuild(root) else projects.clean(root) end
  end)
end

function M.clean(root)
  confirm_cleanup(projects.get_root(root), false)
end

function M.rebuild(root)
  confirm_cleanup(projects.get_root(root), true)
end

local function project_info(root)
  local metadata = registry.get(root) or {}
  local info = require("yap.project_inspection").inspect(root)
  local lines = {
    "PROJECT INSPECTION", string.rep("─", 52),
    "Name: " .. vim.fn.fnamemodify(root, ":t"),
    "Root: " .. root,
    "Languages: " .. (#info.languages > 0 and table.concat(info.languages, ", ") or "Not detected"),
    "Primary build system: " .. (info.build_system or "Not detected"),
    "Build systems found: " .. (#info.build_systems > 0 and table.concat(info.build_systems, ", ") or "None detected"),
    "Project configuration: " .. (info.config_error and "Invalid" or info.has_project_config and "Valid" or "Not present"),
    "Test systems: " .. (#info.test_systems > 0 and table.concat(info.test_systems, ", ") or "None detected"),
    "Available tools: " .. (#vim.tbl_keys(info.tools) > 0 and table.concat((function() local keys = vim.tbl_keys(info.tools); table.sort(keys); return keys end)(), ", ") or "None detected"),
    "Last opened: " .. (metadata.last_opened and os.date("%Y-%m-%d %H:%M", metadata.last_opened) or "Not recorded"),
    "Last executable: " .. (metadata.last_executable or "Not recorded"),
  }
  if info.config_error then table.insert(lines, 8, "Configuration error: " .. tostring(info.config_error)) end
  require("yap.ui").open_text(lines, " YAP Project ")
end

function M.project_items(root)
  root = projects.get_root(root)
  local items = {}
  local info = require("yap.project_inspection").inspect(root)
  local build_system = info.build_system
  local metadata = registry.get(root) or {}
  local config = require("yap.project_config").load(root) or {}

  if build_system then
    local _, available_executables = projects.list_executables(root)
    vim.list_extend(items, {
      { label = "Build and run", description = "Build the project, then launch its executable", run = function() run(root) end },
      { label = "Build only", description = "Compile without running", run = function() projects.build(root) end },
    })
    if require("yap.tasks").can_clean(root) then
      vim.list_extend(items, {
        { label = "Clean", description = "Confirm, then run the project clean script or target", run = function() confirm_cleanup(root, false) end },
        { label = "Clean and rebuild", description = "Confirm before cleaning generated files and rebuilding", run = function() confirm_cleanup(root, true) end },
      })
    end
    if #available_executables > 0 then
      items[#items + 1] = { label = "Run executable", description = "Choose an executable from the output directories", run = function() executable(root) end }
    end
    if build_system == "shell" then
      items[#items + 1] = { label = "Choose build script", description = "Select a project shell build script", run = function() build_script(root) end }
    end
    local dap_ok, dap = pcall(require, "yap.dap")
    if features.dap and dap_ok and dap.available and dap.available() then
      items[#items + 1] = { label = "Build and debug", description = "Build the project and launch nvim-dap", run = function() dap.launch(root) end }
    end
  end

  -- Test suites can exist independently of a build system (for example,
  -- a Bash-only repository containing Bats tests).
  local test_systems = require("yap.test_systems")
  local available_test_systems = features.tests and test_systems.available(root) or {}
  if #available_test_systems > 0 then
    local labels = vim.tbl_map(function(name) return test_systems.label(name) end, available_test_systems)
    items[#items + 1] = {
      label = "Run tests",
      description = #labels == 1 and ("Run " .. labels[1] .. " tests") or ("Choose between " .. table.concat(labels, ", ") .. " test suites"),
      run = function() require("yap.tests").open(root) end,
    }
  end

  local supports_generated_tests = require("yap.project_inspection").has_language(info, "Bash")
    or info.has_c_sources == true
  if features.tests and supports_generated_tests then
    local has_tests = #available_test_systems > 0
    items[#items + 1] = {
      label = has_tests and "Add another test suite" or "Enable tests",
      description = has_tests and "Add a separate test suite without replacing existing test systems"
        or "Add a runnable example test suite for this existing project",
      run = function() require("yap.test_systems.enable").prompt(root) end,
    }
  end

  if features.tasks and config and type(config.tasks) == "table" and next(config.tasks) then
    items[#items + 1] = { label = "Run project tasks", description = "Open tasks defined in .yap/project.json", run = function() require("yap.tasks").open(root) end }
  end

  if features.cmake and info.has_cmake then
    local cmake = require("yap.cmake")
    items[#items + 1] = { label = "CMake · Configure", description = "Configure the existing CMake build directory", run = function() cmake.configure(root) end }
    if build_system ~= "cmake" then
      items[#items + 1] = { label = "CMake · Build", description = "Build this project explicitly with CMake", run = function() cmake.build(root) end }
      items[#items + 1] = { label = "CMake · Run", description = "Build and run the CMake executable", run = function() cmake.run(root) end }
      if require("yap.tasks").can_clean(root, "cmake") then
        items[#items + 1] = { label = "CMake · Clean", description = "Confirm, then clean the CMake build directory", run = function() cmake.clean(root) end }
      end
    end
    if info.cmake_configured then
      items[#items + 1] = { label = "CMake · List targets", description = "Inspect targets registered with CMake", run = function() cmake.targets(root) end }
    end
  end

  items[#items + 1] = { label = "Inspect project", description = "Review detected languages, build systems, test suites, and available tools", run = function() project_info(root) end }
  items[#items + 1] = { label = "Open project directory", description = "Open the project root in the current window", run = function() open_directory(root) end }
  if metadata.last_executable and vim.fn.filereadable(metadata.last_executable) == 1 then
    items[#items + 1] = { label = "Rerun last executable", description = "Run the most recently launched binary for this project", run = function() projects.rerun(root) end }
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

M.inspect = project_info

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

function M.palette_items(opts)
  opts = opts or {}
  local items = {
    { label = "Projects · Open project picker", description = "Browse registered and discovered project folders", run = opts.open_projects or project_picker },
    { label = "Projects · Add current directory", description = "Save the current working directory in YAP", run = function() add_project(vim.fn.getcwd()) end },
    { label = "Projects · Add directory...", description = "Register any existing folder, including non-build folders", run = function() add_directory_prompt(false) end },
    { label = "Projects · Generate project", description = "Create a C project from a guided template", run = function() require("yap.c_project").prompt() end },
    { label = "Projects · Clone GitHub repository", description = "Clone a GitHub repository into a chosen parent directory", run = function() require("yap.git").prompt() end },
    { label = "Projects · Clear saved project list", description = "Forget all saved entries without deleting project folders", run = function() vim.cmd("YapProjectsClear") end },
    { label = "Projects · Prune missing projects", description = "Remove registry entries whose folders no longer exist", run = function() vim.cmd("YapProjectsPrune") end },
    { label = "YAP · Health check", description = "Check tools, optional integrations, and project state", run = function() require("yap.health").check() end },
  }

  local root = current_project()
  if root then
    for _, item in ipairs(M.project_items(root)) do
      items[#items + 1] = {
        label = "Project · " .. item.label,
        description = item.description,
        run = item.run,
      }
    end
  end

  local ft = vim.bo.filetype
  if vim.tbl_contains({ "c", "cpp", "h", "hpp", "hh", "hxx" }, ft) then
    local c_items = {
      { label = "C · Change directory to file", description = "Set the working directory to the current file's folder", run = function() vim.cmd("YapCwdFile") end },
      { label = "C · Change directory to Git root", description = "Set the working directory to the nearest Git root", run = function() vim.cmd("YapCwdGit") end },
      { label = "C · Copy file path", description = "Copy the current file's absolute path", run = function() vim.cmd("YapCopyPath") end },
      { label = "C · Switch source/header", description = "Open the matching implementation or header", run = function() vim.cmd("CSwitchHeader") end },
      { label = "C · Insert include", description = "Insert an include directive at the cursor", run = function() vim.cmd("YapInsertInclude") end },
      { label = "C · Project information", description = "Inspect compile metadata and attached language servers", run = function() vim.cmd("CProjectInfo") end },
      { label = "C · Format buffer", description = "Format the current buffer with clang-format", run = function() vim.cmd("CFormat") end },
      { label = "C · Format includes", description = "Deduplicate and group the include block", run = function() vim.cmd("CIncludeFormat") end },
      { label = "C · Format buffer", description = "Format with clang-format", run = function() vim.cmd("CFormat") end },
      { label = "C · Browse symbols", description = "Browse document symbols", run = function() vim.cmd("YapSymbols") end },
    }
    if ft == "c" then
      vim.list_extend(c_items, {
        { label = "C · Create module", description = "Preview and create a matching header/source pair", run = function()
          vim.ui.input({ prompt = "New C module name: " }, function(name)
            if name and vim.trim(name) ~= "" then vim.cmd("CNewModule " .. vim.fn.fnameescape(vim.trim(name))) end
          end)
        end },
        { label = "C · Extract definition", description = "Create a function definition stub from a header declaration", run = function() vim.cmd("CExtractDefinition") end },
        { label = "C · Struct initializer", description = "Generate designated fields for the struct under the cursor", run = function() vim.cmd("CStructInit") end },
      })
    end
    vim.list_extend(items, c_items)
  end
  if #vim.lsp.get_clients({ bufnr = 0 }) > 0 then
    vim.list_extend(items, {
      { label = "LSP · Go to definition", description = "Jump to the symbol definition", run = vim.lsp.buf.definition },
      { label = "LSP · Go to declaration", description = "Jump to the symbol declaration", run = vim.lsp.buf.declaration },
      { label = "LSP · Find references", description = "List all references to the symbol", run = vim.lsp.buf.references },
      { label = "LSP · Go to implementation", description = "Jump to an implementation", run = vim.lsp.buf.implementation },
      { label = "LSP · Hover documentation", description = "Show documentation for the symbol under the cursor", run = vim.lsp.buf.hover },
      { label = "LSP · Signature help", description = "Show the current function signature", run = vim.lsp.buf.signature_help },
      { label = "LSP · Type definition", description = "Jump to the symbol's type definition", run = vim.lsp.buf.type_definition },
      { label = "LSP · Code action", description = "Show available code actions", run = vim.lsp.buf.code_action },
      { label = "LSP · Rename symbol", description = "Rename the symbol across the project", run = vim.lsp.buf.rename },
      { label = "LSP · Format buffer", description = "Format the current buffer with the language server", run = function() vim.lsp.buf.format({ async = true }) end },
      { label = "LSP · Workspace symbols", description = "Search symbols across the workspace", run = vim.lsp.buf.workspace_symbol },
      { label = "LSP · Document symbols", description = "Browse symbols in the current document", run = vim.lsp.buf.document_symbol },
      { label = "LSP · Show diagnostics", description = "Show diagnostics at the cursor", run = vim.diagnostic.open_float },
    })
  end
  return items
end

local function action_palette()
  choose(M.palette_items(), "YAP actions", function(item)
    return item.label .. (item.description and "  ·  " .. item.description or "")
  end, function(item) item.run() end)
end

function M.setup(opts)
  opts = opts or {}
  projects_dir = opts.projects_dir or require("yap.config").projects_dir
  features = vim.tbl_deep_extend("force", { tests = true, tasks = true, cmake = true, dap = true }, opts.features or {})
  vim.api.nvim_create_user_command("YapActions", action_palette, { desc = "Browse YAP actions" })
  vim.api.nvim_create_user_command("YapProjects", project_picker, { desc = "Choose a YAP project" })
  vim.api.nvim_create_user_command("YapProjectsAdd", function(args)
    add_project(args.args ~= "" and args.args or vim.fn.getcwd())
  end, { nargs = "?", complete = "dir", desc = "Add a directory to the YAP project list" })
  if opts.keymaps == false then return end
  local map = function(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { silent = true, desc = "YAP: " .. desc })
  end
  -- Keep only the actions used constantly on direct mappings. Everything
  -- else is available from the contextual action palette.
  map("<leader>pa", action_palette, "Action palette")
  map("<leader>pp", project_picker, "Project picker")
  map("<leader>pr", run, "Build and run")
  map("<leader>pb", projects.build, "Build")
  map("<leader>ps", projects.stop, "Stop process")
  if features.tests then map("<leader>pt", function() require("yap.tests").open() end, "Project tests") end
  if features.dap then map("<leader>pd", function() require("yap.dap").launch() end, "Build and debug") end
end

M.open = action_palette
M.open_projects = project_picker
return M
