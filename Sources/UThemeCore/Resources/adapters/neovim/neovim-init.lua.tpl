-- utheme for Neovim: applies the current theme and follows switches live.
-- Loaded once from your init.lua by a utheme hook (`utheme disable neovim` removes it).
if vim.g.utheme_loaded then return end
vim.g.utheme_loaded = true

local current = "{{ paths.current }}"
local data_dir = vim.fn.fnamemodify(current, ":h")
local uv = vim.uv or vim.loop

local function generation()
  local f = io.open(current .. "/generation", "r")
  if not f then return nil end
  local g = f:read("*l")
  f:close()
  return g
end

local function paint(t)
  local p = t.palette
  vim.cmd("highlight clear")
  if vim.fn.exists("syntax_on") == 1 then vim.cmd("syntax reset") end
  vim.g.colors_name = "utheme"
  local function hl(group, spec) vim.api.nvim_set_hl(0, group, spec) end
  hl("Normal", { fg = p.fg, bg = p.bg })
  hl("NormalNC", { fg = p.fg, bg = p.bg })
  hl("NormalFloat", { fg = p.fg, bg = p.bg_dark })
  hl("FloatBorder", { fg = p.muted, bg = p.bg_dark })
  hl("FloatTitle", { fg = p.accent, bg = p.bg_dark, bold = true })
  hl("Comment", { fg = p.muted, italic = true })
  hl("Constant", { fg = p.orange })
  hl("String", { fg = p.green })
  hl("Character", { fg = p.green })
  hl("Number", { fg = p.orange })
  hl("Boolean", { fg = p.orange })
  hl("Float", { fg = p.orange })
  hl("Identifier", { fg = p.fg })
  hl("Function", { fg = p.blue })
  hl("Statement", { fg = p.magenta })
  hl("Keyword", { fg = p.magenta })
  hl("Conditional", { fg = p.magenta })
  hl("Repeat", { fg = p.magenta })
  hl("Operator", { fg = p.cyan })
  hl("PreProc", { fg = p.cyan })
  hl("Type", { fg = p.yellow })
  hl("Special", { fg = p.cyan })
  hl("Delimiter", { fg = p.fg_dark })
  hl("Error", { fg = p.red })
  hl("Todo", { fg = p.bg, bg = p.yellow, bold = true })
  hl("Title", { fg = p.accent, bold = true })
  hl("Directory", { fg = p.blue })
  hl("LineNr", { fg = p.muted })
  hl("CursorLineNr", { fg = p.accent, bold = true })
  hl("CursorLine", { bg = p.bg_light })
  hl("CursorColumn", { bg = p.bg_light })
  hl("ColorColumn", { bg = p.bg_light })
  hl("SignColumn", { bg = p.bg })
  hl("Folded", { fg = p.muted, bg = p.bg_dark })
  hl("Visual", { bg = p.selection })
  hl("Search", { fg = p.bg, bg = p.yellow })
  hl("IncSearch", { fg = p.bg, bg = p.orange })
  hl("CurSearch", { fg = p.bg, bg = p.orange })
  hl("MatchParen", { fg = p.accent, bold = true, underline = true })
  hl("Pmenu", { fg = p.fg, bg = p.bg_dark })
  hl("PmenuSel", { fg = p.bg, bg = p.accent })
  hl("PmenuSbar", { bg = p.bg_light })
  hl("PmenuThumb", { bg = p.muted })
  hl("StatusLine", { fg = p.fg, bg = p.bg_light })
  hl("StatusLineNC", { fg = p.muted, bg = p.bg_dark })
  hl("TabLine", { fg = p.muted, bg = p.bg_dark })
  hl("TabLineSel", { fg = p.bg, bg = p.accent })
  hl("TabLineFill", { bg = p.bg_dark })
  hl("WinSeparator", { fg = p.bg_light })
  hl("VertSplit", { fg = p.bg_light })
  hl("NonText", { fg = p.bg_light })
  hl("Whitespace", { fg = p.bg_light })
  hl("EndOfBuffer", { fg = p.bg })
  hl("DiagnosticError", { fg = p.red })
  hl("DiagnosticWarn", { fg = p.yellow })
  hl("DiagnosticInfo", { fg = p.blue })
  hl("DiagnosticHint", { fg = p.cyan })
  hl("DiagnosticOk", { fg = p.green })
  hl("DiagnosticUnderlineError", { undercurl = true, sp = p.red })
  hl("DiagnosticUnderlineWarn", { undercurl = true, sp = p.yellow })
  hl("DiffAdd", { bg = p.bg_light, fg = p.green })
  hl("DiffChange", { bg = p.bg_light, fg = p.yellow })
  hl("DiffDelete", { bg = p.bg_light, fg = p.red })
  hl("DiffText", { bg = p.selection, fg = p.fg_bright })
  hl("Added", { fg = p.green })
  hl("Changed", { fg = p.yellow })
  hl("Removed", { fg = p.red })
  hl("SpellBad", { undercurl = true, sp = p.red })
  hl("@variable", { fg = p.fg })
  hl("@property", { fg = p.cyan })
  hl("@tag", { fg = p.blue })
  for i, c in ipairs(t.terminal) do vim.g["terminal_color_" .. (i - 1)] = c end
end

local function apply()
  local ok, t = pcall(dofile, current .. "/neovim.lua")
  if not ok or type(t) ~= "table" then return end
  vim.o.background = t.mode == "light" and "light" or "dark"
  if t.colorscheme and pcall(vim.cmd.colorscheme, t.colorscheme) then return end
  paint(t)
end

local last = generation()
if vim.v.vim_did_enter == 1 then
  apply()
else
  -- After plugins, so a colorscheme set in your config doesn't immediately undo it.
  vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = function() vim.schedule(apply) end })
end

-- `current` is a symlink swapped atomically on each switch: watch its folder.
local watcher = uv.new_fs_event()
if watcher then
  watcher:start(data_dir, {}, vim.schedule_wrap(function(_, fname)
    if fname ~= "current" then return end
    local g = generation()
    if g and g ~= last then
      last = g
      apply()
    end
  end))
end
