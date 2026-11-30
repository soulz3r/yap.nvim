local M={}
local configured = false
function M.setup(opts)
 opts = opts or {}
 if configured then return M end
 configured = true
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
  map("<leader>ld",vim.lsp.buf.definition,"Go to definition")
  map("<leader>lD",vim.lsp.buf.declaration,"Go to declaration")
  map("<leader>li",vim.lsp.buf.implementation,"Go to implementation")
  map("<leader>lr",vim.lsp.buf.references,"Find references")
  map("<leader>lh",vim.lsp.buf.hover,"Hover documentation")
  map("<leader>ls",vim.lsp.buf.signature_help,"Signature help")
  map("<leader>lt",vim.lsp.buf.type_definition,"Go to type definition")
  map("<leader>la",vim.lsp.buf.code_action,"Code action")
  map("<leader>lR",vim.lsp.buf.rename,"Rename symbol")
  map("<leader>lf",function() vim.lsp.buf.format({async=true}) end,"Format buffer")
  map("<leader>lw",vim.lsp.buf.workspace_symbol,"Workspace symbols")
  map("<leader>lS",vim.lsp.buf.document_symbol,"Document symbols")
  map("<leader>lo",vim.diagnostic.open_float,"Show diagnostics")
 end
 vim.lsp.config("clangd",{cmd={"clangd","--background-index","--clang-tidy","--header-insertion=iwyu"},init_options={clangdFileStatus=true},capabilities=capabilities,on_attach=on_attach})
 vim.lsp.enable("clangd")
end
return M
