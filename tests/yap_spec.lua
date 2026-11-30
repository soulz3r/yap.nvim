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
