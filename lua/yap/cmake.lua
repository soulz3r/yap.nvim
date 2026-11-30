local M = {}
local function root()
  local file=vim.api.nvim_buf_get_name(0)
  return vim.fs.root(file~="" and vim.fs.dirname(file) or vim.fn.getcwd(), {"CMakePresets.json","CMakeLists.txt"}) or vim.fn.getcwd()
end
local function run(args)
  local exe=vim.fn.exepath(args[1])
  if exe=="" and vim.fn.executable(args[1])~=1 then return vim.notify(args[1].." is not installed or executable",vim.log.levels.ERROR) end
  if exe~="" then args[1]=exe end
  vim.cmd("botright 15new")
  vim.fn.termopen(args,{cwd=root()})
  vim.cmd("startinsert")
end
local function build_dir() return root().."/build" end
function M.configure()
  local args={"cmake","-S",root(),"-B",build_dir(),"-DCMAKE_BUILD_TYPE=Debug","-DCMAKE_EXPORT_COMPILE_COMMANDS=ON"}
  if vim.fn.exepath("ninja")~="" and vim.fn.filereadable(build_dir().."/CMakeCache.txt")~=1 then vim.list_extend(args,{"-G","Ninja"}) end
  run(args)
end
function M.build()
  if vim.fn.isdirectory(build_dir())~=1 then return M.configure() end
  run({"cmake","--build",build_dir(),"--parallel"})
end
function M.clean() run({"cmake","--build",build_dir(),"--target","clean"}) end
function M.test()
  if vim.fn.isdirectory(build_dir())~=1 then return vim.notify("Configure the project first",vim.log.levels.WARN) end
  run({"ctest","--test-dir",build_dir(),"--output-on-failure"})
end
function M.targets()
  if vim.fn.isdirectory(build_dir())~=1 then return vim.notify("Configure the project first",vim.log.levels.WARN) end
  run({"cmake","--build",build_dir(),"--target","help"})
end
function M.run()
  local name=vim.fn.fnamemodify(root(),":t")
  for _,p in ipairs({build_dir().."/bin/"..name,build_dir().."/"..name,build_dir().."/"..name..".exe"}) do
    if vim.fn.executable(p)==1 then
      local cmd={p}; local args=vim.fn.input("Arguments: ")
      if args~="" then vim.list_extend(cmd,vim.split(args,"%s+")) end
      run(cmd); return
    end
  end
  vim.notify("Build executable not found: "..name,vim.log.levels.WARN)
end
function M.setup()
  for name,fn in pairs({YapCMakeConfigure=M.configure,YapCMakeBuild=M.build,YapCMakeRun=M.run,YapCMakeClean=M.clean,YapCMakeTest=M.test,YapCMakeTargets=M.targets}) do
    vim.api.nvim_create_user_command(name,fn,{desc=name:gsub("YapCMake","CMake ")})
  end
  vim.keymap.set("n","<leader>mc",M.configure,{desc="CMake: Configure project"})
  vim.keymap.set("n","<leader>mb",M.build,{desc="CMake: Build project"})
  vim.keymap.set("n","<leader>mr",M.run,{desc="CMake: Run project"})
  vim.keymap.set("n","<leader>mC",M.clean,{desc="CMake: Clean project"})
  vim.keymap.set("n","<leader>mt",M.test,{desc="CMake: Run tests"})
  vim.keymap.set("n","<leader>mT",M.targets,{desc="CMake: List targets"})
end
return M
