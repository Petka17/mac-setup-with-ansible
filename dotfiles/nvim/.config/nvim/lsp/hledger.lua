-- hledger-lsp: account-name completion for hledger journals.
--
-- Opt-in: hledger-lsp (https://github.com/juev/hledger-lsp, a Go server) is not
-- in Mason. lua/lsp/init.lua enables this config only when the binary is on
-- PATH.
---@type vim.lsp.Config
return {
  -- Communicates over stdio by default; it takes no flags and (being a Go
  -- binary) exits on an undefined one, so pass the bare command.
  cmd = { "hledger-lsp" },
  filetypes = { "hledger", "ledger" },
  root_markers = { ".hledger-lsp.json", ".git" },
}
