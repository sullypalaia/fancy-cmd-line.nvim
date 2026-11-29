local M = {}

local defaults = {}

local config = {}

local opened = false

local cmd_line_popup = require("nui.popup")({
  border = {
    style = "rounded"
  },
  enter = false,
  position = "50%",
  size = { width = 60, height = 1 }
})

function M.open_cmd_line()
  --make sure not to redraw the popup
  if opened then
    return
  end

  opened = true

  --mount the popup
  cmd_line_popup:mount()

  --redraw the screen immediately
  vim.schedule(function() vim.cmd.redraw() end)
end

function M.close_cmd_line()
  if not opened then
    return
  end
  --make sure the window is valid
  if not cmd_line_popup or not vim.api.nvim_win_is_valid(cmd_line_popup.winid) then
    return
  end

  --close the window
  cmd_line_popup:unmount()

  opened = false

  --redraw the screen immediately
  vim.schedule(function() vim.cmd.redraw() end)
end

function M.setup(opts)
  --merge user-defined opts with defaults
  config = vim.tbl_deep_extend("force", defaults, opts or {})

  local ns = vim.api.nvim_create_namespace("facy_cmd_line_ns")

  --listen to cmdline events to open and close the popup
  vim.ui_attach(ns, { ext_cmdline = true },
    function(event, ...)
      if event == "cmdline_show" then
        local content, pos, firstc, prompt, indent = ...

        M.open_cmd_line()

        local chunks = {}
        for _, chunk in ipairs(content) do
          chunks[#chunks + 1] = chunk[2]
        end

        --set the prefix based on the first character of the command line
        local prefix
        if firstc == ":" then
          prefix = "cmd: "
        elseif firstc == "/" then
          prefix = "forward search: "
        else
          prefix = "backward search: "
        end

        vim.api.nvim_buf_set_lines(
          cmd_line_popup.bufnr,
          0,
          -1,
          false,
          { prefix .. table.concat(chunks) }
        )

        --redraw after every text update
        vim.schedule(function()
          vim.cmd.redraw()
        end)
      elseif event == "cmdline_hide" then
        M.close_cmd_line()
      end
    end
  )
end

return M
