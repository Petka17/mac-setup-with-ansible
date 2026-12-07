-- Typst: live browser preview via typst-preview.nvim, plus on-demand PDF export.
--
-- Syntax highlighting comes from the `typst` treesitter parser (installed in
-- packages/treesitter.lua; Neovim maps *.typ to the `typst` filetype natively).
-- LSP + formatting come from tinymist (lsp/tinymist.lua).
--
-- Preview: typst-preview.nvim runs a tinymist preview server and opens it in the
-- default browser. It re-renders on every keystroke (no save needed), scrolls
-- the preview to follow the cursor, and clicking in the preview jumps the
-- editor to that source position. setup() asynchronously downloads the
-- plugin's own pinned tinymist + websocat into stdpath("data")/typst-preview —
-- deliberately not Mason's tinymist, whose version can drift from the preview
-- protocol the plugin expects.
--
-- Keymaps (buffer-local on typst buffers):
--   <leader>Tp  toggle live preview         <leader>Ts  scroll preview to cursor
--   <leader>Tf  toggle follow-cursor        <leader>Te  export PDF (typst compile)
--   <leader>To  export PDF and open it

vim.pack.add({
  { src = "https://github.com/chomosuke/typst-preview.nvim" },
})

-- Same root rule as tinymist's root_markers and the plugin's default, so
-- preview, LSP and PDF export all resolve `#import "/..."` identically.
local function project_root(path)
  local found = vim.fs.find({ "typst.toml", ".git" }, {
    path = vim.fs.dirname(path),
    upward = true,
  })
  return found[1] and vim.fs.dirname(found[1]) or vim.fs.dirname(path)
end

require("typst-preview").setup({
  follow_cursor = true,
  -- Light page in the browser regardless of its dark mode, matching the PDF.
  invert_colors = "never",
  get_root = project_root,
})

-- Compile the buffer's file to a PDF next to it. Async; reports via notify.
---@param path string absolute path of the .typ file
---@param on_success? fun(pdf: string)
local function export_pdf(path, on_success)
  if vim.fn.executable("typst") == 0 then
    vim.notify("typst CLI not found (./bootstrap.sh --tags typst)", vim.log.levels.ERROR)
    return
  end
  local pdf = vim.fn.fnamemodify(path, ":r") .. ".pdf"
  vim.system(
    { "typst", "compile", "--root", project_root(path), path, pdf },
    { text = true },
    vim.schedule_wrap(function(res)
      if res.code ~= 0 then
        vim.notify("typst compile failed:\n" .. vim.trim(res.stderr), vim.log.levels.ERROR)
        return
      end
      vim.notify("Exported " .. vim.fn.fnamemodify(pdf, ":~:."), vim.log.levels.INFO)
      if on_success then
        on_success(pdf)
      end
    end)
  )
end

vim.api.nvim_create_autocmd("FileType", {
  pattern = "typst",
  desc = "Typst preview / export keymaps",
  group = vim.api.nvim_create_augroup("nightly-typst", { clear = true }),
  callback = function(args)
    local map = function(lhs, rhs, desc)
      vim.keymap.set("n", lhs, rhs, { buffer = args.buf, desc = desc })
    end

    map("<leader>Tp", "<cmd>TypstPreviewToggle<CR>", "Typst: toggle live preview")
    map("<leader>Ts", "<cmd>TypstPreviewSyncCursor<CR>", "Typst: scroll preview to cursor")
    map("<leader>Tf", function()
      local preview = require("typst-preview")
      preview.set_follow_cursor(not preview.get_follow_cursor())
      vim.notify(
        "Typst preview follow-cursor " .. (preview.get_follow_cursor() and "on" or "off"),
        vim.log.levels.INFO
      )
    end, "Typst: toggle preview follow-cursor")
    map("<leader>Te", function()
      vim.cmd("silent update")
      export_pdf(vim.api.nvim_buf_get_name(args.buf))
    end, "Typst: export PDF")
    map("<leader>To", function()
      vim.cmd("silent update")
      export_pdf(vim.api.nvim_buf_get_name(args.buf), function(pdf)
        vim.ui.open(pdf)
      end)
    end, "Typst: export PDF and open it")
  end,
})
