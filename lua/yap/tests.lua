local M = {}
local systems = require("yap.test_systems")

function M.detect(root)
  return systems.detect(root)
end

function M.discover(root)
  return systems.discover(root)
end

function M.run(root, selected)
  return systems.run(root, selected)
end

function M.open(root)
  return systems.open(root)
end

function M.setup()
  vim.api.nvim_create_user_command("YapTest", function(args)
    M.run(nil, args.args ~= "" and args.args or nil)
  end, {
    nargs = "?",
    desc = "Run project tests (optionally filter by test name or Bats file)",
  })
  vim.api.nvim_create_user_command("YapTests", function()
    M.open()
  end, { desc = "Discover and select project tests" })
end

return M
