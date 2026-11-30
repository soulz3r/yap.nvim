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

  it("rejects absolute output paths", function()
    local valid = config.validate({ version = 1, build_directory = "/tmp/out" })
    assert.is_false(valid)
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
end)

describe("YAP project templates", function()
  local generator = require("yap.c_project")

  it("discovers application source files for Make and CMake", function()
    local make = assert(generator.render("sample", "make", "application"))
    assert.is_truthy(make.Makefile:find("$(wildcard src/*.c)", 1, true))
    local cmake = assert(generator.render("sample", "cmake", "application"))
    assert.is_truthy(cmake["CMakeLists.txt"]:find("CONFIGURE_DEPENDS src/*.c", 1, true))
  end)

  it("discovers engine and testbed sources", function()
    local make = assert(generator.render("sample", "make", "engine_testbed"))
    assert.is_truthy(make.Makefile:find("$(wildcard engine/src/*.c)", 1, true))
    local cmake = assert(generator.render("sample", "cmake", "engine_testbed"))
    assert.is_truthy(cmake["engine/CMakeLists.txt"]:find("CONFIGURE_DEPENDS src/*.c", 1, true))
  end)
end)

describe("YAP optional integrations", function()
  it("loads the plugin without nvim-dap installed", function()
    package.loaded["dap"] = nil
    local yap = require("yap")
    assert.is_table(yap.dap)
    assert.is_false(yap.dap.setup({ enabled = true }))
  end)
end)
