local function reset_module(name)
  package.loaded[name] = nil
  return require(name)
end

describe("YAP project argument parsing", function()
  local projects
  before_each(function() projects = reset_module("yap.projects") end)

  it("splits plain arguments", function()
    assert.are.same({ "one", "two" }, projects.parse_args("one two"))
  end)
  it("preserves quoted spaces and empty arguments", function()
    assert.are.same({ "one two", "" }, projects.parse_args('"one two" ""'))
  end)
  it("handles escaped whitespace", function()
    assert.are.same({ "one two" }, projects.parse_args("one\\ two"))
  end)
  it("rejects an unclosed quote", function()
    local args, err = projects.parse_args('"unterminated')
    assert.is_nil(args)
    assert.is_truthy(err)
  end)
end)

describe("YAP include formatter", function()
  local formatter
  before_each(function() formatter = reset_module("yap.include_formatter") end)

  it("deduplicates and groups C standard headers", function()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.bo[buf].filetype = "c"
    vim.api.nvim_buf_set_name(buf, "/tmp/example.c")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      '#include "zeta.h"', "#include <stdio.h>", '#include "example.h"',
      "#include <stdio.h>", "", "int main(void) { return 0; }",
    })
    assert.is_true(formatter.format(buf))
    assert.are.same({
      "#include <stdio.h>", "", '#include "example.h"', "",
      '#include "zeta.h"', "", "int main(void) { return 0; }",
    }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("supports C++ filetypes", function()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.bo[buf].filetype = "cpp"
    vim.api.nvim_buf_set_name(buf, "/tmp/example.cpp")
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      "#include <vector>", '#include "example.hpp"', "", "int main() { return 0; }",
    })
    assert.is_true(formatter.format(buf))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)

describe("YAP project configuration", function()
  local config
  before_each(function()
    package.loaded["yap.project_config"] = nil
    config = require("yap.project_config")
  end)

  it("round-trips project metadata", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.is_true(config.save(root, { name = "sample", standard = "c23", tasks = {} }))
    local loaded = assert(config.load(root))
    assert.are.equal("sample", loaded.name)
    assert.are.equal(1, loaded.version)
    vim.fn.delete(root, "rf")
  end)

  it("refuses to overwrite malformed project metadata", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/.yap", "p")
    local file = root .. "/.yap/project.json"
    assert.are.equal(0, vim.fn.writefile({ "{broken" }, file))
    local before = table.concat(vim.fn.readfile(file), "\n")
    local ok = config.update(root, { name = "replacement" })
    assert.is_false(ok)
    assert.are.equal(before, table.concat(vim.fn.readfile(file), "\n"))
    vim.fn.delete(root, "rf")
  end)

  it("validates generated test-system metadata", function()
    assert.is_true(config.validate({ version = 1, build_system = "cmake", test_system = "ctest" }))
    assert.is_true(config.validate({ version = 1, build_system = "make", test_system = "none" }))
    assert.is_true(config.validate({ version = 1, build_system = "meson", test_system = "meson" }))
    assert.is_true(config.validate({ version = 1, test_system = "bats" }))
    assert.is_true(config.validate({ version = 1, test_system = "bash" }))
    assert.is_true(config.validate({ version = 1, build_system = "make", test_system = "script" }))
    assert.is_true(config.validate({ version = 1, build_system = "make", test_system = "make" }))
    assert.is_false(config.validate({ version = 1, build_system = "make", test_system = "ctest" }))
    assert.is_false(config.validate({ version = 1, build_system = "cmake", test_system = "meson" }))
    assert.is_false(config.validate({ version = 1, build_system = "cmake", test_system = "unity" }))
  end)

  it("rejects absolute and parent-relative output paths", function()
    assert.is_false(config.validate({ version = 1, build_directory = "/tmp/out" }))
    assert.is_false(config.validate({ version = 1, executable = "../outside/app" }))
    assert.is_false(config.validate({ version = 1, executable = "C:\\outside\\app.exe" }))
    assert.is_false(config.validate({ version = 1, executable = "build/../../outside" }))
    assert.is_false(config.validate({ version = 1, build_directory = "build/./nested" }))
  end)
end)

describe("YAP task validation", function()
  it("accepts argv-based tasks", function()
    local valid = require("yap.tasks").validate_task({
      command = "clang", args = { "-std=c23", "src/main.c" }, cwd = "build",
    })
    assert.is_true(valid)
  end)

  it("rejects non-string arguments", function()
    local valid = require("yap.tasks").validate_task({ command = "clang", args = { 42 } })
    assert.is_false(valid)
  end)

  it("rejects sparse and map-shaped argv tables", function()
    local tasks = require("yap.tasks")
    assert.is_false(tasks.validate_task({ command = "clang", args = { [2] = "main.c" } }))
    assert.is_false(tasks.validate_task({ command = "clang", args = { source = "main.c" } }))
    assert.is_false(require("yap.project_config").validate({
      version = 1, tasks = { build = { command = "clang", args = { [2] = "main.c" } } },
    }))
  end)

  it("rejects non-string task labels", function()
    local valid = require("yap.tasks").validate_task({ command = "clang", label = 123 })
    assert.is_false(valid)
  end)
  it("rejects non-string task environment values", function()
    local valid = require("yap.tasks").validate_task({ command = "clang", env = { CC = 1 } })
    assert.is_false(valid)
  end)
end)

describe("YAP project templates", function()
  local generator = require("yap.c_project")

  it("discovers application source files for Make and CMake", function()
    local make = assert(generator.render("sample", "make", "application"))
    assert.is_truthy(make.Makefile:find("$(wildcard src/*.c)", 1, true))
    local shell = assert(generator.render("sample", "shell", "application"))
    assert.is_truthy(shell["build.sh"]:find("src/*.c", 1, true))
    local cmake = assert(generator.render("sample", "cmake", "application"))
    assert.is_truthy(cmake["CMakeLists.txt"]:find("GLOB_RECURSE PROJECT_LIBRARY_SOURCES CONFIGURE_DEPENDS", 1, true))
  end)

  it("discovers engine and testbed sources", function()
    local make = assert(generator.render("sample", "make", "engine_testbed"))
    assert.is_truthy(make.Makefile:find("$(wildcard engine/src/*.c)", 1, true))
    local cmake = assert(generator.render("sample", "cmake", "engine_testbed"))
    assert.is_truthy(cmake["engine/CMakeLists.txt"]:find("GLOB_RECURSE ENGINE_SOURCES CONFIGURE_DEPENDS src/*.c", 1, true))
  end)

  it("generates isolated CTest suites only for CMake", function()
    local app = assert(generator.render("sample", "cmake", "application", "ctest"))
    assert.is_truthy(app["CMakeLists.txt"]:find("include(CTest)", 1, true))
    assert.is_truthy(app["CMakeLists.txt"]:find("add_subdirectory(tests)", 1, true))
    assert.is_truthy(app["tests/CMakeLists.txt"]:find("YAP_TEST_SUITE_DIRS", 1, true))
    assert.is_truthy(app["tests/yap_example/test_main.c"])
    assert.is_nil(generator.render("sample", "make", "application", "ctest"))

    local engine = assert(generator.render("sample", "cmake", "engine_testbed", "ctest"))
    assert.is_truthy(engine["CMakeLists.txt"]:find("include(CTest)", 1, true))
    assert.is_truthy(engine["tests/CMakeLists.txt"]:find("YAP_TEST_SUITE_DIRS", 1, true))
    assert.is_truthy(engine["tests/yap_example/test_main.c"])
    assert.is_truthy(engine["engine/CMakeLists.txt"]:find("GLOB_RECURSE ENGINE_SOURCES CONFIGURE_DEPENDS src/*.c", 1, true))
    local make = assert(generator.render("sample", "make", "application"))
    assert.is_truthy(make["tests/run.sh"])
    assert.is_truthy(make.Makefile:find("bash tests/run.sh", 1, true))
  end)

  it("creates shell projects when executable permissions are unavailable", function()
    local parent = vim.fn.tempname()
    local project = vim.fs.joinpath(parent, "sample")
    vim.fn.mkdir(parent, "p")

    local old_setfperm = vim.fn.setfperm
    local registry = require("yap.project_registry")
    local old_touch = registry.touch
    vim.fn.setfperm = function() return -1 end
    registry.touch = function() return true end

    -- This test covers project generation and permission fallback, not the
    -- editor navigation side effect. Keep the generated file out of the buffer
    -- list so deleting the temporary project cannot leave a stale buffer.
    local old_edit = vim.cmd.edit
    vim.cmd.edit = function() end
    local ok, err = pcall(generator.create, "sample", "shell", "application", parent)
    vim.cmd.edit = old_edit

    vim.fn.setfperm = old_setfperm
    registry.touch = old_touch

    assert.is_true(ok, tostring(err))
    assert.are.equal(1, vim.fn.filereadable(vim.fs.joinpath(project, "build.sh")))
    assert.are.equal(1, vim.fn.filereadable(vim.fs.joinpath(project, "clean.sh")))
    local readme = table.concat(vim.fn.readfile(vim.fs.joinpath(project, "README.md")), "\\n")
    assert.is_truthy(readme:find("bash build.sh", 1, true))
    assert.is_truthy(readme:find("bash clean.sh", 1, true))

    -- Project generation opens src/main.c. Close that buffer before deleting
    -- its backing project directory so later tests cannot restore a stale path.
    local generated_buf = vim.api.nvim_get_current_buf()
    local scratch = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(scratch)
    if vim.api.nvim_buf_is_valid(generated_buf) then
      vim.api.nvim_buf_delete(generated_buf, { force = true })
    end
    vim.fn.delete(parent, "rf")
  end)
end)

describe("YAP existing-project test setup", function()
  local enable

  before_each(function()
    package.loaded["yap.test_systems.enable"] = nil
    enable = require("yap.test_systems.enable")
  end)

  it("offers native and standalone choices for CMake projects", function()
    local choices = enable.choices("cmake")
    assert.are.same({ "cmake", "script" }, vim.tbl_map(function(choice)
      return choice.system
    end, choices))
    assert.are.equal("CTest", choices[1].label)
    assert.are.equal("Standalone C runner", choices[2].label)
  end)

  it("offers native and standalone choices for Meson and Make projects", function()
    assert.are.same({ "meson", "script" }, vim.tbl_map(function(choice)
      return choice.system
    end, enable.choices("meson")))
    assert.are.same({ "make", "script" }, vim.tbl_map(function(choice)
      return choice.system
    end, enable.choices("make")))
  end)

  it("offers only the standalone runner when no supported build system is detected", function()
    local choices = enable.choices(nil)
    assert.are.same({ "script" }, vim.tbl_map(function(choice)
      return choice.system
    end, choices))
  end)

  it("adds a runnable CTest example without replacing CMake configuration", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    local cmake = root .. "/CMakeLists.txt"
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)",
      "project(existing C)",
      "include(CTest)",
      "add_executable(existing src/main.c)",
    }, cmake))
    local original = table.concat(vim.fn.readfile(cmake), "\n")

    assert.is_true(enable.enable(root, "cmake"))
    local updated = table.concat(vim.fn.readfile(cmake), "\n")
    assert.is_truthy(updated:find(original, 1, true))
    assert.is_truthy(updated:find("add_test(NAME yap_example_tests", 1, true))
    assert.are.equal(1, vim.fn.filereadable(root .. "/tests/yap_example/test_main.c"))
    assert.are.equal(1, vim.fn.filereadable(root .. "/tests/yap_example/example_test.c"))
    assert.are.equal(0, vim.fn.filereadable(root .. "/tests/run.sh"))
    assert.are.equal("ctest", require("yap.test_systems").detect(root))
    vim.fn.delete(root, "rf")
  end)

  it("adds a Meson test target to an existing Meson project", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    local path = root .. "/meson.build"
    assert.are.equal(0, vim.fn.writefile({ "project('existing', 'c')", "test('smoke', find_program('true'))" }, path))
    assert.is_true(enable.enable(root, "meson"))
    local updated = table.concat(vim.fn.readfile(path), "\n")
    assert.is_truthy(updated:find("test('yap-example'", 1, true))
    assert.are.equal("meson", require("yap.test_systems").detect(root))
    vim.fn.delete(root, "rf")
  end)

  it("adds a collision-safe Make target and standalone runner", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    assert.are.equal(0, vim.fn.writefile({ "all:", "\t@echo build" }, root .. "/Makefile"))
    assert.is_true(enable.enable(root, "make"))
    local makefile = table.concat(vim.fn.readfile(root .. "/Makefile"), "\n")
    assert.is_truthy(makefile:find(".PHONY: test", 1, true))
    assert.are.equal(1, vim.fn.filereadable(root .. "/tests/run.sh"))
    assert.are.equal("make", require("yap.test_systems").detect(root))
    local targets = assert(require("yap.test_systems").discover(root))
    assert.are.same({ "test" }, targets)
    vim.fn.delete(root, "rf")
  end)

  it("adds a runnable test setup to a folder without a build system", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    assert.is_true(enable.enable(root, "script"))
    assert.are.equal(1, vim.fn.filereadable(root .. "/tests/run.sh"))
    assert.are.equal("script", require("yap.test_systems").detect(root))
    local clang, bash = vim.fn.exepath("clang"), vim.fn.exepath("bash")
    if clang ~= "" and bash ~= "" then
      local result = vim.system({ bash, "tests/run.sh" }, { cwd = root, text = true }):wait()
      assert.are.equal(0, result.code, result.stdout .. "\\n" .. result.stderr)
    end
    vim.fn.delete(root, "rf")
  end)

  it("never overwrites an existing sample directory", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/tests/yap_example", "p")
    assert.are.equal(0, vim.fn.writefile({ "keep me" }, root .. "/tests/yap_example/test_main.c"))
    assert.is_false(enable.enable(root, "script"))
    assert.are.same({ "keep me" }, vim.fn.readfile(root .. "/tests/yap_example/test_main.c"))
    vim.fn.delete(root, "rf")
  end)
end)


describe("YAP generated C runner detection", function()
  it("does not report a runner when its C test source directory is empty", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/tests", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/sh", "exit 0" }, root .. "/tests/run.sh"))
    local runner = require("yap.test_systems.script")
    assert.is_false(runner.detect(root, {}))
    assert.are.equal(0, vim.fn.writefile({ "int test(void) { return 0; }" }, root .. "/tests/test.c"))
    assert.is_true(runner.detect(root, {}))
    vim.fn.delete(root, "rf")
  end)
end)


describe("YAP test-system detection", function()
  local systems = require("yap.test_systems")

  it("detects recursive Bats suites in existing projects", function()
    local root = vim.fn.tempname()
    local nested = vim.fs.joinpath(root, "tests", "integration")
    vim.fn.mkdir(nested, "p")
    assert.are.equal(0, vim.fn.writefile({ "@test \"smoke\" { true; }" }, nested .. "/smoke.bats"))
    assert.are.equal("bats", systems.detect(root))
    local files = assert(systems.discover(root))
    assert.are.equal(1, #files)
    assert.are.equal("tests/integration/smoke.bats", files[1])
    vim.fn.delete(root, "rf")
  end)

  it("offers Enable tests when a build project has no registered test suite", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)",
      "project(existing C)",
      "include(CTest)",
    }, root .. "/CMakeLists.txt"))
    assert.is_nil(systems.detect(root))
    local labels = vim.tbl_map(function(item) return item.label end, require("yap.actions").project_items(root))
    assert.is_true(vim.tbl_contains(labels, "Enable tests"))
    vim.fn.delete(root, "rf")
  end)


  it("labels detected test systems whose required tools are missing", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/tests/bash", "p")
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)", "include(CTest)",
      "add_test(NAME smoke COMMAND cmake -E true)",
    }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/bash", "exit 0" }, root .. "/tests/bash/run.sh"))
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/bash", "exit 0" }, root .. "/tests/bash/smoke.test.sh"))
    local old_select, old_exepath = vim.ui.select, vim.fn.exepath
    local choices
    vim.ui.select = function(items) choices = items end
    vim.fn.exepath = function(name)
      if name == "cmake" or name == "bash" then return name end
      return ""
    end
    require("yap.test_systems").open(root)
    vim.ui.select, vim.fn.exepath = old_select, old_exepath
    local ctest_choice = vim.tbl_filter(function(item) return item.name == "ctest" end, choices)[1]
    assert.is_truthy(ctest_choice)
    assert.is_truthy(ctest_choice.label:find("missing: ctest", 1, true))
    vim.fn.delete(root, "rf")
  end)

  it("detects existing CTest and Meson projects without YAP metadata", function()
    local cmake_root = vim.fn.tempname()
    vim.fn.mkdir(cmake_root, "p")
    assert.are.equal(0, vim.fn.writefile({ "include(CTest)", "add_test(NAME smoke COMMAND cmake -E true)" }, cmake_root .. "/CMakeLists.txt"))
    assert.are.equal("ctest", systems.detect(cmake_root))
    vim.fn.mkdir(cmake_root .. "/tests", "p")
    assert.are.equal(0, vim.fn.writefile({ "@test \"helper\" { true; }" }, cmake_root .. "/tests/helper.bats"))
    assert.are.equal("ctest", systems.detect(cmake_root), "CMake projects should prefer CTest over incidental Bats files")
    vim.fn.delete(cmake_root, "rf")

    local meson_root = vim.fn.tempname()
    vim.fn.mkdir(meson_root, "p")
    assert.are.equal(0, vim.fn.writefile({ "project('sample', 'c')", "test('smoke', find_program('true'))" }, meson_root .. "/meson.build"))
    assert.are.equal("meson", systems.detect(meson_root))
    vim.fn.delete(meson_root, "rf")
  end)

  it("detects existing Make test and check targets", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.are.equal(0, vim.fn.writefile({
      "test:",
      "\\t@echo running tests",
      "check:",
      "\\t@echo checking",
    }, root .. "/Makefile"))
    assert.are.equal("make", systems.detect(root))
    assert.are.same({ "test", "check" }, systems.discover(root))
    vim.fn.delete(root, "rf")
  end)

  it("adds a test action for a Bash-only project without a build system", function()
    local root = vim.fn.tempname()
    local nested = vim.fs.joinpath(root, "tests", "unit")
    vim.fn.mkdir(nested, "p")
    assert.are.equal(0, vim.fn.writefile({ "@test \"example\" { true; }" }, nested .. "/example.bats"))
    local items = require("yap.actions").project_items(root)
    local labels = vim.tbl_map(function(item) return item.label end, items)
    assert.is_true(vim.tbl_contains(labels, "Run tests"))
    assert.is_true(vim.tbl_contains(labels, "Add another test suite"))
    vim.fn.delete(root, "rf")
  end)

  it("detects tests added after generating a no-tests project", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(root .. "/.yap", "p")
    assert.are.equal(0, vim.fn.writefile({ "include(CTest)", "add_test(NAME smoke COMMAND cmake -E true)" }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({
      '{"version":1,"build_system":"cmake","test_system":"none"}',
    }, root .. "/.yap/project.json"))
    assert.are.equal("ctest", systems.detect(root))
    vim.fn.delete(root, "rf")
  end)

  it("enables CTest in an existing CMake project without replacing its contents", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    local path = root .. "/CMakeLists.txt"
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)",
      "project(existing C)",
      "add_executable(existing src/main.c)",
    }, path))
    local original = table.concat(vim.fn.readfile(path), "\n")
    assert.is_true(require("yap.test_systems.ctest").enable(root))
    local updated = table.concat(vim.fn.readfile(path), "\n")
    assert.is_truthy(updated:find(original, 1, true))
    assert.is_truthy(updated:find("include(CTest)", 1, true))
    assert.are.equal("ctest", systems.detect(root))
    vim.fn.delete(root, "rf")
  end)
end)

describe("YAP optional integrations", function()
  it("loads the plugin without nvim-dap installed", function()
    package.loaded["dap"] = nil
    local yap = require("yap")
    assert.is_table(yap.dap)
    assert.is_false(yap.dap.setup({ enabled = true }))
  end)

  it("preserves user-defined C and C++ DAP configurations", function()
    local old_dap, old_module = package.loaded["dap"], package.loaded["yap.dap"]
    local old_exepath, old_executable = vim.fn.exepath, vim.fn.executable
    local fake = { adapters = {}, configurations = {
      c = { { name = "My C debugger", type = "custom", request = "launch" } },
      cpp = { { name = "My C++ debugger", type = "custom", request = "launch" } },
    } }
    package.loaded["dap"] = fake
    package.loaded["yap.dap"] = nil
    vim.fn.exepath = function(name) if name == "lldb-dap" then return "lldb-dap" end return old_exepath(name) end
    vim.fn.executable = function(name) if name == "lldb-dap" then return 0 end return old_executable(name) end
    local ok = require("yap.dap").setup({ keymaps = false })
    assert.is_true(ok)
    assert.are.equal("My C debugger", fake.configurations.c[1].name)
    assert.are.equal("My C++ debugger", fake.configurations.cpp[1].name)
    assert.is_truthy(vim.tbl_contains(vim.tbl_map(function(item) return item.name end, fake.configurations.c), "Launch C/C++ project"))
    vim.fn.exepath, vim.fn.executable = old_exepath, old_executable
    package.loaded["dap"], package.loaded["yap.dap"] = old_dap, old_module
  end)
end)

describe("YAP generated project integration", function()
  it("builds generated templates and discovers added source files", function()
    if vim.fn.has("win32") == 1 then return end
    local clang = vim.fn.exepath("clang")
    local make = vim.fn.exepath("make")
    local cmake = vim.fn.exepath("cmake")
    local bash = vim.fn.exepath("bash")
    if clang == "" or make == "" or cmake == "" or bash == "" then
      pending("clang, make, cmake, and bash are required for template integration tests")
      return
    end

    local generator = require("yap.c_project")
    for _, build_system in ipairs({ "shell", "make", "cmake" }) do
      for _, project_type in ipairs({ "application", "engine_testbed" }) do
        local root = vim.fn.tempname()
        vim.fn.mkdir(root, "p")
        local files = assert(generator.render("sample", build_system, project_type))
        for relative, content in pairs(files) do
          local path = vim.fs.joinpath(root, relative)
          vim.fn.mkdir(vim.fs.dirname(path), "p")
          local lines = vim.split(content, "\n", { plain = true, trimempty = true })
          assert.are.equal(0, vim.fn.writefile(lines, path), "could not write " .. relative)
        end

        local source_dir = project_type == "engine_testbed" and "engine/src" or "src"
        local extra_dir = build_system == "cmake" and vim.fs.joinpath(source_dir, "nested") or source_dir
        vim.fn.mkdir(vim.fs.joinpath(root, extra_dir), "p")
        local extra = vim.fs.joinpath(root, extra_dir, "extra.c")
        assert.are.equal(0, vim.fn.writefile({ "int sample_extra(void) { return 0; }" }, extra))
        if project_type == "application" then
          assert.are.equal(0, vim.fn.writefile({
            '#include "sample.h"', "int sample_extra(void);", "int main(void)",
            "{", "  return sample_run() + sample_extra();", "}",
          }, vim.fs.joinpath(root, "src", "main.c")))
        else
          assert.are.equal(0, vim.fn.writefile({
            '#include "sample.h"', '#include "testbed.h"', "int sample_extra(void);",
            "int testbed_run(void)", "{", "  return sample_engine_init() + sample_extra();", "}",
          }, vim.fs.joinpath(root, "testbed", "src", "testbed.c")))
        end
        local result
        if build_system == "shell" then
          result = vim.system({ bash, "build.sh" }, { cwd = root, text = true }):wait()
        elseif build_system == "make" then
          result = vim.system({ make, "-C", root }, { cwd = root, text = true }):wait()
        else
          local configure = vim.system({
            cmake, "-S", root, "-B", vim.fs.joinpath(root, "build"), "-DCMAKE_C_COMPILER=clang",
          }, { cwd = root, text = true }):wait()
          assert.are.equal(0, configure.code, configure.stderr)
          result = vim.system({ cmake, "--build", vim.fs.joinpath(root, "build") }, {
            cwd = root, text = true,
          }):wait()
        end

        assert.are.equal(0, result.code, result.stderr)
        local executable_name = "sample" .. (project_type == "engine_testbed" and "_testbed" or "")
        local executable_dir = build_system == "cmake" and "build/bin" or "bin"
        local executable_path = vim.fs.joinpath(root, executable_dir, executable_name)
        assert.are.equal(1, vim.fn.filereadable(executable_path),
          build_system .. " / " .. project_type .. " did not produce " .. executable_path .. "\\n" .. (result.stdout or "") .. "\\n" .. (result.stderr or ""))
        vim.fn.delete(root, "rf")
      end
    end
  end)
end)



describe("YAP generated compiler selection", function()
  it("does not hardcode Clang in generated build and test scripts", function()
    local generator = require("yap.c_project")
    local shell = assert(generator.render("sample", "shell", "application"))
    assert.is_truthy(shell["build.sh"]:find("command -v gcc", 1, true))
    assert.is_truthy(shell["tests/run.sh"]:find("command -v cc", 1, true))
    local make = assert(generator.render("sample", "make", "application"))
    assert.is_truthy(make.Makefile:find("CC=cc", 1, true))
    assert.is_nil(make.Makefile:find("CC := clang", 1, true))
  end)
end)


describe("YAP generated script-test projects", function()
  it("builds and runs recursive tests for Make and Bash app and engine layouts", function()
    if vim.fn.has("win32") == 1 then return end
    local clang, bash = vim.fn.exepath("clang"), vim.fn.exepath("bash")
    if clang == "" or bash == "" then
      pending("clang and bash are required for generated script-test integration tests")
      return
    end

    local generator = require("yap.c_project")
    for _, build_system in ipairs({ "shell", "make" }) do
      for _, project_type in ipairs({ "application", "engine_testbed" }) do
        local root = vim.fn.tempname()
        vim.fn.mkdir(root, "p")
        local generated = assert(generator.render("sample", build_system, project_type))
        assert.is_truthy(generated["tests/run.sh"])
        for relative, content in pairs(generated) do
          local path = vim.fs.joinpath(root, relative)
          vim.fn.mkdir(vim.fs.dirname(path), "p")
          local lines = vim.split(content, "\n", { plain = true, trimempty = true })
          assert.are.equal(0, vim.fn.writefile(lines, path), "could not write " .. relative)
        end

        local result = vim.system({ bash, "tests/run.sh" }, { cwd = root, text = true }):wait()
        assert.are.equal(0, result.code, result.stdout .. "\n" .. result.stderr)

        if build_system == "make" and vim.fn.exepath("make") ~= "" then
          local make_result = vim.system({ "make", "test" }, { cwd = root, text = true }):wait()
          assert.are.equal(0, make_result.code, make_result.stdout .. "\n" .. make_result.stderr)
        end
        vim.fn.delete(root, "rf")
      end
    end
  end)
end)

describe("YAP generated CTest projects", function()
  it("builds and runs recursive application and engine tests", function()
    if vim.fn.has("win32") == 1 then return end
    local clang, cmake, ctest = vim.fn.exepath("clang"), vim.fn.exepath("cmake"), vim.fn.exepath("ctest")
    if clang == "" or cmake == "" or ctest == "" then
      pending("clang, cmake, and ctest are required for generated CTest integration tests")
      return
    end

    local generator = require("yap.c_project")
    for _, project_type in ipairs({ "application", "engine_testbed" }) do
      local root = vim.fn.tempname()
      vim.fn.mkdir(root, "p")
      local files = assert(generator.render("sample", "cmake", project_type, "ctest"))
      for relative, content in pairs(files) do
        local path = vim.fs.joinpath(root, relative)
        vim.fn.mkdir(vim.fs.dirname(path), "p")
        local lines = vim.split(content, "\n", { plain = true, trimempty = true })
        assert.are.equal(0, vim.fn.writefile(lines, path), "could not write " .. relative)
      end

      local source_dir = project_type == "engine_testbed" and "engine/src/nested" or "src/nested"
      vim.fn.mkdir(vim.fs.joinpath(root, source_dir), "p")
      assert.are.equal(0, vim.fn.writefile({
        "int sample_nested_source(void)", "{", "  return 0;", "}",
      }, vim.fs.joinpath(root, source_dir, "extra.c")))

      local build = vim.fs.joinpath(root, "build")
      local configure = vim.system({
        cmake, "-S", root, "-B", build, "-DCMAKE_C_COMPILER=" .. clang,
      }, { cwd = root, text = true }):wait()
      assert.are.equal(0, configure.code, configure.stdout .. "\n" .. configure.stderr)

      local compile = vim.system({ cmake, "--build", build }, { cwd = root, text = true }):wait()
      assert.are.equal(0, compile.code, compile.stdout .. "\n" .. compile.stderr)

      local result = vim.system({
        ctest, "--test-dir", build, "--output-on-failure",
      }, { cwd = root, text = true }):wait()
      assert.are.equal(0, result.code, result.stdout .. "\n" .. result.stderr)
      vim.fn.delete(root, "rf")
    end
  end)
end)

describe("YAP core keymaps", function()
  it("registers project workflows without Telescope", function()
    local actions = require("yap.actions")
    local old_set, old_command = vim.keymap.set, vim.api.nvim_create_user_command
    local maps, commands = {}, {}
    vim.keymap.set = function(mode, lhs, rhs, opts) maps[lhs] = { mode = mode, rhs = rhs, opts = opts } end
    vim.api.nvim_create_user_command = function(name, callback, opts) commands[name] = { callback = callback, opts = opts } end
    actions.setup({ keymaps = true })
    vim.keymap.set, vim.api.nvim_create_user_command = old_set, old_command
    for _, lhs in ipairs({ "<leader>pa", "<leader>pp", "<leader>pr", "<leader>pb", "<leader>ps", "<leader>pt", "<leader>pd" }) do
      assert.is_truthy(maps[lhs], "missing mapping: " .. lhs)
    end
    for _, lhs in ipairs({ "<leader>pi", "<leader>pA", "<leader>pn", "<leader>pg", "<leader>pD",
      "<leader>pc", "<leader>pB", "<leader>pe", "<leader>pT" }) do
      assert.is_nil(maps[lhs], "unexpected direct mapping: " .. lhs)
    end
    assert.is_truthy(commands.YapActions)
    assert.is_truthy(commands.YapProjects)
  end)

  it("exposes C and LSP actions through the contextual palette", function()
    local actions = require("yap.actions")
    local old_filetype = vim.bo.filetype
    vim.bo.filetype = "c"
    local old_clients = vim.lsp.get_clients
    vim.lsp.get_clients = function() return { { name = "clangd" } } end
    local labels = vim.tbl_map(function(item) return item.label end, actions.palette_items())
    vim.bo.filetype = old_filetype
    vim.lsp.get_clients = old_clients
    for _, label in ipairs({
      "C · Change directory to file", "C · Change directory to Git root",
      "C · Copy file path", "C · Switch source/header", "C · Insert include",
      "C · Project information", "C · Format buffer", "C · Format includes",
      "C · Browse symbols", "C · Create module", "C · Extract definition",
      "C · Struct initializer", "LSP · Go to definition", "LSP · Find references",
      "LSP · Rename symbol", "LSP · Format buffer",
    }) do
      assert.is_true(vim.tbl_contains(labels, label), "missing palette action: " .. label)
    end
  end)

  it("keeps project management available without another direct mapping", function()
    local actions = require("yap.actions")
    local old_set, old_command = vim.keymap.set, vim.api.nvim_create_user_command
    local maps, commands = {}, {}
    vim.keymap.set = function(_, lhs, rhs, opts) maps[lhs] = { rhs = rhs, opts = opts } end
    vim.api.nvim_create_user_command = function(name, callback, opts) commands[name] = { callback = callback, opts = opts } end
    actions.setup({ keymaps = true, projects_dir = "/tmp" })
    vim.keymap.set, vim.api.nvim_create_user_command = old_set, old_command
    assert.is_nil(maps["<leader>pA"])
    assert.is_truthy(commands.YapProjectsAdd)
    assert.are.equal("?", commands.YapProjectsAdd.opts.nargs)
    assert.are.equal("dir", commands.YapProjectsAdd.opts.complete)
  end)

  it("respects keymaps=false while retaining user commands", function()
    local actions = require("yap.actions")
    local old_set, old_command = vim.keymap.set, vim.api.nvim_create_user_command
    local count, commands = 0, {}
    vim.keymap.set = function() count = count + 1 end
    vim.api.nvim_create_user_command = function(name) commands[name] = true end
    actions.setup({ keymaps = false })
    vim.keymap.set, vim.api.nvim_create_user_command = old_set, old_command
    assert.are.equal(0, count)
    assert.is_true(commands.YapActions)
    assert.is_true(commands.YapProjects)
  end)
end)




  it("does not classify source files inside generated or vendored directories", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/vendor", "p")
    vim.fn.mkdir(root .. "/build", "p")
    vim.fn.mkdir(root .. "/scripts", "p")
    vim.fn.mkdir(root .. "/out/build", "p")
    vim.fn.mkdir(root .. "/.yap", "p")
    assert.are.equal(0, vim.fn.writefile({ '{"version":1,"build_directory":"out/build"}' }, root .. "/.yap/project.json"))
    assert.are.equal(0, vim.fn.writefile({ "int vendor(void) { return 0; }" }, root .. "/vendor/main.cpp"))
    assert.are.equal(0, vim.fn.writefile({ "int generated(void) { return 0; }" }, root .. "/build/main.c"))
    assert.are.equal(0, vim.fn.writefile({ "int custom_generated(void) { return 0; }" }, root .. "/out/build/generated.c"))
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/bash", "exit 0" }, root .. "/scripts/build.sh"))
    assert.are.same({ "Bash" }, require("yap.project_inspection").inspect(root).languages)
    vim.fn.delete(root, "rf")
  end)

describe("YAP Makefile discovery", function()
  it("recognizes GNUmakefile and lowercase makefile consistently", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.are.equal(0, vim.fn.writefile({ "all:", "test:", "clean:" }, root .. "/GNUmakefile"))
    assert.are.equal("make", require("yap.projects").detect_build_system(root))
    local info = require("yap.project_inspection").inspect(root)
    assert.is_true(info.has_makefile)
    assert.are.equal(vim.fs.normalize(root .. "/GNUmakefile"), vim.fs.normalize(info.makefile_path))
    assert.is_true(require("yap.test_systems.make").detect(root))
    vim.fn.delete(root .. "/GNUmakefile")
    assert.are.equal(0, vim.fn.writefile({ "all:" }, root .. "/makefile"))
    assert.are.equal("make", require("yap.projects").detect_build_system(root))
    vim.fn.delete(root, "rf")
  end)
end)


describe("YAP multi-configuration executable discovery", function()
  it("finds executables under CMake configuration-specific output directories", function()
    local root = vim.fn.tempname()
    local name = vim.fn.fnamemodify(root, ":t")
    local suffix = vim.fn.has("win32") == 1 and ".exe" or ""
    local directory = root .. "/build/bin/Debug"
    vim.fn.mkdir(directory, "p")
    assert.are.equal(0, vim.fn.writefile({ "cmake_minimum_required(VERSION 3.21)", "project(sample C)" }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({ "CMAKE_CONFIGURATION_TYPES:STRING=Debug;Release" }, root .. "/build/CMakeCache.txt"))
    local executable = directory .. "/" .. name .. suffix
    assert.are.equal(0, vim.fn.writefile({ "binary" }, executable))
    if vim.fn.has("win32") ~= 1 then vim.fn.setfperm(executable, "rwxr-xr-x") end
    vim.fn.mkdir(root .. "/build/bin/Release", "p")
    local release_executable = root .. "/build/bin/Release/" .. name .. suffix
    assert.are.equal(0, vim.fn.writefile({ "binary" }, release_executable))
    if vim.fn.has("win32") ~= 1 then vim.fn.setfperm(release_executable, "rwxr-xr-x") end
    assert.are.equal(vim.fs.normalize(executable), vim.fs.normalize(require("yap.projects").project_executable(root)))
    local _, found = require("yap.projects").list_executables(root)
    assert.are.equal(1, #found)
    assert.is_true(vim.tbl_contains(vim.tbl_map(vim.fs.normalize, found), vim.fs.normalize(executable)))
    vim.fn.delete(root, "rf")
  end)
end)


describe("YAP project metadata inspection", function()
  it("reports malformed project configuration instead of silently treating it as absent", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/.yap", "p")
    assert.are.equal(0, vim.fn.writefile({ "{ invalid json" }, root .. "/.yap/project.json"))
    local info = require("yap.project_inspection").inspect(root)
    assert.is_true(info.has_project_config)
    assert.is_truthy(info.config_error)
    vim.fn.delete(root, "rf")
  end)
end)

describe("YAP project task availability", function()
  local root
  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
  end)
  after_each(function() vim.fn.delete(root, "rf") end)

  it("does not offer built-in tasks that the project cannot perform", function()
    local tasks = require("yap.tasks").list(root)
    assert.are.same({}, tasks)
  end)

  it("filters build, clean, and test tasks using detected project capabilities", function()
    assert.are.equal(0, vim.fn.writefile({
      "all:", "test:", "check:", "yap-test:", "clean:",
    }, root .. "/Makefile"))
    local tasks = require("yap.tasks").list(root)
    local names = vim.tbl_map(function(item) return item.name end, tasks)
    assert.is_true(vim.tbl_contains(names, "build"))
    assert.is_true(vim.tbl_contains(names, "run"))
    assert.is_true(vim.tbl_contains(names, "clean"))
    assert.is_true(vim.tbl_contains(names, "rebuild"))
    assert.is_true(vim.tbl_contains(names, "test"))
    assert.is_false(vim.tbl_contains(names, "debug"))
  end)

  it("passes the selected project to the built-in debug task", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local dap = require("yap.dap")
    local old_launch, launched = dap.launch, nil
    dap.launch = function(path) launched = path end
    require("yap.tasks").run("debug", root)
    dap.launch = old_launch
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(launched))
    vim.fn.delete(root, "rf")
  end)

  it("keeps custom tasks available in a folder without a build system", function()
    vim.fn.mkdir(root .. "/.yap", "p")
    assert.are.equal(0, vim.fn.writefile({
      '{"version":1,"tasks":{"format":{"command":"clang-format","args":["-i","src/main.c"]}}}',
    }, root .. "/.yap/project.json"))
    local tasks = require("yap.tasks").list(root)
    assert.are.equal(1, #tasks)
    assert.are.equal("format", tasks[1].name)
  end)
end)

describe("YAP test picker behavior", function()
  it("offers a distinct run-all choice and dispatches it without a filter", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/tests", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/tests/sample.c"))
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/sh", "exit 0" }, root .. "/tests/run.sh"))
    local projects = require("yap.projects")
    local old_select, old_run_task = vim.ui.select, projects.run_task
    local selected, dispatched
    vim.ui.select = function(items, opts, callback)
      selected = items
      callback(items[1])
    end
    projects.run_task = function(task, path) dispatched = { task = task, path = path } end
    require("yap.test_systems").open(root)
    vim.ui.select, projects.run_task = old_select, old_run_task
    assert.are.equal("Run all tests", selected[1].label)
    assert.is_true(dispatched.task.label == "C tests")
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(dispatched.path))
    vim.fn.delete(root, "rf")
  end)

  it("runs every detected Make test target when no filter is supplied", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.are.equal(0, vim.fn.writefile({ "test:", "check:", "yap-test:" }, root .. "/Makefile"))
    local projects = require("yap.projects")
    local old_run_task, old_exepath, dispatched = projects.run_task, vim.fn.exepath
    projects.run_task = function(task) dispatched = task end
    vim.fn.exepath = function(name) return name == "make" and "make" or old_exepath(name) end
    require("yap.test_systems.make").run(root)
    projects.run_task, vim.fn.exepath = old_run_task, old_exepath
    assert.are.same({ "-C", root, "test", "check", "yap-test" }, dispatched.args)
    vim.fn.delete(root, "rf")
  end)
end)



describe("YAP asynchronous test discovery", function()
  it("refreshes CTest test names without blocking the picker", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.are.equal(0, vim.fn.writefile({
      "file(GLOB_RECURSE YAP_EXAMPLE_TEST_SOURCES tests/yap_example/*.c)",
      "add_test(NAME yap_example_tests COMMAND yap_example_tests)",
      "add_test(NAME yap_example_tests_2 COMMAND yap_example_tests_2)",
      "add_test(NAME yap_example_tests_3 COMMAND yap_example_tests_3)",
    }, root .. "/CMakeLists.txt"))
    local ctest = require("yap.test_systems.ctest")
    local old_system, old_exepath = vim.system, vim.fn.exepath
    local commands, discovered = {}, nil
    vim.fn.exepath = function(name)
      if name == "cmake" or name == "ctest" then return name end
      return old_exepath(name)
    end
    vim.system = function(command, _, callback)
      commands[#commands + 1] = command
      if callback then
        local stdout = command[1] == "ctest"
          and '{"tests":[{"name":"unit"},{"name":"yap_example_tests_3"},{"name":"integration"},{"name":"yap_example_tests_2"}]}'
          or ""
        callback({ code = 0, stdout = stdout, stderr = "" })
      end
      return {}
    end
    ctest.discover_async(root, function(items, err) discovered = { items = items, err = err } end)
    vim.wait(1000, function() return discovered ~= nil end)
    vim.system, vim.fn.exepath = old_system, old_exepath
    assert.is_nil(discovered.err)
    assert.are.same({ "integration", "unit", "yap_example_tests_2" }, discovered.items)
    assert.are.equal("cmake", commands[1][1])
    assert.are.equal("ctest", commands[2][1])
    vim.fn.delete(root, "rf")
  end)

  it("introspects Meson tests asynchronously when a build directory exists", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/build/meson-private", "p")
    assert.are.equal(0, vim.fn.writefile({ "configured" }, root .. "/build/meson-private/coredata.dat"))
    local meson = require("yap.test_systems.meson")
    local old_system, old_exepath = vim.system, vim.fn.exepath
    local commands, discovered = {}, nil
    vim.fn.exepath = function(name) return name == "meson" and "meson" or old_exepath(name) end
    vim.system = function(args, _, callback)
      commands[#commands + 1] = args
      local stdout = args[2] == "introspect" and '[{"name":"unit"}]' or ""
      callback({ code = 0, stdout = stdout, stderr = "" })
      return {}
    end
    meson.discover_async(root, function(items, err) discovered = { items = items, err = err } end)
    vim.wait(1000, function() return discovered ~= nil end)
    vim.system, vim.fn.exepath = old_system, old_exepath
    assert.is_nil(discovered.err)
    assert.are.same({ "unit" }, discovered.items)
    assert.are.same({ "meson", "setup", "--reconfigure", vim.fs.normalize(root .. "/build"), vim.fs.normalize(root) },
      { commands[1][1], commands[1][2], commands[1][3], vim.fs.normalize(commands[1][4]), vim.fs.normalize(commands[1][5]) })
    assert.are.same({ "meson", "introspect", "--tests", vim.fs.normalize(root .. "/build") },
      { commands[2][1], commands[2][2], commands[2][3], vim.fs.normalize(commands[2][4]) })
    vim.fn.delete(root, "rf")
  end)
end)

describe("YAP project action consistency", function()
  it("avoids duplicate generic and CMake-specific actions", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    assert.are.equal(0, vim.fn.writefile({ "cmake_minimum_required(VERSION 3.21)", "project(sample C)" }, root .. "/CMakeLists.txt"))
    local labels = vim.tbl_map(function(item) return item.label end, require("yap.actions").project_items(root))
    assert.is_true(vim.tbl_contains(labels, "Build only"))
    assert.is_false(vim.tbl_contains(labels, "Clean"))
    assert.is_false(vim.tbl_contains(labels, "Clean and rebuild"))
    assert.is_true(vim.tbl_contains(labels, "CMake · Configure"))
    assert.is_false(vim.tbl_contains(labels, "CMake · List targets"))
    for _, duplicate in ipairs({ "CMake · Build", "CMake · Run", "CMake · Clean", "CMake · Run tests" }) do
      assert.is_false(vim.tbl_contains(labels, duplicate), "duplicate action: " .. duplicate)
    end
    vim.fn.delete(root, "rf")
  end)



  it("binds CMake and debugger actions to the project selected in the picker", function()
    local root, other = vim.fn.tempname(), vim.fn.tempname()
    vim.fn.mkdir(root .. "/build", "p")
    vim.fn.mkdir(other .. "/.git", "p")
    assert.are.equal(0, vim.fn.writefile({ "cmake_minimum_required(VERSION 3.21)", "project(sample C)" }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({ "configured" }, root .. "/build/CMakeCache.txt"))
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, other .. "/main.c"))
    local original_buf, original_cwd = vim.api.nvim_get_current_buf(), vim.fn.getcwd()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, other .. "/main.c")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_set_current_dir(other)
    local cmake, dap = require("yap.cmake"), require("yap.dap")
    local old_configure, old_targets = cmake.configure, cmake.targets
    local old_available, old_launch = dap.available, dap.launch
    local configured, listed, launched
    cmake.configure = function(path) configured = path end
    cmake.targets = function(path) listed = path end
    dap.available = function() return true end
    dap.launch = function(path) launched = path end
    local items = require("yap.actions").project_items(root)
    for _, item in ipairs(items) do
      if item.label == "CMake · Configure" then item.run()
      elseif item.label == "CMake · List targets" then item.run()
      elseif item.label == "Build and debug" then item.run() end
    end
    cmake.configure, cmake.targets = old_configure, old_targets
    dap.available, dap.launch = old_available, old_launch
    -- Do not restore an unrelated test buffer here. Its temporary project may
    -- be deleted by a later test while the buffer remains loaded.
    vim.api.nvim_set_current_buf(vim.api.nvim_create_buf(false, true))
    vim.api.nvim_set_current_dir(original_cwd)
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(configured))
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(listed))
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(launched))
    vim.fn.delete(root, "rf")
    vim.fn.delete(other, "rf")
  end)

  it("keeps CMake actions visible when a shell script is the primary build route", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/build", "p")
    assert.are.equal(0, vim.fn.writefile({ "cmake_minimum_required(VERSION 3.21)", "project(sample C)" }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/sh", "exit 0" }, root .. "/build.sh"))
    assert.are.equal(0, vim.fn.writefile({ "CMAKE_GENERATOR:INTERNAL=Ninja" }, root .. "/build/CMakeCache.txt"))
    local labels = vim.tbl_map(function(item) return item.label end, require("yap.actions").project_items(root))
    assert.is_true(vim.tbl_contains(labels, "CMake · Configure"))
    assert.is_true(vim.tbl_contains(labels, "CMake · List targets"))
    assert.is_true(vim.tbl_contains(labels, "Clean"))
    vim.fn.delete(root, "rf")
  end)

  it("respects disabled task, test, CMake, and debugger features in project actions", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/src", "p")
    vim.fn.mkdir(root .. "/tests/bash", "p")
    vim.fn.mkdir(root .. "/.yap", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    assert.are.equal(0, vim.fn.writefile({ "cmake_minimum_required(VERSION 3.21)", "project(sample C)" }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/sh", "exit 0" }, root .. "/tests/bash/run.sh"))
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/sh", "exit 0" }, root .. "/tests/bash/example.test.sh"))
    assert.are.equal(0, vim.fn.writefile({ '{"version":1,"tasks":{"format":{"command":"clang-format"}}}' }, root .. "/.yap/project.json"))
    local actions = require("yap.actions")
    local old_set, old_command = vim.keymap.set, vim.api.nvim_create_user_command
    local maps = {}
    vim.keymap.set = function(_, lhs) maps[lhs] = true end
    vim.api.nvim_create_user_command = function() end
    actions.setup({ keymaps = true, features = { tests = false, tasks = false, cmake = false, dap = false } })
    vim.keymap.set, vim.api.nvim_create_user_command = old_set, old_command
    local labels = vim.tbl_map(function(item) return item.label end, actions.project_items(root))
    assert.is_false(vim.tbl_contains(labels, "Run tests"))
    assert.is_false(vim.tbl_contains(labels, "Enable tests"))
    assert.is_false(vim.tbl_contains(labels, "Run project tasks"))
    assert.is_false(vim.tbl_contains(labels, "CMake · Configure"))
    assert.is_nil(maps["<leader>pt"])
    assert.is_nil(maps["<leader>pT"])
    assert.is_nil(maps["<leader>pd"])
    actions.setup({ keymaps = false, features = { tests = true, tasks = true, cmake = true, dap = true } })
    vim.fn.delete(root, "rf")
  end)
end)


describe("YAP CMake feature switches", function()
  it("does not register CTest commands or mappings when tests are disabled", function()
    local cmake = require("yap.cmake")
    local old_command, old_set = vim.api.nvim_create_user_command, vim.keymap.set
    local commands, maps = {}, {}
    vim.api.nvim_create_user_command = function(name) commands[name] = true end
    vim.keymap.set = function(_, lhs) maps[lhs] = true end
    cmake.setup({ enabled = true, keymaps = true, tests_enabled = false })
    vim.api.nvim_create_user_command, vim.keymap.set = old_command, old_set
    assert.is_true(commands.YapCMakeConfigure)
    assert.is_true(commands.YapCMakeBuild)
    assert.is_nil(commands.YapCMakeTest)
    assert.is_nil(maps["<leader>mt"])
    assert.is_nil(maps["<leader>mb"])
  end)
end)


describe("YAP explicit CMake test command", function()
  it("runs CTest directly instead of the project's preferred test system", function()
    local ctest = require("yap.test_systems.ctest")
    local old_detect, old_run = ctest.detect, ctest.run
    local called
    ctest.detect = function() return true end
    ctest.run = function(root) called = root end
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local old_root = require("yap.projects").get_root
    require("yap.projects").get_root = function() return root end
    require("yap.cmake").test()
    require("yap.projects").get_root = old_root
    ctest.detect, ctest.run = old_detect, old_run
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(called))
    vim.fn.delete(root, "rf")
  end)
end)


describe("YAP C helper regressions", function()
  it("preserves r and n characters in include names", function()
    local c = require("yap.c")
    c.setup({ keymaps = false })
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "int main(void) {", "}" })
    local old_input = vim.ui.input
    vim.ui.input = function(_, callback) callback("string.h") end
    vim.cmd("YapInsertInclude")
    vim.ui.input = old_input
    assert.are.equal("#include <string.h>", vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1])
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it("places struct initializers after the full declaration, not the cursor line", function()
    local field_list = {
      type = function() return "field_declaration_list" end,
      iter_children = function() return function() end end,
    }
    local declaration = {
      type = function() return "declaration" end,
      end_ = function() return 4, 0 end,
    }
    local node = {
      type = function() return "struct_specifier" end,
      parent = function() return declaration end,
      iter_children = function()
        local yielded = false
        return function()
          if yielded then return nil end
          yielded = true
          return field_list
        end
      end,
      end_ = function() return 3, 0 end,
    }
    local old_get_node, old_get_text = vim.treesitter.get_node, vim.treesitter.get_node_text
    local old_input, old_ast = vim.ui.input, package.loaded["yap.c_ast"]
    local input_count = 0
    vim.treesitter.get_node = function() return node end
    vim.treesitter.get_node_text = function() return "struct Widget" end
    vim.ui.input = function(_, callback)
      input_count = input_count + 1
      callback(input_count == 1 and "struct Widget" or "widget")
    end
    package.loaded["yap.c_ast"] = { struct_fields = function() return { "count" } end }
    require("yap.c_extra").setup({ keymaps = false })
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "c"
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "struct Widget {", "  int count;", "}", ";" })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.cmd("CStructInit")
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.are.equal(";", lines[4])
    assert.are.equal("struct Widget widget = {", lines[5])
    assert.are.equal("\t.count = {0},", lines[6])
    vim.treesitter.get_node, vim.treesitter.get_node_text = old_get_node, old_get_text
    vim.ui.input, package.loaded["yap.c_ast"] = old_input, old_ast
    vim.api.nvim_buf_delete(buf, { force = true })
  end)


  it("does not scatter C helper mappings across buffers", function()
    local old_module = package.loaded["yap.c_extra"]
    package.loaded["yap.c_extra"] = nil
    local old_command, old_augroup, old_autocmd, old_set = vim.api.nvim_create_user_command,
      vim.api.nvim_create_augroup, vim.api.nvim_create_autocmd, vim.keymap.set
    local map_count, autocmd_count, commands = 0, 0, {}
    vim.api.nvim_create_user_command = function(name) commands[name] = true end
    vim.api.nvim_create_augroup = function() return 1 end
    vim.api.nvim_create_autocmd = function() autocmd_count = autocmd_count + 1 end
    vim.keymap.set = function() map_count = map_count + 1 end
    require("yap.c_extra").setup({ keymaps = true })
    assert.are.equal(0, map_count)
    assert.are.equal(0, autocmd_count)
    assert.is_true(commands.CNewModule)
    assert.is_true(commands.CExtractDefinition)
    assert.is_true(commands.CStructInit)
    assert.is_true(commands.CFormat)
    vim.api.nvim_create_user_command, vim.api.nvim_create_augroup = old_command, old_augroup
    vim.api.nvim_create_autocmd, vim.keymap.set = old_autocmd, old_set
    package.loaded["yap.c_extra"] = old_module
  end)

  it("extracts declarations from include/ into the matching src/ file", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/.git", "p")
    vim.fn.mkdir(root .. "/include", "p")
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int widget_run(void);" }, root .. "/include/widget.h"))
    assert.are.equal(0, vim.fn.writefile({
      '#include "widget.h"', "", "void app(void) {", "  widget_run();", "}",
    }, root .. "/src/widget.c"))
    local child = {
      type = function() return "function_declarator" end,
      iter_children = function() return function() end end,
    }
    local declaration = {
      type = function() return "declaration" end,
      parent = function() return nil end,
      iter_children = function() return function() return child end end,
    }
    local old_get_node, old_get_text = vim.treesitter.get_node, vim.treesitter.get_node_text
    local old_ast = package.loaded["yap.c_ast"]
    local change_plan = require("yap.change_plan")
    local old_preview, captured = change_plan.preview, nil
    vim.treesitter.get_node = function() return declaration end
    vim.treesitter.get_node_text = function() return "int widget_run(void);" end
    package.loaded["yap.c_ast"] = { declarator_name = function() return "widget_run" end }
    change_plan.preview = function(plan) captured = plan end
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, root .. "/include/widget.h")
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = "c"
    require("yap.c_extra").setup({ keymaps = false })
    vim.cmd("CExtractDefinition")
    assert.is_table(captured)
    assert.are.equal("src/widget.c", captured.changes[1].path)
    assert.is_truthy(captured.changes[1].content:find('#include "widget.h"', 1, true))
    assert.is_truthy(captured.changes[1].content:find("#include <stdlib.h>", 1, true))
    assert.is_truthy(captured.changes[1].content:find("abort();", 1, true))
    assert.is_true(change_plan.apply(captured))
    local compiler = vim.fn.exepath("clang")
    if compiler == "" then compiler = vim.fn.exepath("gcc") end
    if compiler == "" then compiler = vim.fn.exepath("cc") end
    if compiler ~= "" then
      local result = vim.system({
        compiler, "-std=c11", "-I", root .. "/include", "-c", root .. "/src/widget.c", "-o", root .. "/widget.o",
      }, { text = true }):wait()
      assert.are.equal(0, result.code, (result.stdout or "") .. (result.stderr or ""))
    end
    captured = nil
    vim.cmd("CExtractDefinition")
    assert.is_nil(captured, "an existing function definition must not be duplicated")
    vim.treesitter.get_node, vim.treesitter.get_node_text = old_get_node, old_get_text
    package.loaded["yap.c_ast"] = old_ast
    change_plan.preview = old_preview
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(root, "rf")
  end)
end)


describe("YAP project root detection", function()
  it("recognizes a project with only YAP metadata", function()
    local root = vim.fn.tempname()
    local metadata = vim.fs.joinpath(root, ".yap", "project.json")
    vim.fn.mkdir(vim.fs.dirname(metadata), "p")
    assert.are.equal(0, vim.fn.writefile({ '{"version":1,"name":"metadata-only"}' }, metadata))
    local nested = vim.fs.joinpath(root, "src", "nested")
    vim.fn.mkdir(nested, "p")
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(require("yap.projects").get_root(nested)))
    vim.fn.delete(root, "rf")
  end)
  it("ignores a bare .yap directory when resolving a Git project", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/.git", "p")
    vim.fn.mkdir(root .. "/.yap", "p")
    local file = root .. "/.yap/settings.json"
    assert.are.equal(0, vim.fn.writefile({ "{}" }, file))
    local resolved = require("yap.projects").get_root(file)
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(resolved))
    vim.fn.delete(root, "rf")
  end)

  it("prefers a manually registered folder inside a larger Git project", function()
    local outer = vim.fn.tempname()
    local root = outer .. "/workspace"
    vim.fn.mkdir(outer .. "/.git", "p")
    vim.fn.mkdir(root .. "/src", "p")
    local registry = require("yap.project_registry")
    local ok = registry.add(root)
    assert.is_true(ok)
    local resolved = require("yap.projects").get_root(root .. "/src/main.c")
    local expected = vim.uv.fs_realpath(root) or root
    assert.are.equal(vim.fs.normalize(expected), vim.fs.normalize(resolved))
    registry.remove(root)
    vim.fn.delete(outer, "rf")
    registry.prune()
  end)

  it("uses the current file's project before an unrelated working directory", function()
    local root, other = vim.fn.tempname(), vim.fn.tempname()
    vim.fn.mkdir(root .. "/.git", "p")
    vim.fn.mkdir(root .. "/src", "p")
    vim.fn.mkdir(other, "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    local original_buf, original_cwd = vim.api.nvim_get_current_buf(), vim.fn.getcwd()
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, root .. "/src/main.c")
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_set_current_dir(other)
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(require("yap.projects").get_root()))
    vim.api.nvim_set_current_buf(original_buf)
    vim.api.nvim_set_current_dir(original_cwd)
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(root, "rf")
    vim.fn.delete(other, "rf")
  end)
end)

describe("YAP build-system detection", function()
  it("distinguishes ordinary folders from buildable projects", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.is_nil(require("yap.projects").detect_build_system(root))
    assert.are.equal(0, vim.fn.writefile({ "all:" }, root .. "/Makefile"))
    assert.are.equal("make", require("yap.projects").detect_build_system(root))
    vim.fn.delete(root, "rf")
  end)

  it("recognizes Meson roots from nested directories", function()
    local root = vim.fn.tempname()
    local nested = root .. "/src/nested"
    vim.fn.mkdir(nested, "p")
    assert.are.equal(0, vim.fn.writefile({ "project('sample', 'c')" }, root .. "/meson.build"))
    assert.are.equal(vim.fs.normalize(root), vim.fs.normalize(require("yap.projects").get_root(nested)))
    vim.fn.delete(root, "rf")
  end)

  it("respects an explicit project build-system preference", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.are.equal(0, vim.fn.writefile({ "cmake_minimum_required(VERSION 3.21)" }, root .. "/CMakeLists.txt"))
    assert.are.equal(1, vim.fn.mkdir(root .. "/.yap", "p"))
    assert.are.equal(0, vim.fn.writefile({ '{"version":1,"build_system":"make"}' }, root .. "/.yap/project.json"))
    assert.is_nil(require("yap.projects").detect_build_system(root))
    vim.fn.delete(root, "rf")
  end)
end)

describe("YAP project registry management", function()
  local registry
  before_each(function()
    package.loaded["yap.project_registry"] = nil
    registry = require("yap.project_registry")
  end)

  it("adds arbitrary directories and clears their ignored state", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.is_true(registry.remove(root))
    assert.is_true(registry.is_ignored(root))
    local ok, registered = registry.add(root)
    assert.is_true(ok)
    local expected = vim.fs.normalize(vim.uv.fs_realpath(root) or root)
    if vim.fn.has("win32") == 1 then expected = expected:lower() end
    assert.are.equal(expected, registered)
    assert.is_truthy(registry.get(root))
    assert.is_false(registry.is_ignored(root))
    vim.fn.delete(root, "rf")
    registry.prune()
  end)


  it("stores symlink aliases as one canonical project entry", function()
    if vim.fn.has("win32") == 1 then return end
    local root, alias = vim.fn.tempname(), vim.fn.tempname() .. "-alias"
    vim.fn.mkdir(root, "p")
    local linked, err = vim.uv.fs_symlink(root, alias)
    if not linked then
      vim.fn.delete(root, "rf")
      pending("could not create a directory symlink: " .. tostring(err))
      return
    end
    assert.is_true(registry.add(root))
    assert.is_true(registry.add(alias))
    assert.are.equal(vim.fs.normalize(root), registry.get(alias).root)
    vim.fn.delete(alias)
    vim.fn.delete(root, "rf")
    registry.prune()
  end)

  it("rejects missing directories when adding a project", function()
    local ok, err = registry.add(vim.fn.tempname() .. "/missing")
    assert.is_false(ok)
    assert.is_truthy(err)
  end)

  it("forgets a project without deleting its directory and can restore it", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.is_true(registry.touch(root))
    assert.is_truthy(registry.get(root))
    assert.is_true(registry.remove(root))
    assert.is_nil(registry.get(root))
    assert.is_true(registry.is_ignored(root))
    assert.are.equal(1, vim.fn.isdirectory(root))
    assert.is_true(registry.touch(root))
    assert.is_false(registry.is_ignored(root))
    vim.fn.delete(root, "rf")
    registry.prune()
  end)
end)


describe("YAP shared project discovery and actions", function()
  local root, projects_dir
  before_each(function()
    root = vim.fn.tempname()
    projects_dir = vim.fs.joinpath(root, "projects")
    vim.fn.mkdir(projects_dir .. "/.hidden-project", "p")
    vim.fn.mkdir(projects_dir .. "/ordinary-folder", "p")
    assert.are.equal(0, vim.fn.writefile({ "all:" }, projects_dir .. "/.hidden-project/Makefile"))
  end)

  after_each(function()
    vim.fn.delete(root, "rf")
  end)

  it("discovers hidden project directories without registering ordinary folders", function()
    local found = require("yap.project_discovery").list(projects_dir)
    local function normalize(path)
      path = vim.fs.normalize(path)
      return vim.fn.has("win32") == 1 and path:lower() or path
    end
    local paths = vim.tbl_map(function(item) return normalize(item.root) end, found)
    assert.is_truthy(vim.tbl_contains(paths, normalize(projects_dir .. "/.hidden-project")))
    assert.is_false(vim.tbl_contains(paths, normalize(projects_dir .. "/ordinary-folder")))
  end)

  it("shows build actions only for projects with a detected build system", function()
    local plain = vim.fs.joinpath(projects_dir, "ordinary-folder")
    local items = require("yap.actions").project_items(plain)
    local labels = vim.tbl_map(function(item) return item.label end, items)
    assert.is_false(vim.tbl_contains(labels, "Build"))
    assert.is_false(vim.tbl_contains(labels, "Build and run"))
    assert.is_true(vim.tbl_contains(labels, "Open project directory"))
    assert.is_true(vim.tbl_contains(labels, "Inspect project"))
  end)
end)


describe("YAP cleanup confirmation", function()
  it("requires confirmation for clean and rebuild actions", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/sh", "exit 0" }, root .. "/clean.sh"))
    local projects = require("yap.projects")
    local actions = require("yap.actions")
    local old_select, old_clean, old_rebuild = vim.ui.select, projects.clean, projects.rebuild
    local cleaned, rebuilt, prompt
    projects.clean = function(path) cleaned = path end
    projects.rebuild = function(path) rebuilt = path end
    vim.ui.select = function(items, opts, callback)
      prompt = opts.prompt
      callback(items[1])
    end
    actions.clean(root)
    assert.is_nil(cleaned)
    assert.is_truthy(prompt:find("may delete generated files", 1, true))
    vim.ui.select = function(items, opts, callback)
      prompt = opts.prompt
      callback(items[2])
    end
    actions.rebuild(root)
    local normalized_root = vim.fs.normalize(root):gsub("[/\\\\]+$", "")
    local normalized_rebuilt = vim.fs.normalize(rebuilt):gsub("[/\\\\]+$", "")
    assert.are.equal(normalized_root, normalized_rebuilt)
    assert.is_truthy(prompt:find("clean and rebuild", 1, true))
    vim.ui.select, projects.clean, projects.rebuild = old_select, old_clean, old_rebuild
    vim.fn.delete(root, "rf")
  end)
end)

describe("YAP GitHub clone URL parsing", function()
  local git
  before_each(function()
    package.loaded["yap.git"] = nil
    git = require("yap.git")
  end)

  it("accepts owner/repo shorthand and canonical HTTPS and SSH URLs", function()
    local url, name = git.parse_github_url("neovim/neovim")
    assert.are.equal("https://github.com/neovim/neovim.git", url)
    assert.are.equal("neovim", name)
    url, name = git.parse_github_url("https://github.com/neovim/neovim.git")
    assert.are.equal("https://github.com/neovim/neovim.git", url)
    assert.are.equal("neovim", name)
    url, name = git.parse_github_url("git@github.com:neovim/neovim.git")
    assert.are.equal("git@github.com:neovim/neovim.git", url)
    assert.are.equal("neovim", name)
  end)

  it("rejects non-GitHub URLs and nested repository paths", function()
    assert.is_nil(git.parse_github_url("https://example.com/a/b"))
    assert.is_nil(git.parse_github_url("https://github.com/a/b/tree/main"))
  end)
end)


describe("YAP project inspection and safe test plans", function()
  local root
  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
  end)
  after_each(function() vim.fn.delete(root, "rf") end)

  it("detects Bash projects and available tools without requiring a build system", function()
    vim.fn.mkdir(root .. "/scripts", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/usr/bin/env bash", "echo hello" }, root .. "/scripts/hello.sh"))
    local info = require("yap.project_inspection").inspect(root)
    assert.is_true(require("yap.project_inspection").has_language(info, "Bash"))
    assert.is_nil(info.build_system)
    assert.is_table(info.tools)
  end)

  it("offers Bash-native choices and an explicit CMake migration", function()
    vim.fn.mkdir(root .. "/scripts", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/usr/bin/env bash", "echo hello" }, root .. "/scripts/hello.sh"))
    local info = require("yap.project_inspection").inspect(root)
    local choices = require("yap.test_systems.enable").choices(info.build_system, info)
    local systems = vim.tbl_map(function(item) return item.system end, choices)
    assert.is_truthy(vim.tbl_contains(systems, "bash"))
    assert.is_truthy(vim.tbl_contains(systems, "ctest-bash"))
    assert.is_truthy(vim.tbl_contains(systems, "bats"))
  end)

  it("creates a reviewable Bash test plan without changing the project", function()
    vim.fn.mkdir(root .. "/scripts", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/usr/bin/env bash", "echo hello" }, root .. "/scripts/hello.sh"))
    local plan = assert(require("yap.test_systems.enable").plan(root, "bash"))
    assert.is_true(require("yap.change_plan").validate(plan))
    assert.are.equal(0, vim.fn.filereadable(root .. "/tests/bash/run.sh"))
    assert.is_true(require("yap.change_plan").apply(plan))
    assert.are.equal(1, vim.fn.filereadable(root .. "/tests/bash/run.sh"))
    assert.are.equal(1, vim.fn.filereadable(root .. "/tests/bash/example.test.sh"))
    if vim.fn.exepath("bash") ~= "" then
      local result = vim.system({ vim.fn.exepath("bash"), "tests/bash/run.sh" }, { cwd = root, text = true }):wait()
      assert.are.equal(0, result.code, (result.stdout or "") .. (result.stderr or ""))
    end
  end)

  it("refuses to overwrite existing test files before applying any changes", function()
    vim.fn.mkdir(root .. "/tests/bash", "p")
    assert.are.equal(0, vim.fn.writefile({ "keep me" }, root .. "/tests/bash/run.sh"))
    local plan = assert(require("yap.test_systems.enable").plan(root, "bash"))
    local ok, err = require("yap.change_plan").validate(plan)
    assert.is_false(ok)
    assert.is_truthy(err:find("Refusing to overwrite", 1, true))
    assert.are.same({ "keep me" }, vim.fn.readfile(root .. "/tests/bash/run.sh"))
  end)

  it("offers native Make and Meson integration when those build files exist", function()
    vim.fn.mkdir(root .. "/scripts", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/usr/bin/env bash", "echo hello" }, root .. "/scripts/hello.sh"))
    assert.are.equal(0, vim.fn.writefile({ "all:" }, root .. "/Makefile"))
    assert.are.equal(0, vim.fn.writefile({ "project('existing', 'c')" }, root .. "/meson.build"))
    local info = require("yap.project_inspection").inspect(root)
    local systems = vim.tbl_map(function(item) return item.system end,
      require("yap.test_systems.enable").choices(info.build_system, info))
    assert.is_truthy(vim.tbl_contains(systems, "make-bash"))
    assert.is_truthy(vim.tbl_contains(systems, "meson-bash"))
  end)

  it("integrates Bash tests into an existing Makefile without replacing targets", function()
    vim.fn.mkdir(root .. "/scripts", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/usr/bin/env bash", "echo hello" }, root .. "/scripts/hello.sh"))
    assert.are.equal(0, vim.fn.writefile({ "all:", "\t@echo build", "test:", "\t@echo existing test" }, root .. "/Makefile"))
    local plan = assert(require("yap.test_systems.enable").plan(root, "make-bash"))
    local makefile
    local change_paths = {}
    for _, change in ipairs(plan.changes) do
      change_paths[#change_paths + 1] = tostring(change.path)
      if change.content and change.content:find("check:", 1, true) then makefile = change.content end
    end
    assert.is_truthy(makefile, vim.inspect(change_paths))
    local target = makefile:match("([%w_.%-]+):\n\tbash tests/bash/run%.sh")
    assert.is_truthy(target, makefile)
    assert.are_not.equal("test", target)
    assert.is_truthy(makefile:find("test:\n\t@echo existing test", 1, true))
    assert.is_true(require("yap.change_plan").apply(plan))
    if vim.fn.exepath("make") ~= "" and vim.fn.exepath("bash") ~= "" then
      local run = vim.system({ vim.fn.exepath("make"), "-C", root, target }, { cwd = root, text = true }):wait()
      assert.are.equal(0, run.code, run.stdout .. "\\n" .. run.stderr)
    end
  end)

  it("registers a Bash suite in a minimal CMake migration plan", function()
    vim.fn.mkdir(root .. "/scripts", "p")
    assert.are.equal(0, vim.fn.writefile({ "echo hello" }, root .. "/scripts/hello.sh"))
    local plan = assert(require("yap.test_systems.enable").plan(root, "ctest-bash"))
    local cmake
    for _, change in ipairs(plan.changes) do if change.path == "CMakeLists.txt" then cmake = change.content end end
    assert.is_truthy(cmake)
    assert.is_truthy(cmake:find("project(yap_bash_tests NONE)", 1, true))
    assert.is_truthy(cmake:find("add_test(NAME yap_bash_example", 1, true))
    if vim.fn.exepath("cmake") ~= "" and vim.fn.exepath("ctest") ~= "" and vim.fn.exepath("bash") ~= "" then
      assert.is_true(require("yap.change_plan").apply(plan))
      local configure = vim.system({ vim.fn.exepath("cmake"), "-S", root, "-B", root .. "/build" }, { cwd = root, text = true }):wait()
      assert.are.equal(0, configure.code, configure.stdout .. "\\n" .. configure.stderr)
      local ctest_args = { vim.fn.exepath("ctest"), "--test-dir", root .. "/build", "--output-on-failure" }
      if vim.fn.has("win32") == 1 then vim.list_extend(ctest_args, { "-C", "Debug" }) end
      local run = vim.system(ctest_args, { cwd = root, text = true }):wait()
      assert.are.equal(0, run.code, run.stdout .. "\\n" .. run.stderr)
    end
  end)
end)


describe("YAP project inspection and change-plan safety", function()
  local root
  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
  end)
  after_each(function() vim.fn.delete(root, "rf") end)

  it("offers native Meson and Make Bash integrations when those build files exist", function()
    vim.fn.mkdir(root .. "/scripts", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/usr/bin/env bash", "echo hello" }, root .. "/scripts/hello.sh"))
    assert.are.equal(0, vim.fn.writefile({ "all:" }, root .. "/Makefile"))
    assert.are.equal(0, vim.fn.writefile({ "project('existing', 'c')" }, root .. "/meson.build"))
    local info = require("yap.project_inspection").inspect(root)
    local systems = vim.tbl_map(function(item) return item.system end,
      require("yap.test_systems.enable").choices(info.build_system, info))
    assert.is_truthy(vim.tbl_contains(systems, "make-bash"))
    assert.is_truthy(vim.tbl_contains(systems, "meson-bash"))
  end)

  it("does not offer a C runner for projects with no recognized source language", function()
    local info = require("yap.project_inspection").inspect(root)
    assert.are.same({}, require("yap.test_systems.enable").choices(info.build_system, info))
  end)

  it("rejects a build-file edit if the file changes after preview preparation", function()
    vim.fn.mkdir(root .. "/scripts", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/usr/bin/env bash", "echo hello" }, root .. "/scripts/hello.sh"))
    assert.are.equal(0, vim.fn.writefile({ "project(existing NONE)" }, root .. "/CMakeLists.txt"))
    local plan = assert(require("yap.test_systems.enable").plan(root, "ctest-bash"))
    assert.are.equal(0, vim.fn.writefile({ "project(changed NONE)" }, root .. "/CMakeLists.txt"))
    local ok, err = require("yap.change_plan").validate(plan)
    assert.is_false(ok)
    assert.is_truthy(err:find("changed after the preview", 1, true))
    assert.are.same({ "project(changed NONE)" }, vim.fn.readfile(root .. "/CMakeLists.txt"))
  end)

  it("refuses to add a Make integration when every supported test target already exists", function()
    vim.fn.mkdir(root .. "/scripts", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/usr/bin/env bash", "echo hello" }, root .. "/scripts/hello.sh"))
    assert.are.equal(0, vim.fn.writefile({
      "test:", "\t@echo existing", "check:", "\t@echo existing", "yap-test:", "\t@echo existing",
    }, root .. "/Makefile"))
    local plan, err = require("yap.test_systems.enable").plan(root, "make-bash")
    assert.is_nil(plan)
    assert.is_truthy(err:find("will not overwrite", 1, true))
    assert.are.same({ "test:", "\t@echo existing", "check:", "\t@echo existing", "yap-test:", "\t@echo existing" },
      vim.fn.readfile(root .. "/Makefile"))
  end)
end)


describe("YAP C test-system choices", function()
  it("offers every detected native build integration for C projects", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    assert.are.equal(0, vim.fn.writefile({ "project(sample C)" }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({ "all:" }, root .. "/Makefile"))
    local info = require("yap.project_inspection").inspect(root)
    local systems = vim.tbl_map(function(item) return item.system end,
      require("yap.test_systems.enable").choices(info.build_system, info))
    assert.is_truthy(vim.tbl_contains(systems, "cmake"))
    assert.is_truthy(vim.tbl_contains(systems, "make"))
    assert.is_truthy(vim.tbl_contains(systems, "script"))
    vim.fn.delete(root, "rf")
  end)

  it("registers existing C test directories without generating a sample suite", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/src", "p")
    vim.fn.mkdir(root .. "/tests/terminal", "p")
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)",
      "add_library(sample_core STATIC src/sample.c)",
    }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({
      "int sample_value(void)", "{", "  return 1;", "}",
    }, root .. "/src/sample.c"))
    assert.are.equal(0, vim.fn.writefile({
      "int sample_value(void);", "int main(void)", "{", "  return sample_value() == 1 ? 0 : 1;", "}",
    }, root .. "/tests/terminal/test_main.c"))

    local plan = assert(require("yap.test_systems.enable").plan(root, "cmake"))
    local has_sample, cmake_change = false, nil
    for _, change in ipairs(plan.changes) do
      if change.path == "tests/yap_example/test_main.c" then has_sample = true end
      if change.path == "CMakeLists.txt" then cmake_change = change.content end
    end
    assert.is_false(has_sample)
    assert.is_truthy(cmake_change)
    assert.is_truthy(cmake_change:find("YAP_TEST_SUITE_DIRS", 1, true))
    assert.is_true(require("yap.change_plan").apply(plan))
    assert.is_true(vim.tbl_contains(require("yap.test_systems").available(root), "ctest"))

    local cmake, ctest = vim.fn.exepath("cmake"), vim.fn.exepath("ctest")
    local compiler = vim.fn.exepath("clang") ~= "" or vim.fn.exepath("gcc") ~= "" or vim.fn.exepath("cc") ~= ""
    if cmake ~= "" and ctest ~= "" and compiler then
      local configure = vim.system({ cmake, "-S", root, "-B", root .. "/build" }, {
        cwd = root, text = true,
      }):wait()
      assert.are.equal(0, configure.code, (configure.stdout or "") .. (configure.stderr or ""))
      local build = vim.system({ cmake, "--build", root .. "/build" }, {
        cwd = root, text = true,
      }):wait()
      assert.are.equal(0, build.code, (build.stdout or "") .. (build.stderr or ""))
      local args = { ctest, "--test-dir", root .. "/build", "--output-on-failure" }
      if vim.fn.has("win32") == 1 then vim.list_extend(args, { "-C", "Debug" }) end
      local run = vim.system(args, { cwd = root, text = true }):wait()
      assert.are.equal(0, run.code, (run.stdout or "") .. (run.stderr or ""))
      assert.is_truthy((run.stdout or ""):find("100% tests passed", 1, true))
    end
    vim.fn.delete(root .. "/tests/terminal/test_main.c")
    assert.is_false(vim.tbl_contains(require("yap.test_systems").available(root), "ctest"))
    vim.fn.delete(root, "rf")
  end)

  it("migrates the old recursive YAP CMake test target into independent suites", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/src", "p")
    vim.fn.mkdir(root .. "/tests/terminal", "p")
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)",
      "add_library(sample_core STATIC src/sample.c)", "add_subdirectory(tests)",
    }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({
      "int sample_value(void)", "{", "  return 1;", "}",
    }, root .. "/src/sample.c"))
    assert.are.equal(0, vim.fn.writefile({
      "file(GLOB_RECURSE YAP_TEST_SOURCES CONFIGURE_DEPENDS \"${CMAKE_CURRENT_SOURCE_DIR}/*.c\")",
      "if(YAP_TEST_SOURCES)", "  add_executable(sample_tests ${YAP_TEST_SOURCES})",
      "  target_link_libraries(sample_tests PRIVATE sample_core)",
      "  add_test(NAME sample_tests COMMAND sample_tests)", "endif()",
    }, root .. "/tests/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({
      "int sample_value(void);", "int main(void)", "{", "  return sample_value() == 1 ? 0 : 1;", "}",
    }, root .. "/tests/terminal/test_main.c"))

    local plan = assert(require("yap.test_systems.enable").plan(root, "cmake"))
    local replacements = {}
    for _, change in ipairs(plan.changes) do replacements[change.path] = change.content end
    assert.is_truthy(replacements["tests/CMakeLists.txt"])
    assert.is_truthy(replacements["CMakeLists.txt"])
    assert.is_truthy(replacements["tests/CMakeLists.txt"]:find("YAP_TEST_SUITE_DIRS", 1, true))
    assert.is_nil(replacements["tests/CMakeLists.txt"]:find("GLOB_RECURSE YAP_TEST_SOURCES", 1, true))
    assert.is_truthy(replacements["CMakeLists.txt"]:find("include(CTest)", 1, true))
    assert.is_true(require("yap.change_plan").apply(plan))
    assert.is_true(vim.tbl_contains(require("yap.test_systems").available(root), "ctest"))

    local cmake, ctest = vim.fn.exepath("cmake"), vim.fn.exepath("ctest")
    local compiler = vim.fn.exepath("clang") ~= "" or vim.fn.exepath("gcc") ~= "" or vim.fn.exepath("cc") ~= ""
    if cmake ~= "" and ctest ~= "" and compiler then
      local configure = vim.system({ cmake, "-S", root, "-B", root .. "/build" }, {
        cwd = root, text = true,
      }):wait()
      assert.are.equal(0, configure.code, (configure.stdout or "") .. (configure.stderr or ""))
      local build = vim.system({ cmake, "--build", root .. "/build" }, {
        cwd = root, text = true,
      }):wait()
      assert.are.equal(0, build.code, (build.stdout or "") .. (build.stderr or ""))
      local args = { ctest, "--test-dir", root .. "/build", "--output-on-failure" }
      if vim.fn.has("win32") == 1 then vim.list_extend(args, { "-C", "Debug" }) end
      local run = vim.system(args, { cwd = root, text = true }):wait()
      assert.are.equal(0, run.code, (run.stdout or "") .. (run.stderr or ""))
      assert.is_truthy((run.stdout or ""):find("100% tests passed", 1, true))
    end
    vim.fn.delete(root, "rf")
  end)

  it("does not offer the C runner to a C++-only project", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(root .. "/src", "p")
    assert.are.equal(0, vim.fn.writefile({ "int main() { return 0; }" }, root .. "/src/main.cpp"))
    vim.fn.mkdir(root .. "/include", "p")
    assert.are.equal(0, vim.fn.writefile({ "struct Widget;" }, root .. "/include/widget.h"))
    local info = require("yap.project_inspection").inspect(root)
    assert.is_false(info.has_c_sources)
    assert.is_true(vim.tbl_contains(info.languages, "C++"))
    assert.is_false(vim.tbl_contains(info.languages, "C"))
    assert.are.same({}, require("yap.test_systems.enable").choices(info.build_system, info))
    local labels = vim.tbl_map(function(item) return item.label end, require("yap.actions").project_items(root))
    assert.is_false(vim.tbl_contains(labels, "Enable tests"))
    vim.fn.delete(root, "rf")
  end)
end)



describe("YAP additional test suites", function()
  it("keeps test setup available when another test system already exists", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/scripts", "p")
    vim.fn.mkdir(root .. "/tests", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/usr/bin/env bash", "echo hello" }, root .. "/scripts/hello.sh"))
    assert.are.equal(0, vim.fn.writefile({ '@test "existing" { true; }' }, root .. "/tests/existing.bats"))
    local labels = vim.tbl_map(function(item) return item.label end, require("yap.actions").project_items(root))
    assert.is_true(vim.tbl_contains(labels, "Run tests"))
    assert.is_true(vim.tbl_contains(labels, "Add another test suite"))
    local info = require("yap.project_inspection").inspect(root)
    local choices = require("yap.test_systems.enable").choices(info.build_system, info)
    assert.is_truthy(vim.tbl_contains(vim.tbl_map(function(item) return item.system end, choices), "bash"))
    vim.fn.delete(root, "rf")
  end)
end)


describe("YAP CTest lifecycle", function()
  local root
  before_each(function()
    root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/src", "p")
    vim.fn.mkdir(root .. "/tests", "p")
  end)
  after_each(function() vim.fn.delete(root, "rf") end)

  it("recognizes live user tests in projects generated by the previous CMake template", function()
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)",
      "project(medit C)",
      "include(CTest)",
      "if(BUILD_TESTING)",
      "  file(GLOB_RECURSE PROJECT_TEST_SOURCES CONFIGURE_DEPENDS tests/*.c)",
      "  if(PROJECT_TEST_SOURCES)",
      "    add_test(NAME medit_tests COMMAND medit_tests)",
      "  endif()",
      "endif()",
    }, root .. "/CMakeLists.txt"))
    vim.fn.mkdir(root .. "/tests/unit", "p")
    assert.are.equal(0, vim.fn.writefile({
      "int main(void)", "{", "  return 0;", "}",
    }, root .. "/tests/unit/test_medit.c"))
    assert.is_true(vim.tbl_contains(require("yap.test_systems").available(root), "ctest"))

    vim.fn.delete(root .. "/tests/unit/test_medit.c")
    assert.is_false(vim.tbl_contains(require("yap.test_systems").available(root), "ctest"))
  end)

  it("discovers and runs a user-owned nested CTest suite after replacing the generated example", function()
    local files = require("yap.c_project").render("sample", "cmake", "application", "ctest")
    for path, content in pairs(files) do
      local absolute = vim.fs.joinpath(root, path)
      vim.fn.mkdir(vim.fs.dirname(absolute), "p")
      assert.are.equal(0, vim.fn.writefile(vim.split(content, "\n", { trimempty = true }), absolute))
    end

    -- Replace YAP's example runner with a user-owned runner and nested helper.
    vim.fn.delete(root .. "/tests/yap_example/test_main.c")
    vim.fn.delete(root .. "/tests/yap_example/nested/extra_test.c")
    vim.fn.mkdir(root .. "/tests/unit", "p")
    vim.fn.mkdir(root .. "/tests/support", "p")
    assert.are.equal(0, vim.fn.writefile({
      '#include "sample.h"', "#include <assert.h>", "",
      "int user_helper_test(void);", "",
      "int main(void)", "{",
      "  assert(sample_run() == 0);",
      "  assert(user_helper_test() == 1);",
      "  return 0;",
      "}",
    }, root .. "/tests/unit/test_main.c"))
    assert.are.equal(0, vim.fn.writefile({
      "int user_helper_test(void)", "{", "  return 1;", "}",
    }, root .. "/tests/support/helper_test.c"))

    local available = require("yap.test_systems").available(root)
    assert.is_true(vim.tbl_contains(available, "ctest"))

    local cmake, ctest = vim.fn.exepath("cmake"), vim.fn.exepath("ctest")
    local compiler = vim.fn.exepath("clang") ~= "" or vim.fn.exepath("gcc") ~= "" or vim.fn.exepath("cc") ~= ""
    if cmake == "" or ctest == "" or not compiler then return end

    -- YAP's run action always configures before building. This is important
    -- for multi-config generators such as Visual Studio as well as Ninja.
    local configure = vim.system({ cmake, "-S", root, "-B", root .. "/build" }, {
      cwd = root, text = true,
    }):wait()
    assert.are.equal(0, configure.code, (configure.stdout or "") .. (configure.stderr or ""))

    local build = vim.system({ cmake, "--build", root .. "/build" }, {
      cwd = root, text = true,
    }):wait()
    assert.are.equal(0, build.code, (build.stdout or "") .. (build.stderr or ""))

    local run_args = { ctest, "--test-dir", root .. "/build", "--output-on-failure" }
    if vim.fn.has("win32") == 1 then vim.list_extend(run_args, { "-C", "Debug" }) end
    local run = vim.system(run_args, { cwd = root, text = true }):wait()
    assert.are.equal(0, run.code, (run.stdout or "") .. (run.stderr or ""))
    assert.is_truthy((run.stdout or ""):find("100% tests passed", 1, true))

    -- Reconfigure after deleting the final user test. CTest must no longer
    -- report the old registration or a stale test executable.
    vim.fn.delete(root .. "/tests/unit", "rf")
    vim.fn.delete(root .. "/tests/support", "rf")
    local reconfigure = vim.system({ cmake, "-S", root, "-B", root .. "/build" }, {
      cwd = root, text = true,
    }):wait()
    assert.are.equal(0, reconfigure.code, (reconfigure.stdout or "") .. (reconfigure.stderr or ""))
    assert.is_false(vim.tbl_contains(require("yap.test_systems").available(root), "ctest"))
    local listing_args = { ctest, "--test-dir", root .. "/build", "--show-only=json-v1" }
    if vim.fn.has("win32") == 1 then vim.list_extend(listing_args, { "-C", "Debug" }) end
    local listing = vim.system(listing_args, {
      cwd = root, text = true,
    }):wait()
    assert.are.equal(0, listing.code, (listing.stdout or "") .. (listing.stderr or ""))
    assert.are.equal(0, #vim.json.decode(listing.stdout).tests)
  end)

  it("builds generated and user C test directories as separate CTest suites", function()
    local files = require("yap.c_project").render("sample", "cmake", "application", "ctest")
    for path, content in pairs(files) do
      local absolute = vim.fs.joinpath(root, path)
      vim.fn.mkdir(vim.fs.dirname(absolute), "p")
      assert.are.equal(0, vim.fn.writefile(vim.split(content, "\n", { trimempty = true }), absolute))
    end
    vim.fn.mkdir(root .. "/tests/terminal", "p")
    assert.are.equal(0, vim.fn.writefile({
      "#include <assert.h>", "int test_example(void);", "",
      "int main(void)", "{", "  assert(test_example() == 0);", "  return 0;", "}",
    }, root .. "/tests/terminal/test_main.c"))
    assert.are.equal(0, vim.fn.writefile({
      "int test_example(void)", "{", "  return 0;", "}",
    }, root .. "/tests/terminal/test_example.c"))

    assert.is_true(vim.tbl_contains(require("yap.test_systems").available(root), "ctest"))
    local cmake, ctest = vim.fn.exepath("cmake"), vim.fn.exepath("ctest")
    local compiler = vim.fn.exepath("clang") ~= "" or vim.fn.exepath("gcc") ~= "" or vim.fn.exepath("cc") ~= ""
    if cmake == "" or ctest == "" or not compiler then return end

    local configure = vim.system({ cmake, "-S", root, "-B", root .. "/build" }, {
      cwd = root, text = true,
    }):wait()
    assert.are.equal(0, configure.code, (configure.stdout or "") .. (configure.stderr or ""))
    local build = vim.system({ cmake, "--build", root .. "/build" }, {
      cwd = root, text = true,
    }):wait()
    assert.are.equal(0, build.code, (build.stdout or "") .. (build.stderr or ""))

    local listing_args = { ctest, "--test-dir", root .. "/build", "--show-only=json-v1" }
    if vim.fn.has("win32") == 1 then vim.list_extend(listing_args, { "-C", "Debug" }) end
    local listing = vim.system(listing_args, {
      cwd = root, text = true,
    }):wait()
    assert.are.equal(0, listing.code, (listing.stdout or "") .. (listing.stderr or ""))
    assert.are.equal(2, #vim.json.decode(listing.stdout).tests)

    local run_args = { ctest, "--test-dir", root .. "/build", "--output-on-failure" }
    if vim.fn.has("win32") == 1 then vim.list_extend(run_args, { "-C", "Debug" }) end
    local run = vim.system(run_args, { cwd = root, text = true }):wait()
    assert.are.equal(0, run.code, (run.stdout or "") .. (run.stderr or ""))
    assert.is_truthy((run.stdout or ""):find("100% tests passed", 1, true))
  end)

  it("keeps generated CMake projects configurable after their test directory is removed", function()
    local files = require("yap.c_project").render("sample", "cmake", "application", "ctest")
    for path, content in pairs(files) do
      local absolute = vim.fs.joinpath(root, path)
      vim.fn.mkdir(vim.fs.dirname(absolute), "p")
      assert.are.equal(0, vim.fn.writefile(vim.split(content, "\n", { trimempty = true }), absolute))
    end
    vim.fn.delete(root .. "/tests", "rf")
    if vim.fn.exepath("cmake") ~= "" then
      local result = vim.system({ vim.fn.exepath("cmake"), "-S", root, "-B", root .. "/build" }, {
        cwd = root, text = true,
      }):wait()
      assert.are.equal(0, result.code, (result.stdout or "") .. (result.stderr or ""))
    end
  end)


  it("keeps generated engine projects configurable after their test directory is removed", function()
    local project = vim.fs.joinpath(root, "engine-project")
    local files = require("yap.c_project").render("sample_engine", "cmake", "engine_testbed", "ctest")
    for path, content in pairs(files) do
      local absolute = vim.fs.joinpath(project, path)
      vim.fn.mkdir(vim.fs.dirname(absolute), "p")
      assert.are.equal(0, vim.fn.writefile(vim.split(content, "\n", { trimempty = true }), absolute))
    end
    vim.fn.delete(project .. "/tests", "rf")
    if vim.fn.exepath("cmake") ~= "" then
      local result = vim.system({ vim.fn.exepath("cmake"), "-S", project, "-B", project .. "/build" }, {
        cwd = project, text = true,
      }):wait()
      assert.are.equal(0, result.code, (result.stdout or "") .. (result.stderr or ""))
    end
  end)

  it("ignores a stale CTest manifest after test source files are removed", function()
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)", "include(CTest)",
      'file(GLOB_RECURSE YAP_EXAMPLE_TEST_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/yap_example/*.c")',
      "if(YAP_EXAMPLE_TEST_SOURCES)", "  add_test(NAME sample_tests COMMAND sample_tests)", "endif()",
    }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    vim.fn.mkdir(root .. "/tests/other", "p")
    assert.are.equal(0, vim.fn.writefile({ "int another_test(void) { return 0; }" }, root .. "/tests/other/other_test.c"))
    vim.fn.mkdir(root .. "/build", "p")
    assert.are.equal(0, vim.fn.writefile({ "add_test(sample_tests sample_tests)" }, root .. "/build/CTestTestfile.cmake"))
    assert.is_false(require("yap.test_systems.ctest").detect(root, {}))
  end)


  it("preserves independent CTest suites when the old YAP sample directory is deleted", function()
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)", "include(CTest)",
      "if(BUILD_TESTING)",
      '  file(GLOB_RECURSE YAP_EXAMPLE_TEST_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/yap_example/*.c")',
      "  if(YAP_EXAMPLE_TEST_SOURCES)",
      "    add_executable(yap_example_tests ${YAP_EXAMPLE_TEST_SOURCES})",
      "    add_test(NAME yap_example_tests COMMAND yap_example_tests)",
      "  endif()",
      "endif()",
      "if(BUILD_TESTING)",
      "  add_test(NAME user_owned_tests COMMAND user_test_runner)",
      "endif()",
    }, root .. "/CMakeLists.txt"))
    assert.is_true(require("yap.test_systems.ctest").detect(root, {}))
  end)


  it("preserves user CTest registrations after an empty generated C suite", function()
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)", "include(CTest)",
      "add_subdirectory(tests)",
    }, root .. "/CMakeLists.txt"))
    vim.fn.mkdir(root .. "/tests", "p")
    assert.are.equal(0, vim.fn.writefile({
      'file(GLOB_RECURSE YAP_TEST_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.c")',
      "if(YAP_TEST_SOURCES)",
      "  add_executable(sample_tests ${YAP_TEST_SOURCES})",
      "  add_test(NAME sample_tests COMMAND sample_tests)",
      "endif()",
      "add_test(NAME user_owned_tests COMMAND user_test_runner)",
    }, root .. "/tests/CMakeLists.txt"))
    assert.is_true(require("yap.test_systems.ctest").detect(root, {}))
  end)

  it("does not mistake Bash files for sources of a generated CTest executable", function()
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)", "include(CTest)",
      "if(BUILD_TESTING)",
      '  file(GLOB_RECURSE PROJECT_TEST_SOURCES CONFIGURE_DEPENDS tests/*.c)',
      "  if(PROJECT_TEST_SOURCES)",
      "    add_test(NAME sample_tests COMMAND sample_tests)",
      "  endif()",
      "endif()",
    }, root .. "/CMakeLists.txt"))
    vim.fn.mkdir(root .. "/tests/bash", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/bash", "exit 0" }, root .. "/tests/bash/example.test.sh"))
    assert.is_false(require("yap.test_systems.ctest").detect(root, {}))
  end)

  it("detects YAP's Bash CTest registration only while its test file exists", function()
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample NONE)", "include(CTest)",
      "if(BUILD_TESTING)",
      '  add_test(NAME yap_bash_example COMMAND bash "${CMAKE_CURRENT_SOURCE_DIR}/tests/bash/example.test.sh")',
      "endif()",
    }, root .. "/CMakeLists.txt"))
    vim.fn.mkdir(root .. "/build", "p")
    assert.are.equal(0, vim.fn.writefile({ "add_test(yap_bash_example bash tests/bash/example.test.sh)" }, root .. "/build/CTestTestfile.cmake"))
    assert.is_false(require("yap.test_systems.ctest").detect(root, {}))
    vim.fn.mkdir(root .. "/tests/bash", "p")
    assert.are.equal(0, vim.fn.writefile({ "#!/bin/bash", "exit 0" }, root .. "/tests/bash/example.test.sh"))
    assert.is_true(require("yap.test_systems.ctest").detect(root, {}))
  end)

  it("does not append another YAP CTest target when enabling the suite repeatedly", function()
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)", "include(CTest)",
    }, root .. "/CMakeLists.txt"))
    local first = assert(require("yap.test_systems.enable").plan(root, "cmake"))
    assert.is_true(require("yap.change_plan").apply(first))
    local second = assert(require("yap.test_systems.enable").plan(root, "cmake"))
    local cmake_change
    for _, change in ipairs(second.changes) do
      if change.path == "CMakeLists.txt" then cmake_change = change.content end
    end
    assert.is_nil(cmake_change)
  end)

  it("repairs duplicate legacy YAP CTest registrations before adding a fresh suite", function()
    assert.are.equal(0, vim.fn.writefile({ "int main(void) { return 0; }" }, root .. "/src/main.c"))
    local lines = {
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)", "include(CTest)",
    }
    for _, suffix in ipairs({ "", "_2", "_3" }) do
      vim.list_extend(lines, {
        "if(BUILD_TESTING)",
        '  file(GLOB_RECURSE YAP_EXAMPLE_TEST_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/tests/yap_example/*.c")',
        "  add_executable(yap_example_tests" .. suffix .. " ${YAP_EXAMPLE_TEST_SOURCES})",
        "  add_test(NAME yap_example_tests" .. suffix .. " COMMAND yap_example_tests" .. suffix .. ")",
        "endif()",
      })
    end
    assert.are.equal(0, vim.fn.writefile(lines, root .. "/CMakeLists.txt"))
    local plan = assert(require("yap.test_systems.enable").plan(root, "cmake"))
    assert.is_true(require("yap.change_plan").apply(plan))
    local cmake = table.concat(vim.fn.readfile(root .. "/CMakeLists.txt"), "\n")
    assert.is_truthy(cmake:find("add_executable(yap_example_tests ", 1, true))
    assert.is_nil(cmake:find("yap_example_tests_2", 1, true))
    assert.is_nil(cmake:find("yap_example_tests_3", 1, true))
    if vim.fn.exepath("cmake") ~= "" then
      local result = vim.system({ vim.fn.exepath("cmake"), "-S", root, "-B", root .. "/build" }, {
        cwd = root, text = true,
      }):wait()
      assert.are.equal(0, result.code, (result.stdout or "") .. (result.stderr or ""))
    end
  end)
end)

describe("YAP change-plan path containment", function()
  it("refuses to write through a symlink that escapes the project root", function()
    if vim.fn.has("win32") == 1 then return end
    local root = vim.fn.tempname()
    local outside = root .. "-outside"
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(outside, "p")
    local linked, err = vim.uv.fs_symlink(outside, root .. "/escape")
    if not linked then
      vim.fn.delete(root, "rf")
      vim.fn.delete(outside, "rf")
      pending("could not create a symlink for the containment test: " .. tostring(err))
      return
    end
    local plan = require("yap.change_plan").new(root, "unsafe", {
      { path = "escape/new.c", operation = "create", content = "int main(void) { return 0; }\n" },
    })
    local ok, message = require("yap.change_plan").validate(plan)
    assert.is_false(ok)
    assert.is_truthy(message:find("symlink outside the project", 1, true))
    vim.fn.delete(root, "rf")
    vim.fn.delete(outside, "rf")
  end)
end)


describe("YAP workflow reliability follow-ups", function()
  it("does not guess whether header-only projects use C or C++", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/include", "p")
    assert.are.equal(0, vim.fn.writefile({ "#pragma once", "struct Widget;" }, root .. "/include/widget.h"))
    local info = require("yap.project_inspection").inspect(root)
    assert.is_false(info.has_c_sources)
    assert.is_true(vim.tbl_contains(info.languages, "C/C++ headers"))
    assert.is_false(vim.tbl_contains(info.languages, "C"))
    assert.are.same({}, require("yap.test_systems.enable").choices(info.build_system, info))
    vim.fn.delete(root, "rf")
  end)

  it("keeps explicit CMake actions available when another build system is preferred", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/.yap", "p")
    vim.fn.mkdir(root .. "/build", "p")
    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)", "project(sample C)",
    }, root .. "/CMakeLists.txt"))
    assert.are.equal(0, vim.fn.writefile({ "all:", "\t@echo building" }, root .. "/Makefile"))
    assert.are.equal(0, vim.fn.writefile({ "CMAKE_BUILD_TYPE:STRING=Debug" }, root .. "/build/CMakeCache.txt"))
    assert.are.equal(0, vim.fn.writefile({ '{"version":1,"build_system":"make"}' }, root .. "/.yap/project.json"))
    local items = require("yap.actions").project_items(root)
    local labels = vim.tbl_map(function(item) return item.label end, items)
    assert.is_true(vim.tbl_contains(labels, "Build and run"))
    assert.is_true(vim.tbl_contains(labels, "CMake · Build"))
    assert.is_true(vim.tbl_contains(labels, "CMake · Run"))
    assert.is_true(vim.tbl_contains(labels, "CMake · Clean"))
    vim.fn.delete(root, "rf")
  end)

  it("preserves similarly named user CTest targets unless legacy YAP duplicates are proven", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    local ctest = require("yap.test_systems.ctest")
    local json = vim.json.encode({ tests = {
      { name = "yap_example_tests" }, { name = "yap_example_tests_2" }, { name = "other_tests" },
    } })
    assert.are.same({ "other_tests", "yap_example_tests", "yap_example_tests_2" },
      ctest._parse_discovered_names(json, root))
    assert.are.equal(0, vim.fn.writefile({
      "include(CTest)",
      "file(GLOB_RECURSE YAP_EXAMPLE_TEST_SOURCES tests/yap_example/*.c)",
      "add_test(NAME yap_example_tests COMMAND yap_example_tests)",
      "add_test(NAME yap_example_tests_2 COMMAND yap_example_tests_2)",
      "add_test(NAME yap_example_tests_3 COMMAND yap_example_tests_3)",
    }, root .. "/CMakeLists.txt"))
    local legacy = vim.json.encode({ tests = {
      { name = "yap_example_tests" }, { name = "yap_example_tests_2" },
      { name = "yap_example_tests_3" }, { name = "other_tests" },
    } })
    assert.are.same({ "other_tests", "yap_example_tests" }, ctest._parse_discovered_names(legacy, root))
    vim.fn.delete(root, "rf")
  end)

  it("rejects dangling symlinks before creating their missing external targets", function()
    if vim.fn.has("win32") == 1 then return end
    local root = vim.fn.tempname()
    local outside = root .. "-missing"
    vim.fn.mkdir(root, "p")
    local linked, err = vim.uv.fs_symlink(outside, root .. "/escape")
    if not linked then
      vim.fn.delete(root, "rf")
      pending("could not create a dangling symlink for the containment test: " .. tostring(err))
      return
    end
    local plan = require("yap.change_plan").new(root, "unsafe dangling link", {
      { path = "escape/new.c", operation = "create", content = "int main(void) { return 0; }\\n" },
    })
    local ok, message = require("yap.change_plan").validate(plan)
    assert.is_false(ok)
    assert.is_truthy(message:find("symlink outside the project", 1, true))
    assert.is_nil(vim.uv.fs_stat(outside))
    vim.fn.delete(root, "rf")
  end)

  it("does not expose the test task when the Tests feature is disabled", function()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root .. "/tests", "p")
    assert.are.equal(0, vim.fn.writefile({ '@test "sample" { true; }' }, root .. "/tests/sample.bats"))
    local tasks = require("yap.tasks")
    local old_command = vim.api.nvim_create_user_command
    vim.api.nvim_create_user_command = function() end
    tasks.setup({ tests_enabled = false })
    local names = vim.tbl_map(function(item) return item.name end, tasks.list(root))
    tasks.setup({ tests_enabled = true })
    vim.api.nvim_create_user_command = old_command
    assert.is_false(vim.tbl_contains(names, "test"))
    vim.fn.delete(root, "rf")
  end)
end)
