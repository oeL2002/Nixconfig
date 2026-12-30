-- Direct Lua layer inside nvf: fast-moving AI plugins and small editor glue.

-- 1. Claude Code: official VS Code WebSocket IDE protocol (live open-file and
-- selection tracking + native Neovim diff accept/reject) in a real tmux split.
require("claudecode").setup({
  auto_start = true,
  track_selection = true,
  terminal = {
    provider = vim.env.TMUX and "external" or "auto",
    provider_opts = {
      external_terminal_cmd = function(cmd, env)
        local args = { "tmux", "split-window", "-h", "-l", "45%", "-c", vim.fn.getcwd() }
        for k, v in pairs(env or {}) do
          table.insert(args, "-e")
          table.insert(args, k .. "=" .. tostring(v))
        end
        table.insert(args, cmd)
        return args
      end,
    },
  },
})

-- 2. Sidekick: real tmux split panes + push-context for Antigravity CLI & Codex
-- (and Claude as fallback). Copilot NES is disabled.
require("sidekick").setup({
  nes = { enabled = false },
  copilot = {
    status = { enabled = false },
  },
  cli = {
    watch = true,
    picker = "telescope",
    mux = {
      backend = "tmux",
      enabled = true,
      create = "split",
    },
    win = {
      nav = function(dir)
        local nav_map = {
          h = "move_cursor_left",
          j = "move_cursor_down",
          k = "move_cursor_up",
          l = "move_cursor_right",
        }
        require("smart-splits")[nav_map[dir]]()
      end,
    },
    tools = {
      antigravity = {
        cmd = { "agy" },
        is_proc = "\\<agy\\>",
        url = "https://antigravity.google",
      },
    },
  },
})

local map = vim.keymap.set

-- Claude Code (VS Code-style live IDE bridge in a real tmux split)
map("n", "<leader>ac", "<cmd>ClaudeCode<cr>", { desc = "Claude: open in tmux split (IDE mode)" })
map("n", "<leader>ar", "<cmd>ClaudeCode --resume<cr>", { desc = "Claude: resume in tmux split" })
map("n", "<leader>ay", "<cmd>ClaudeCodeDiffAccept<cr>", { desc = "Claude: accept diff" })
map("n", "<leader>an", "<cmd>ClaudeCodeDiffDeny<cr>", { desc = "Claude: deny diff" })
map("n", "<leader>ab", "<cmd>ClaudeCodeAdd %<cr>", { desc = "Claude: add current file" })
map("v", "<leader>aS", "<cmd>ClaudeCodeSend<cr>", { desc = "Claude: send visual selection" })

-- Antigravity CLI & Codex (real tmux splits + push context via sidekick.nvim)
map({ "n", "t", "i", "x" }, "<C-.>", function()
  require("sidekick.cli").toggle()
end, { desc = "AI: toggle Sidekick CLI" })
map("n", "<leader>aa", function()
  require("sidekick.cli").select({ filter = { installed = true } })
end, { desc = "AI: pick CLI (Sidekick)" })
map("n", "<leader>ag", function()
  require("sidekick.cli").toggle({ name = "antigravity", focus = true })
end, { desc = "AI: Antigravity CLI (agy tmux split)" })
map("n", "<leader>ax", function()
  require("sidekick.cli").toggle({ name = "codex", focus = true })
end, { desc = "AI: Codex CLI (tmux split)" })
map({ "x", "n" }, "<leader>as", function()
  require("sidekick.cli").send({ msg = "{this}" })
end, { desc = "AI: send cursor/selection (Sidekick)" })
map("n", "<leader>af", function()
  require("sidekick.cli").send({ msg = "{file}" })
end, { desc = "AI: send current file (Sidekick)" })
map({ "n", "x" }, "<leader>ap", function()
  require("sidekick.cli").prompt()
end, { desc = "AI: pick prompt (Sidekick)" })
map("n", "<leader>aq", function()
  require("sidekick.cli").close()
end, { desc = "AI: detach Sidekick CLI" })

-- Native Neovim ACP chat (CodeCompanion: claude_code / antigravity / codex)
map({ "n", "v" }, "<leader>ao", "<cmd>CodeCompanionChat Toggle<cr>", { desc = "AI: ACP chat toggle" })
map({ "n", "v" }, "<leader>aA", "<cmd>CodeCompanionActions<cr>", { desc = "AI: ACP actions / switch agent" })

-- Multi-file diff review for agent edits
map("n", "<leader>gd", "<cmd>DiffviewOpen<cr>", { desc = "Git: diffview open" })
map("n", "<leader>gh", "<cmd>DiffviewFileHistory %<cr>", { desc = "Git: file history" })
map("n", "<leader>gq", "<cmd>DiffviewClose<cr>", { desc = "Git: diffview close" })

-- Reload buffers when an agent edits files from another tmux pane
vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "CursorHold" }, {
  command = "if mode() != 'c' | checktime | endif",
})

-- Lean 4 LSP, Infoview, Unicode input (\alpha -> α), and :Telescope loogle.
-- Uses `lake`/`lean` from PATH (elan or project nix develop shell) so it
-- respects each repo's lean-toolchain instead of forcing one global version.
require("lean").setup({ mappings = true })
