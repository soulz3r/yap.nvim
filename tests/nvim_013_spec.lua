describe("Neovim 0.13 filesystem compatibility", function()
  it("discovers symlinked C sources in YAP-managed CTest suites", function()
    if vim.fn.has("nvim-0.13") ~= 1 or vim.fn.has("win32") == 1 then return end

    local data_home = vim.fn.tempname()
    vim.fn.mkdir(data_home, "p")
    vim.env.XDG_DATA_HOME = data_home

    local root = vim.fn.tempname()
    local outside = root .. "-outside"
    vim.fn.mkdir(root .. "/tests/unit", "p")
    vim.fn.mkdir(outside, "p")

    local source = outside .. "/test_main.c"
    assert.are.equal(0, vim.fn.writefile({
      "int main(void)",
      "{",
      "  return 0;",
      "}",
    }, source))

    local linked, err = vim.uv.fs_symlink(source, root .. "/tests/unit/test_main.c")
    assert.is_truthy(linked, tostring(err))

    assert.are.equal(0, vim.fn.writefile({
      "cmake_minimum_required(VERSION 3.21)",
      "project(symlink_test C)",
      "include(CTest)",
      "# YAP: begin ctest sources",
      "if(BUILD_TESTING)",
      "  add_test(NAME yap_symlink_test COMMAND symlink_test)",
      "endif()",
      "# YAP: end ctest sources",
    }, root .. "/CMakeLists.txt"))

    local detected = require("yap.test_systems.ctest").detect(root, {})
    vim.fn.delete(root, "rf")
    vim.fn.delete(outside, "rf")
    assert.is_true(detected, "YAP should follow symlinked C sources when discovering CTest suites")
  end)
end)
