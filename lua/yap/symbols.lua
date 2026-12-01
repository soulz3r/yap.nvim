local M = {}
local function flatten_lsp(symbols, prefix, output, uri)
  for _, symbol in ipairs(symbols or {}) do
    local name = symbol.name or "?"
    local kind = vim.lsp.protocol.SymbolKind[symbol.kind] or "Symbol"
    local range, location = symbol.selectionRange or symbol.range, symbol.location
    local symbol_range = location and location.range or range
    if symbol_range then
      output[#output + 1] = {
        name = name, kind = kind, label = (prefix ~= "" and (prefix .. " / ") or "") .. name,
        uri = location and location.uri or uri, line = symbol_range.start.line,
        character = symbol_range.start.character,
      }
    end
    if symbol.children then flatten_lsp(symbol.children, name, output, uri) end
  end
end

local function lsp_symbols(buf, callback)
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
    local ok, supported = pcall(client.supports_method, client, "textDocument/documentSymbol", buf)
    if ok and supported then
      vim.lsp.buf_request_all(buf, "textDocument/documentSymbol", vim.lsp.util.make_text_document_params(buf), function(results)
        local output, uri = {}, vim.uri_from_bufnr(buf)
        for _, response in pairs(results or {}) do
          if response and response.result then flatten_lsp(response.result, "", output, uri) end
        end
        callback(output)
      end)
      return true
    end
  end
  return false
end

local function treesitter_symbols(buf)
  local ft = vim.bo[buf].filetype
  local lang = (ft == "cpp" or ft == "cxx" or ft == "cc" or ft == "hpp") and "cpp" or "c"
  local ok, parser = pcall(vim.treesitter.get_parser, buf, lang)
  if not ok then return {}, "No Tree-sitter parser available for " .. lang end
  local query_text = [[
    (function_definition declarator: (function_declarator declarator: (identifier) @name)) @symbol
    (struct_specifier name: (type_identifier) @name) @symbol
    (enum_specifier name: (type_identifier) @name) @symbol
    (type_definition declarator: (type_identifier) @name) @symbol
  ]]
  local query_ok, query = pcall(vim.treesitter.query.parse, lang, query_text)
  if not query_ok then return {}, tostring(query) end
  local tree, output, seen = parser:parse()[1], {}, {}
  for id, node in query:iter_captures(tree:root(), buf, 0, -1) do
    if query.captures[id] == "name" then
      local name, row, col = vim.treesitter.get_node_text(node, buf), node:start()
      local key = name .. ":" .. row
      if not seen[key] then
        seen[key] = true
        output[#output + 1] = { name = name, kind = "Symbol", label = name, uri = vim.uri_from_bufnr(buf), line = row, character = col }
      end
    end
  end
  table.sort(output, function(a, b) if a.line == b.line then return a.name < b.name end return a.line < b.line end)
  return output
end

local function jump(symbol)
  local buf = vim.uri_to_bufnr(symbol.uri)
  vim.fn.bufload(buf)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { symbol.line + 1, symbol.character })
  vim.cmd("normal! zv")
end

function M.list(buf) return treesitter_symbols(buf or vim.api.nvim_get_current_buf()) end
function M.open(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local function choose(items, err)
    if #items == 0 then return vim.notify(err or "No document symbols found", vim.log.levels.INFO) end
    vim.ui.select(items, {
      prompt = "YAP document symbols",
      format_item = function(item) return string.format("%s [%s] line %d", item.label, item.kind, item.line + 1) end,
    }, function(choice) if choice then jump(choice) end end)
  end
  if not lsp_symbols(buf, function(items)
    if #items > 0 then return choose(items) end
    local fallback, err = treesitter_symbols(buf)
    choose(fallback, err)
  end) then
    local items, err = treesitter_symbols(buf)
    choose(items, err)
  end
end
function M.setup(opts)
  opts = opts or {}
  if opts.enabled == false then return end
  vim.api.nvim_create_user_command("YapSymbols", function() M.open() end, { desc = "Browse current C/C++ document symbols" })
  if opts.keymaps ~= false then
    local group = vim.api.nvim_create_augroup("YapSymbolKeymaps", { clear = true })
    local filetypes = { "c", "cpp", "h", "hpp", "hh", "hxx" }
    local function attach(args)
      vim.keymap.set("n", "<leader>cS", M.open, {
        buffer = args.buf, silent = true, desc = "YAP: Document symbols",
      })
    end
    vim.api.nvim_create_autocmd("FileType", {
      group = group, pattern = filetypes, callback = attach,
    })
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(buf) and vim.tbl_contains(filetypes, vim.bo[buf].filetype) then
        attach({ buf = buf })
      end
    end
  end
end
return M
