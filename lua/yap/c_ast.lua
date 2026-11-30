local M = {}
local function find_identifier(node, bufnr)
  if node:type() == "identifier" or node:type() == "field_identifier" then return vim.treesitter.get_node_text(node, bufnr) end
  for child in node:iter_children() do
    local name = find_identifier(child, bufnr)
    if name then return name end
  end
end
function M.declarator_name(node, bufnr)
  if not node then return nil end
  local declarators = node:field("declarator")
  if declarators and declarators[1] then return find_identifier(declarators[1], bufnr) end
  return find_identifier(node, bufnr)
end
function M.struct_fields(field_list, bufnr)
  local fields = {}
  for field in field_list:iter_children() do
    if field:type() == "field_declaration" then
      local declarators = field:field("declarator")
      if declarators and #declarators > 0 then
        for _, declarator in ipairs(declarators) do
          local name = find_identifier(declarator, bufnr)
          if name then fields[#fields + 1] = name end
        end
      else
        local name = M.declarator_name(field, bufnr)
        if name then fields[#fields + 1] = name end
      end
    end
  end
  return fields
end
return M
