-- Segments for 'statusline' (set in lua/options.lua), called via
-- `v:lua.require'statusline'.<fn>()` so they don't trip selene's global_usage
-- lint. While a statusline is drawn, buffer 0 is that window's buffer.
local M = {}

-- Diagnostic counts with the sign icons from vim.diagnostic.config(), already
-- highlighted (hence `%{% %}` in the statusline). Empty when there are none.
function M.diagnostics()
  if next(vim.diagnostic.count(0)) == nil then
    return ""
  end
  return vim.diagnostic.status() .. " "
end

-- Names of the LSP clients attached to the buffer. A client is listed only
-- once its `initialize` has finished (LspAttach), so a server showing up here
-- means it's ready — e.g. sqls, which blocks while it introspects the DB.
function M.lsp()
  local names = {}
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
    names[#names + 1] = client.name
  end
  if #names == 0 then
    return ""
  end
  return "[" .. table.concat(names, " ") .. "] "
end

-- Clients attach and diagnostics arrive asynchronously, with no cursor
-- movement to trigger a redraw, so refresh the statusline when they do.
vim.api.nvim_create_autocmd({ "LspAttach", "LspDetach", "DiagnosticChanged" }, {
  desc = "Redraw statusline on LSP attach/detach and new diagnostics",
  group = vim.api.nvim_create_augroup("statusline-refresh", { clear = true }),
  callback = function()
    vim.schedule(function()
      vim.cmd.redrawstatus({ bang = true })
    end)
  end,
})

return M
