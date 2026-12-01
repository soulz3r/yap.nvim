local M = {}

local systems = {
  ctest = require("yap.test_systems.ctest"),
  meson = require("yap.test_systems.meson"),
  bats = require("yap.test_systems.bats"),
  script = require("yap.test_systems.script"),
  make = require("yap.test_systems.make"),
}

local labels = {
  ctest = "CTest",
  meson = "Meson",
  bats = "Bats",
  script = "C test runner",
  make = "Make",
}

function M.label(name)
  return labels[name] or tostring(name)
end

function M.detect(root)
  root = require("yap.projects").get_root(root)
  local config = require("yap.project_config").load(root) or {}

  if config.test_system and config.test_system ~= "none" and systems[config.test_system] then
    if systems[config.test_system].detect(root, config) then return config.test_system end
    return nil
  end

  local build_system = config.build_system or require("yap.projects").detect_build_system(root)
  local order = build_system == "cmake" and { "ctest", "script", "bats", "meson", "make" }
    or build_system == "meson" and { "meson", "script", "bats", "ctest", "make" }
    or build_system == "make" and { "make", "script", "bats", "ctest", "meson" }
    or { "script", "make", "bats", "ctest", "meson" }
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
  local name = M.detect(root)
  if not name then
    return vim.notify("No supported test system was detected for this project.", vim.log.levels.INFO, { title = "YAP Tests" })
  end

  local items, err = systems[name].discover(root)
  if #items == 0 then
    return vim.notify(err or ("No " .. M.label(name) .. " tests were discovered"), vim.log.levels.INFO, { title = "YAP Tests" })
  end

  vim.ui.select(items, {
    prompt = M.label(name) .. " tests",
    format_item = function(item) return item end,
  }, function(choice)
    if choice then systems[name].run(root, choice) end
  end)
end

return M
