local function check(directory)
  for name, kind in vim.fs.dir(directory) do
    local path = directory .. "/" .. name
    if kind == "directory" then
      check(path)
    elseif name:match("%.lua$") then
      local chunk, err = loadfile(path)
      if not chunk then error(path .. ": " .. err) end
    end
  end
end

check("lua")
check("tests")
print("YAP Lua syntax check passed")
