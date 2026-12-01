local M={}

local function create_module(name)
  if type(name) ~= "string" or not name:match("^[%a_][%w_]*$") then
    return vim.notify("Module name must be a valid C identifier", vim.log.levels.ERROR)
  end
  local root = require("yap.projects").get_root()
  local config = require("yap.project_config").load(root) or {}
  local base = config.project_type == "engine_testbed" and "engine/" or ""
  local include_dir, source_dir = base .. "include", base .. "src"
  local guard = name:upper() .. "_H"
  local header, source = include_dir .. "/" .. name .. ".h", source_dir .. "/" .. name .. ".c"
  local plan = require("yap.change_plan").new(root, "Create C module · " .. name, {
    {
      path = header, operation = "create",
      content = table.concat({ "#ifndef " .. guard, "#define " .. guard, "", "#endif /* " .. guard .. " */", "" }, "\n"),
      reason = "Create the module's public header.",
    },
    {
      path = source, operation = "create",
      content = table.concat({ '#include "' .. name .. '.h"', "" }, "\n"),
      reason = "Create the module implementation.",
    },
  }, "YAP will create one header and one source file. Existing files will not be overwritten.")
  require("yap.change_plan").preview(plan, function()
    vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(root, source)))
  end)
end


local configured=false
local function ancestor(buf,wanted)
 local ok,n=pcall(vim.treesitter.get_node,{bufnr=buf})
 if not ok then return nil,"Tree-sitter parser is unavailable for this buffer: "..tostring(n) end
 while n do if n:type()==wanted then return n end; n=n:parent() end
end
local function contains(n,wanted)
 if n:type()==wanted then return true end
 for c in n:iter_children() do if contains(c,wanted) then return true end end
 return false
end
local function has_function_definition(content, name)
  local pattern = "[%a_][%w_%s%*]*%s+" .. name .. "%s*%([^;{}]*%)%s*{"
  return content:find(pattern) ~= nil
end

local function implementation_target(root, header)
  local relative = vim.fs.relpath(root, header)
  if not relative then return nil end
  relative = relative:gsub("\\", "/")
  for _, mapping in ipairs({
    { "engine/include/", "engine/src/" },
    { "testbed/include/", "testbed/src/" },
    { "include/", "src/" },
  }) do
    if relative:sub(1, #mapping[1]) == mapping[1] then
      local suffix = relative:sub(#mapping[1] + 1)
      return vim.fs.joinpath(root, mapping[2] .. suffix:gsub("%.[Hh]$", ".c")), suffix
    end
  end
  return header:gsub("%.[Hh]$", ".c"), vim.fn.fnamemodify(header, ":t")
end

local function struct_initializer()
 local buf=vim.api.nvim_get_current_buf()
 if vim.bo[buf].filetype~="c" then return end
 local ok,node=pcall(vim.treesitter.get_node,{bufnr=buf})
 if not ok then return vim.notify("Tree-sitter parser is unavailable for this buffer: "..tostring(node),vim.log.levels.ERROR) end
 while node and node:type()~="struct_specifier" do node=node:parent() end
 if not node then return vim.notify("Place cursor inside a struct declaration",vim.log.levels.WARN) end
 local field_list
 local function find_fields(n)
  if n:type()=="field_declaration_list" then field_list=n; return end
  for child in n:iter_children() do if not field_list then find_fields(child) end end
 end
 find_fields(node)
 if not field_list then return vim.notify("No struct fields found",vim.log.levels.WARN) end
 local fields=require("yap.c_ast").struct_fields(field_list,buf)
 if #fields==0 then return vim.notify("No supported fields found",vim.log.levels.WARN) end
 local insertion_node = node
 local parent = node:parent()
 while parent do
  if parent:type() == "declaration" or parent:type() == "type_definition" then
   insertion_node = parent
   break
  end
  parent = parent:parent()
 end
 local end_row = select(1, insertion_node:end_())
 local changedtick = vim.api.nvim_buf_get_changedtick(buf)
 local default_type = "struct " .. (vim.treesitter.get_node_text(node,buf):match("^struct%s+([%w_]+)") or "")
 vim.ui.input({ prompt = "Struct type: ", default = default_type }, function(type_name)
  type_name = type_name and vim.trim(type_name) or ""
  if type_name == "" then return end
  vim.ui.input({ prompt = "Variable name: ", default = "value" }, function(variable)
   variable = variable and vim.trim(variable) or ""
   if variable == "" then return end
   if not vim.api.nvim_buf_is_valid(buf) then return end
   if vim.api.nvim_buf_get_changedtick(buf) ~= changedtick then
    return vim.notify("Buffer changed while the initializer was being prepared; run the command again", vim.log.levels.WARN)
   end
   local output={type_name.." "..variable.." = {"}
   for _,name in ipairs(fields) do output[#output+1]="\t."..name.." = {0}," end
   output[#output+1]="};"
   vim.api.nvim_buf_set_lines(buf,end_row,end_row,false,output)
  end)
 end)
end

function M.setup(opts)
 opts=opts or {}
 if configured then return M end
 configured=true
 vim.api.nvim_create_user_command("CExtractDefinition",function()
  local b=vim.api.nvim_get_current_buf(); local n,node_err=ancestor(b,"declaration")
  if node_err then return vim.notify(node_err,vim.log.levels.ERROR) end
  if vim.bo[b].filetype~="c" or not n or not contains(n,"function_declarator") then return vim.notify("Cursor must be on a C function declaration",vim.log.levels.WARN) end
  local decl=vim.treesitter.get_node_text(n,b):gsub("%s*;$","")
  if decl:match("%f[%w_]static%f[^%w_]") or decl:match("%f[%w_]inline%f[^%w_]") then return vim.notify("Static/inline declarations are not extracted",vim.log.levels.WARN) end
  local name=require("yap.c_ast").declarator_name(n,b); local header=vim.api.nvim_buf_get_name(b)
  if not name or not header:match("%.[Hh]$") then return vim.notify("Save a .h header and place cursor on a simple function declaration",vim.log.levels.WARN) end
  local root=require("yap.projects").get_root(header)
  local target, include_name=implementation_target(root, header)
  local relative=target and vim.fs.relpath(root,target)
  if not relative then return vim.notify("The generated definition would be outside the project root",vim.log.levels.ERROR) end
  local exists=vim.fn.filereadable(target)==1
  local expected_content=exists and (table.concat(vim.fn.readfile(target),"\n").."\n") or nil
  local original=expected_content or ('#include "'..include_name..'"\n\n')
  if has_function_definition(original, name) then return vim.notify("Definition already exists in the target source file",vim.log.levels.WARN) end
  if not original:find("#include%s*[<\"]stdlib%.h[>\"]") then
    original = '#include <stdlib.h>\n' .. original
  end
  local addition=table.concat({decl,"{","\t/* TODO: Implement this function. */","\tabort();","}",""},"\n")
  local content=original..(original:sub(-1)=="\n" and "" or "\n")..addition
  local plan=require("yap.change_plan").new(root,"Extract C definition · "..name,{
    {path=relative,content=content,operation=exists and "replace" or "create",
      expected_content=expected_content,preview=addition,reason="Append the function definition to the matching source file."},
  },"Review the generated definition before modifying the source file.")
  require("yap.change_plan").preview(plan,function() vim.cmd.edit(vim.fn.fnameescape(target)) end)
 end,{desc="Create C definition stub from header"})
 vim.api.nvim_create_user_command("CStructInit",struct_initializer,{desc="Generate designated C struct initializer"})
 vim.api.nvim_create_user_command("CNewModule",function(a) create_module(a.args) end,{nargs=1,desc="Create C header/source module"})
 vim.api.nvim_create_user_command("CFormat",function()
  local exe=vim.fn.exepath("clang-format"); if exe=="" then return vim.notify("clang-format is not installed",vim.log.levels.ERROR) end
  vim.cmd("silent %!"..vim.fn.shellescape(exe))
 end,{desc="Format C/C++ buffer"})
 if opts.keymaps ~= false then
  local group = vim.api.nvim_create_augroup("YapCExtraKeymaps", { clear = true })
  local function attach(args)
   local map = function(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = args.buf, silent = true, desc = desc })
   end
   map("<leader>cF", function() vim.cmd("CFormat") end, "C: Format buffer")
   map("<leader>cI", function() vim.cmd("CIncludeFormat") end, "C: Format includes")
   if vim.bo[args.buf].filetype == "c" then
    map("<leader>cn", function()
     vim.ui.input({ prompt = "New C module name: " }, function(name)
      if name and vim.trim(name) ~= "" then vim.cmd("CNewModule " .. vim.fn.fnameescape(vim.trim(name))) end
     end)
    end, "C: Create module")
    map("<leader>ce", function() vim.cmd("CExtractDefinition") end, "C: Extract function definition")
    map("<leader>cs", function() vim.cmd("CStructInit") end, "C: Generate struct initializer")
   end
  end
  local filetypes = { "c", "cpp", "h", "hpp", "hh", "hxx" }
  vim.api.nvim_create_autocmd("FileType", { group = group, pattern = filetypes, callback = attach })
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
   if vim.api.nvim_buf_is_loaded(buf) and vim.tbl_contains(filetypes, vim.bo[buf].filetype) then
    attach({ buf = buf })
   end
  end
 end
end
return M
