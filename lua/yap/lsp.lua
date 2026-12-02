local M={}
local configured = false
function M.setup(opts)
 opts=opts or {}
 if configured then return M end
 configured=true
 local capabilities={}
 local ok,cmp=pcall(require,"cmp_nvim_lsp")
 if ok then capabilities=cmp.default_capabilities() end
 capabilities.textDocument=capabilities.textDocument or {}
 capabilities.textDocument.foldingRange={dynamicRegistration=false,lineFoldingOnly=true}
 local function on_attach(_,buf)
  if opts.keymaps == false then return end
  local map=function(lhs,rhs,desc) vim.keymap.set("n",lhs,rhs,{buffer=buf,silent=true,desc=desc}) end
  map("gd",vim.lsp.buf.definition,"Go to definition")
  map("gD",vim.lsp.buf.declaration,"Go to declaration")
  map("gr",vim.lsp.buf.references,"Find references")
  map("gi",vim.lsp.buf.implementation,"Go to implementation")
  map("K",vim.lsp.buf.hover,"Hover documentation")
 end
 vim.lsp.config("clangd",{cmd={"clangd","--background-index","--clang-tidy","--header-insertion=iwyu"},init_options={clangdFileStatus=true},capabilities=capabilities,on_attach=on_attach})
 vim.lsp.enable("clangd")
end
return M
