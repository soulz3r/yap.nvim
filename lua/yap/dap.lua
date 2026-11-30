local M={}
function M.setup()
 local dap=require("dap")
 local lldb=vim.fn.exepath("lldb-dap")
 local codelldb=vim.fn.exepath("codelldb")
 if lldb~="" then dap.adapters.yap_lldb={type="executable",command=lldb,name="lldb"}
 elseif codelldb~="" then dap.adapters.yap_lldb={type="server",port="${port}",executable={command=codelldb,args={"--port","${port}"}}}
 else vim.notify("YAP: install lldb-dap or codelldb for C/C++ debugging",vim.log.levels.WARN); return end
 local function root() return vim.fs.root(0,{"compile_commands.json","CMakeLists.txt","Makefile",".git"}) or vim.fn.getcwd() end
 local function program()
  local r=root(); local n=vim.fn.fnamemodify(r,":t")
  for _,p in ipairs({r.."/build/bin/"..n,r.."/build/"..n,r.."/bin/"..n,r.."/a.out"}) do if vim.fn.executable(p)==1 then return p end end
  local p=vim.fn.input("Executable: ",r.."/","file")
  if p~="" and vim.fn.executable(p)==1 then return p end
  vim.notify("No executable selected",vim.log.levels.WARN); return nil
 end
 local configs={
  {name="Launch C/C++ project",type="yap_lldb",request="launch",program=program,cwd="${workspaceFolder}",stopOnEntry=false},
  {name="Launch with arguments",type="yap_lldb",request="launch",program=program,args=function() local s=vim.fn.input("Arguments: "); return s=="" and {} or vim.fn.split(s) end,cwd="${workspaceFolder}",stopOnEntry=false},
  {name="Attach to process",type="yap_lldb",request="attach",pid=require("dap.utils").pick_process,cwd="${workspaceFolder}"},
 }
 dap.configurations.c=configs
 dap.configurations.cpp=vim.deepcopy(configs)
end
return M
