local M = {}

-- GNU make and POSIX make recognize these conventional names.
-- Prefer GNUmakefile when more than one is present, matching GNU make's search order.
M.names = { "GNUmakefile", "makefile", "Makefile" }

function M.find(root)
  for _, name in ipairs(M.names) do
    local path = vim.fs.joinpath(root, name)
    if vim.fn.filereadable(path) == 1 then return path end
  end
end

return M
