local M={}
local function ancestor(buf,wanted)
 local n=vim.treesitter.get_node({bufnr=buf}); while n do if n:type()==wanted then return n end; n=n:parent() end
end
local function contains(n,wanted)
 if n:type()==wanted then return true end
 for c in n:iter_children() do if contains(c,wanted) then return true end end
 return false
end
function M.setup()
 vim.api.nvim_create_user_command("CExtractDefinition",function()
  local b=vim.api.nvim_get_current_buf(); local n=ancestor(b,"declaration")
  if vim.bo[b].filetype~="c" or not n or not contains(n,"function_declarator") then return vim.notify("Cursor must be on a C function declaration",vim.log.levels.WARN) end
  local decl=vim.treesitter.get_node_text(n,b):gsub("%s*;$","")
  if decl:match("%f[%w_]static%f[^%w_]") or decl:match("%f[%w_]inline%f[^%w_]") then return vim.notify("Static/inline declarations are not extracted",vim.log.levels.WARN) end
  local name=decl:match("([%a_][%w_]*)%s*%([^()]*%)%s*$"); local header=vim.api.nvim_buf_get_name(b)
  if not name or not header:match("%.[Hh]$") then return vim.notify("Save a .h header and place cursor on a simple function declaration",vim.log.levels.WARN) end
  local target=header:gsub("%.[Hh]$",".c"); local lines=vim.fn.filereadable(target)==1 and vim.fn.readfile(target) or {'#include "'..vim.fn.fnamemodify(header,":t")..'"',""}
  if table.concat(lines,"\n"):find(name.."%s*%(") then return vim.notify("Definition may already exist",vim.log.levels.WARN) end
  vim.list_extend(lines,{decl,"{","\t","}",""}); vim.fn.writefile(lines,target); vim.cmd.edit(vim.fn.fnameescape(target))
 end,{desc="Create C definition stub from header"})
 vim.api.nvim_create_user_command("CNewModule",function(a)
  local name=a.args; if not name:match("^[%w_%-]+$") then return vim.notify("Usage: :CNewModule name",vim.log.levels.ERROR) end
  local root=require("yap.projects").get_root(); vim.fn.mkdir(root.."/include","p"); vim.fn.mkdir(root.."/src","p")
  local guard=name:upper():gsub("[^%w]","_").."_H"; local h=root.."/include/"..name..".h"; local c=root.."/src/"..name..".c"
  if vim.fn.filereadable(h)==1 or vim.fn.filereadable(c)==1 then return vim.notify("Module already exists",vim.log.levels.WARN) end
  vim.fn.writefile({"#ifndef "..guard,"#define "..guard,"","#endif /* "..guard.." */"},h)
  vim.fn.writefile({'#include "'..name..'.h"',""},c); vim.cmd.edit(vim.fn.fnameescape(c))
 end,{nargs=1,desc="Create C header/source module"})
 vim.api.nvim_create_user_command("CFormat",function()
  local exe=vim.fn.exepath("clang-format"); if exe=="" then return vim.notify("clang-format is not installed",vim.log.levels.ERROR) end
  vim.cmd("silent %!"..vim.fn.fnameescape(exe))
 end,{desc="Format C/C++ buffer"})
end
return M
