-- tinymist (Mason: tinymist): the Typst language server — completion, hover,
-- go-to-definition, diagnostics, and formatting via its bundled typstyle.
--
-- Formatting is left enabled: tinymist IS the Typst formatter (prettier has no
-- Typst support), so it owns format-on-save and is registered in the priority
-- resolver (see lua/lsp/init.lua).
--
-- Live preview is NOT driven through this client: typst-preview.nvim spawns
-- its own pinned tinymist for that (see lua/packages/typst.lua). exportPdf is
-- "never" so saving doesn't litter the tree with PDFs — export is on demand
-- via <leader>Te.
--
-- `typst.toml` (a Typst package manifest) is a root marker so multi-file
-- projects resolve imports from their package root; `.git` is the fallback.

---@type vim.lsp.Config
return {
  cmd = { "tinymist" },
  filetypes = { "typst" },
  root_markers = { "typst.toml", ".git" },
  settings = {
    formatterMode = "typstyle",
    exportPdf = "never",
  },
}
