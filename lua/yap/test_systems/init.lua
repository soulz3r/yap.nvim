local M = {}

local systems = {
  ctest = require("yap.test_systems.ctest"),
  meson = require("yap.test_systems.meson"),
  bats = require("yap.test_systems.bats"),
  bash = require("yap.test_systems.bash"),
  script = require("yap.test_systems.script"),
  make = require("yap.test_systems.make"),
}

local labels = {
  ctest = "CTest",
  meson = "Meson",
  bats = "Bats",
  bash = "Bash",
  script = "C test runner",
  make = "Make",
}

function M.label(name)
  return labels[name] or tostring(name)
end

function M.available(root)
  root = require("yap.projects").get_root(root)
  local config = require("yap.project_config").load(root) or {}
  local result = {}
  for _, name in ipairs({ "ctest", "meson", "make", "bats", "bash", "script" }) do
    if systems[name].detect(root, config) then result[#result + 1] = name end
  end
  return result
end

function M.detect(root)
  root = require("yap.projects").get_root(root)
  local config = require("yap.project_config").load(root) or {}
  if config.test_system and config.test_system ~= "none" and systems[config.test_system] then
    if systems[config.test_system].detect(root, config) then return config.test_system end
  end
  local build_system = config.build_system or require("yap.projects").detect_build_system(root)
  local order = build_system == "cmake" and { "ctest", "script", "bash", "bats", "meson", "make" }
    or build_system == "meson" and { "meson", "script", "bash", "bats", "ctest", "make" }
    or build_system == "make" and { "make", "script", "bash", "bats", "ctest", "meson" }
    or { "bash", "bats", "script", "make", "ctest", "meson" }
  for _, name in ipairs(order) do
    if systems[name].detect(root, config) then return name end
  end
end

function M.discover(root, selected_system)
  root = require("yap.projects").get_root(root)
  local name = selected_system or M.detect(root)
  if not name or not systems[name] then return {}, "No supported test system was detected" end
  return systems[name].discover(root)
end

function M.run(root, selected, selected_system)
  root = require("yap.projects").get_root(root)
  local name = selected_system or M.detect(root)
  if not name or not systems[name] then
    return vim.notify("No supported test system was detected for this project.", vim.log.levels.INFO, { title = "YAP Tests" })
  end
  return systems[name].run(root, selected)
end

local function test_choices(items)
  local choices = { { label = "Run all tests", run_all = true } }
  for _, item in ipairs(items) do
    choices[#choices + 1] = { label = item, value = item }
  end
  return choices
end

local function choose_tests(root, name)
  local function show_choices(items, err)
    items = items or {}
    if #items == 0 and err then
      return vim.notify(err, vim.log.levels.INFO, { title = "YAP Tests" })
    end
    vim.ui.select(test_choices(items), {
      prompt = M.label(name) .. " tests",
      format_item = function(item) return item.label end,
    }, function(choice)
      if not choice then return end
      if choice.run_all then return systems[name].run(root) end
      systems[name].run(root, choice.value)
    end)
  end
  if systems[name].discover_async then
    return systems[name].discover_async(root, show_choices)
  end
  local items, err = systems[name].discover(root)
  show_choices(items, err)
end

function M.open(root)
  root = require("yap.projects").get_root(root)
  local available = M.available(root)
  if #available == 0 then
    return vim.notify("No supported test system was detected for this project.", vim.log.levels.INFO, { title = "YAP Tests" })
  end
  if #available == 1 then return choose_tests(root, available[1]) end

  local choices = {}
  for _, name in ipairs(available) do
    choices[#choices + 1] = { name = name, label = M.label(name) }
  end
  vim.ui.select(choices, {
    prompt = "Choose a test system",
    format_item = function(item) return item.label end,
  }, function(choice)
    if choice then choose_tests(root, choice.name) end
  end)
end
return M
