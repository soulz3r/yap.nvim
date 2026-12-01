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

function M.open(root)
  root = require("yap.projects").get_root(root)
  local available = M.available(root)
  if #available == 0 then
    return vim.notify("No supported test system was detected for this project.", vim.log.levels.INFO, { title = "YAP Tests" })
  end
  if #available == 1 then
    local name = available[1]
    local items, err = systems[name].discover(root)
    if #items == 0 then
      return vim.notify(err or ("No " .. M.label(name) .. " tests were discovered"), vim.log.levels.INFO, { title = "YAP Tests" })
    end
    return vim.ui.select(items, {
      prompt = M.label(name) .. " tests",
      format_item = function(item) return item end,
    }, function(choice) if choice then systems[name].run(root, choice) end end)
  end

  local choices = {}
  for _, name in ipairs(available) do
    choices[#choices + 1] = { name = name, label = M.label(name) }
  end
  vim.ui.select(choices, {
    prompt = "Choose a test system",
    format_item = function(item) return item.label end,
  }, function(choice)
    if not choice then return end
    local items, err = systems[choice.name].discover(root)
    if #items == 0 then
      return vim.notify(err or ("No " .. M.label(choice.name) .. " tests were discovered"), vim.log.levels.INFO, { title = "YAP Tests" })
    end
    vim.ui.select(items, {
      prompt = M.label(choice.name) .. " tests",
      format_item = function(item) return item end,
    }, function(test) if test then systems[choice.name].run(root, test) end end)
  end)
end

return M
