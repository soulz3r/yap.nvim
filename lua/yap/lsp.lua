local M={}
function M.setup()
 local capabilities={}
 local ok,cmp=pcall(require,"cmp_nvim_lsp")
 if ok then capabilities=cmp.default_capabilities() end
 capabilities.textDocument=capabilities.textDocument or {}
 capabilities.textDocument.foldingRange={dynamicRegistration=false,lineFoldingOnly=true}
 vim.lsp.config("clangd",{cmd={"clangd","--background-index","--clang-tidy","--header-insertion=iwyu"},init_options={clangdFileStatus=true},capabilities=capabilities})
 vim.lsp.enable("clangd")
end
return M
