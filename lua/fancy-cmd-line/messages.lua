local M = {}

local error_kinds = {
  emsg = true, echoerr = true, lua_error = true, rpc_error = true,
  shell_err = true, shell_ret = true,
}

function M.new(config)
  vim.api.nvim_set_hl(0, "FancyCmdLineText", { fg = "#ffffff", ctermfg = 15, default = true })
  vim.api.nvim_set_hl(0, "FancyCmdLineError", { fg = "#ff5f5f", ctermfg = 203, default = true })
  vim.api.nvim_set_hl(0, "FancyCmdLineInfo", { fg = "#5beb92", ctermfg = 84, default = true })

  local pending, active = {}, nil
  local closed = false
  local show_next

  -- Reserve room for the ellipsis, without splitting UTF-8 characters.
  local function fit_text(text, width, more)
    local result = ""
    text = text:gsub("\t", "    ")
    if not more and vim.fn.strdisplaywidth(text) <= width then return text end
    local suffix = string.rep(".", math.min(3, width))
    for i = 0, vim.fn.strchars(text) - 1 do
      local char = vim.fn.strcharpart(text, i, 1)
      if vim.fn.strdisplaywidth(result .. char) > width - #suffix then break end
      result = result .. char
    end
    return result .. suffix
  end

  -- Like fancy-notifications, force a redraw only while the cmdline is active.
  local function redraw_cmdline()
    if vim.api.nvim_get_mode().mode == "c" then vim.cmd.redraw() end
  end

  local function dimensions()
    local has_status = vim.o.laststatus >= 2 or (vim.o.laststatus == 1 and vim.fn.winnr("$") > 1)
    return math.max(1, math.min(60, vim.o.columns)),
      math.max(1, vim.o.lines - vim.o.cmdheight - (has_status and 1 or 0))
  end

  local function dismiss()
    local item = active
    active = nil -- Invalidates any animation or timeout still waiting to run.
    if not item then return end
    if vim.api.nvim_win_is_valid(item.win) then vim.api.nvim_win_close(item.win, true) end
    if vim.api.nvim_buf_is_valid(item.buf) then vim.api.nvim_buf_delete(item.buf, { force = true }) end
    redraw_cmdline()
  end

  show_next = function()
    if closed or active or #pending == 0 then return end
    local item = table.remove(pending, 1)
    -- Draw the border in the buffer, as fancy-notifications does, so it clips
    -- together with the text while crossing the left edge of the screen.
    item.buf = vim.api.nvim_create_buf(false, true)
    local message_ns = vim.api.nvim_create_namespace("fancy-cmd-line-message-highlight")
    item.win = vim.api.nvim_open_win(item.buf, false, {
      relative = "editor", row = 0, col = 0,
      width = 1, height = 1,
      style = "minimal", border = "none", focusable = false,
      hide = true, noautocmd = true, zindex = 50,
    })
    vim.wo[item.win].wrap = false
    vim.wo[item.win].scrolloff = 0
    vim.wo[item.win].sidescrolloff = 0
    active = item

    local lines, layout_text, layout_width, layout_bottom, layout_highlight
    local function layout(width, bottom)
      if item.text == layout_text and width == layout_width and bottom == layout_bottom
        and item.highlight == layout_highlight then return false end
      local source = vim.split(item.text, "\n", { plain = true })
      local bordered = width >= 3 and bottom >= 3
      local text_width = width - (bordered and 2 or 0)
      local text_height = math.min(#source, bottom - (bordered and 2 or 0))
      lines = bordered and { "╭" .. string.rep("─", width - 2) .. "╮" } or {}
      for i = 1, text_height do
        -- Mark both long lines and omitted lines below the last visible one.
        local text = fit_text(source[i], text_width, i == text_height and #source > text_height)
        lines[#lines + 1] = bordered
          and ("│" .. text .. string.rep(" ", text_width - vim.fn.strdisplaywidth(text)) .. "│") or text
      end
      if bordered then lines[#lines + 1] = "╰" .. string.rep("─", width - 2) .. "╯" end
      vim.bo[item.buf].modifiable = true
      vim.api.nvim_buf_set_lines(item.buf, 0, -1, false, lines)
      vim.bo[item.buf].modifiable = false
      vim.api.nvim_buf_clear_namespace(item.buf, message_ns, 0, -1)
      for row, line in ipairs(lines) do
        local function highlight(first, last, group)
          vim.api.nvim_buf_set_extmark(item.buf, message_ns, row - 1, first, {
            end_col = last, hl_group = group,
          })
        end
        if not bordered then
          highlight(0, #line, "FancyCmdLineText")
        elseif row == 1 or row == #lines then
          highlight(0, #line, item.highlight)
        else
          highlight(0, #"│", item.highlight)
          highlight(#"│", #line - #"│", "FancyCmdLineText")
          highlight(#line - #"│", #line, item.highlight)
        end
      end
      layout_text, layout_width, layout_bottom = item.text, width, bottom
      layout_highlight = item.highlight
      return true
    end

    local previous_row, previous_width, previous_height
    local function render(visible)
      local width, bottom = dimensions()
      local changed = layout(width, bottom)
      local shown = math.floor(width * visible + 0.5)
      local row = bottom - #lines
      if row ~= previous_row or shown ~= previous_width or #lines ~= previous_height then
        if shown == 0 then
          vim.api.nvim_win_set_config(item.win, { hide = true })
        else
          vim.api.nvim_win_set_config(item.win, {
            relative = "editor", row = row, col = 0,
            width = shown, height = #lines, hide = false,
          })
        end
        changed = true
      end
      if changed and shown > 0 then
        -- Show the rightmost columns first: the rest of the window is still
        -- offscreen to the left. Scrolling the view also preserves highlights.
        vim.api.nvim_win_call(item.win, function()
          vim.fn.winrestview({ leftcol = width - shown, topline = 1 })
        end)
      end
      previous_row, previous_width, previous_height = row, shown, #lines
      item.visible = visible
      if changed then redraw_cmdline() end
    end

    -- Match fancy-notifications: one-second slides, 16 ms frames, cubic easing.
    local animation = 0
    local function animate(entering, complete)
      animation = animation + 1
      local version = animation
      item.phase = entering and "entering" or "leaving"
      local from, target = item.visible, entering and 1 or 0
      local duration = 1000
      local started = vim.uv.hrtime()
      local function tick()
        if active ~= item or version ~= animation then return end
        if not vim.api.nvim_win_is_valid(item.win) then
          dismiss()
          show_next()
          return
        end
        local progress = math.min(1, (vim.uv.hrtime() - started) / 1e6 / duration)
        local eased = 1 - (1 - progress) ^ 3
        render(from + (target - from) * eased)
        if progress == 1 then complete() else vim.defer_fn(tick, 16) end
      end
      tick()
    end

    local timeout = 0
    local function hold()
      item.phase = "holding"
      timeout = timeout + 1
      local version = timeout
      -- Timeout counts fully visible time, excluding the entrance and exit.
      vim.defer_fn(function()
        if active ~= item or version ~= timeout then return end
        animate(false, function()
          dismiss()
          show_next()
        end)
      end, config.message_timeout)
    end

    item.refresh = function()
      render(item.visible)
      -- Update in place, rather than closing the window and restarting its slide.
      if item.phase == "holding" then hold()
      elseif item.phase == "leaving" then animate(true, hold) end
    end
    item.resize = function() render(item.visible) end
    render(0)
    animate(true, hold)
  end

  -- Refit even while fully visible, so resizing cannot silently crop a message.
  local resize = vim.api.nvim_create_autocmd("VimResized", {
    callback = function()
      if active and vim.api.nvim_win_is_valid(active.win) then active.resize() end
    end,
  })

  return {
    show = function(content, replace_last, append, kind)
      if closed then return end
      local chunks = {}
      for _, chunk in ipairs(content) do chunks[#chunks + 1] = chunk[2] end
      local text = table.concat(chunks)
      if text == "" then return end
      local highlight = error_kinds[kind] and "FancyCmdLineError" or "FancyCmdLineInfo"

      -- Progress updates and echon modify the latest message instead of queuing
      -- a second notification. Other messages wait their turn.
      local last = pending[#pending] or active
      if last and (replace_last or append) then
        last.text = append and (last.text .. text) or text
        -- Appending ordinary text must not turn an existing error green.
        if not append or last.highlight ~= "FancyCmdLineError" then last.highlight = highlight end
        if last == active then
          if vim.api.nvim_win_is_valid(last.win) then
            last.refresh()
          else
            dismiss()
            table.insert(pending, 1, { text = last.text, highlight = last.highlight })
          end
        end
      else
        pending[#pending + 1] = { text = text, highlight = highlight }
      end
      show_next()
    end,
    close = function()
      if closed then return end
      closed = true
      pending = {}
      dismiss()
      vim.api.nvim_del_autocmd(resize)
    end,
  }
end

return M
