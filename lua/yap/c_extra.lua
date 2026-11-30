local M={}
local configured=false
local function ancestor(buf,wanted)
 local n=vim.treesitter.get_node({bufnr=buf}); while n do if n:type()==wanted then return n end; n=n:parent() end
end
local function contains(n,wanted)
 if n:type()==wanted then return true end
 for c in n:iter_children() do if contains(c,wanted) then return true end end
 return false
end
local function struct_initializer()
 local buf=vim.api.nvim_get_current_buf()
 if vim.bo[buf].filetype~="c" then return end
 local node=vim.treesitter.get_node({bufnr=buf})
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
 local type_name=vim.fn.input("Struct type: ","struct "..(vim.treesitter.get_node_text(node,buf):match("^struct%s+([%w_]+)") or ""))
 if type_name=="" then return end
 local variable=vim.fn.input("Variable name: ","value"); if variable=="" then return end
 local output={type_name.." "..variable.." = {"}
 for _,name in ipairs(fields) do output[#output+1]="\t."..name.." = {0}," end
 output[#output+1]="};"
 local row=vim.api.nvim_win_get_cursor(0)[1]
 vim.api.nvim_buf_set_lines(buf,row,row,false,output)
end

function M.setup(opts)
 opts=opts or {}
 if configured then return M end
 configured=true
 vim.api.nvim_create_user_command("CExtractDefinition",function()
  local b=vim.api.nvim_get_current_buf(); local n=ancestor(b,"declaration")
  if vim.bo[b].filetype~="c" or not n or not contains(n,"function_declarator") then return vim.notify("Cursor must be on a C function declaration",vim.log.levels.WARN) end
  local decl=vim.treesitter.get_node_text(n,b):gsub("%s*;$","")
  if decl:match("%f[%w_]static%f[^%w_]") or decl:match("%f[%w_]inline%f[^%w_]") then return vim.notify("Static/inline declarations are not extracted",vim.log.levels.WARN) end
  local name=require("yap.c_ast").declarator_name(n,b); local header=vim.api.nvim_buf_get_name(b)
  if not name or not header:match("%.[Hh]$") then return vim.notify("Save a .h header and place cursor on a simple function declaration",vim.log.levels.WARN) end
  local target=header:gsub("%.[Hh]$",".c"); local lines=vim.fn.filereadable(target)==1 and vim.fn.readfile(target) or {'#include "'..vim.fn.fnamemodify(header,":t")..'"',""}
  if table.concat(lines,"\n"):find(name.."%s*%(") then return vim.notify("Definition may already exist",vim.log.levels.WARN) end
  vim.list_extend(lines,{decl,"{","\t","}",""})
  if vim.fn.writefile(lines,target) ~= 0 then return vim.notify("Could not write C definition to "..target,vim.log.levels.ERROR) end
  vim.cmd.edit(vim.fn.fnameescape(target))
 end,{desc="Create C definition stub from header"})
 vim.api.nvim_create_user_command("CStructInit",struct_initializer,{desc="Generate designated C struct initializer"})
 vim.api.nvim_create_user_command("CNewModule",function(a)
  local name=a.args; if not name:match("^[%a_][%w_]*$") then return vim.notify("Module name must be a valid C identifier",vim.log.levels.ERROR) end
  local root=require("yap.projects").get_root()
  local config=require("yap.project_config").load(root) or {}
  local base=config.project_type=="engine_testbed" and "engine" or ""
  local include_dir=base~="" and (base.."/include") or "include"
  local source_dir=base~="" and (base.."/src") or "src"
  local guard=name:upper().."_H"
  local h=root.."/"..include_dir.."/"..name..".h"; local c=root.."/"..source_dir.."/"..name..".c"
  if vim.fn.filereadable(h)==1 or vim.fn.filereadable(c)==1 then return vim.notify("Module already exists",vim.log.levels.WARN) end
  vim.fn.mkdir(root.."/"..include_dir,"p"); vim.fn.mkdir(root.."/"..source_dir,"p")
  local header_ok=vim.fn.writefile({"#ifndef "..guard,"#define "..guard,"","#endif /* "..guard.." */"},h)==0
  local source_ok=header_ok and vim.fn.writefile({'#include "'..name..'.h"',""},c)==0
  if not source_ok then vim.fn.delete(h); vim.fn.delete(c); return vim.notify("Could not write C module files",vim.log.levels.ERROR) end
  vim.cmd.edit(vim.fn.fnameescape(c))
 end,{nargs=1,desc="Create C header/source module"})
 vim.api.nvim_create_user_command("CFormat",function()
  local exe=vim.fn.exepath("clang-format"); if exe=="" then return vim.notify("clang-format is not installed",vim.log.levels.ERROR) end
  vim.cmd("silent %!"..vim.fn.shellescape(exe))
 end,{desc="Format C/C++ buffer"})
 if opts.keymaps ~= false then
 vim.keymap.set("n","<leader>ce",function() vim.cmd("CExtractDefinition") end,{desc="C: Extract function definition"})
 vim.keymap.set("n","<leader>cs",function() vim.cmd("CStructInit") end,{desc="C: Generate struct initializer"})
 vim.keymap.set("n","<leader>cn",function()
  vim.ui.input({prompt="New C module name: "},function(name)
   if name and vim.trim(name)~="" then vim.cmd("CNewModule "..vim.fn.fnameescape(vim.trim(name))) end
  end)
 end,{desc="C: Create module"})
 vim.keymap.set("n","<leader>cF",function() vim.cmd("CFormat") end,{desc="C: Format buffer"})
 vim.keymap.set("n","<leader>cI",function() vim.cmd("CIncludeFormat") end,{desc="C: Format includes"})
 end
end
return M
