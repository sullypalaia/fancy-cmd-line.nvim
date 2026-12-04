local M = {}

local defaults = {
  animation_duration = 200, -- animation duration in ms
  animation_offset = 2,
  message_timeout = 3000,   -- time messages stay visible after sliding in, in ms
  color = "#5beb92",
  border_style = "rounded",
}

local config = vim.deepcopy(defaults)

-- make sure the popup is only opened once at a time
local opened = false

local bounce = nil

local last_cmdline = nil
local messages = nil


local function move_bounce(animation, offset)
  -- Terminal windows move in whole cells; fractional rows are rounded down.
  local row = math.max(0, animation.row + math.floor(offset + 0.5))
  if row == animation.current_row then
    return false
  end

  vim.api.nvim_win_set_config(animation.win, {
    relative = animation.relative,
    win = animation.parent,
    row = row,
    col = animation.col,
  })
  animation.current_row = row
  return true
end

local function stop_bounce(settle)
  local animation = bounce
  bounce = nil

  if settle and animation and vim.api.nvim_win_is_valid(animation.win) then
    move_bounce(animation, 0)
  end
end

local function start_bounce()
  local duration = config.animation_duration
  if duration == 0 then
    return
  end

  local win = cmd_line_popup.winid
  local position = vim.api.nvim_win_get_config(win)
  local animation = {
    win = win,
    row = position.row,
    col = position.col,
    relative = position.relative,
    parent = position.win,
  }
  bounce = animation

  local started_at = vim.uv.hrtime()
  move_bounce(animation, config.animation_offset)

  -- Ease both ends of each movement instead of jumping between fixed rows.
  local function smoothstep(t)
    return t * t * (3 - 2 * t)
  end

  local function tick()
    if bounce ~= animation or not opened or not vim.api.nvim_win_is_valid(win) then
      return
    end

    local elapsed = (vim.uv.hrtime() - started_at) / 1e6
    local progress = math.min(elapsed / duration, 1)
    -- Round a shallow overshoot to one row without lingering there.
    local overshoot = 0.65
    local offset
    if progress < 0.65 then
      offset = 2 - (2 + overshoot) * smoothstep(progress / 0.65)
    else
      offset = -overshoot + overshoot * smoothstep((progress - 0.65) / 0.35)
    end
    local moved = move_bounce(animation, progress == 1 and 0 or offset)

    if progress < 1 then
      vim.defer_fn(tick, math.min(16, math.ceil(duration - elapsed)))
    else
      bounce = nil
    end

    -- Repaint changed rows even when the command line is idle.
    if moved then
      vim.cmd.redraw()
    end
  end

  vim.defer_fn(tick, math.min(16, math.ceil(duration)))
end

function M.open_cmd_line()
  --make sure not to redraw the popup
  if opened then
    return
  end

  --show the popup
  cmd_line_popup:show()

  opened = true
  start_bounce()

  --redraw the screen immediately
  vim.schedule(function() vim.cmd.redraw() end)
end

function M.close_cmd_line()
  stop_bounce(false)
  last_cmdline = nil
  if not opened then
    return
  end
  --make sure the window is valid
  if not cmd_line_popup.winid or not vim.api.nvim_win_is_valid(cmd_line_popup.winid) then
    opened = false
    return
  end

  --close the window
  cmd_line_popup:hide()

  opened = false

  --redraw the screen immediately
  vim.schedule(function() vim.cmd.redraw() end)
end

function M.setup(opts)
  --merge user-defined opts with defaults
  config = vim.tbl_deep_extend("force", defaults, opts or {})
  assert(
    type(config.animation_duration) == "number"
    and config.animation_duration >= 0
    and config.animation_duration < math.huge,
    "animation_duration must be a non-negative finite number of milliseconds"
  )
  assert(
    type(config.message_timeout) == "number"
    and config.message_timeout >= 0
    and config.message_timeout < math.huge,
    "message_timeout must be a non-negative finite number of milliseconds"
  )

  -- Dispose of old message windows and timers if setup is called again.
  if messages then messages.close() end
  messages = require("fancy-cmd-line.messages").new(config)

  --set the color of the border for the popup
  vim.api.nvim_set_hl(0, "BorderColor", { fg = config.color })

  cmd_line_popup = require("nui.popup")({
    border = {
      style = config.border_style
    },
    enter = false,
    position = "50%",
    size = { width = 60, height = 1 },
    win_options = {
      winhighlight = "Normal:Normal,FloatBorder:BorderColor"
    }
  })

  local ns = vim.api.nvim_create_namespace("facy_cmd_line_ns")

  --listen to message events
  vim.ui_attach(ns, { ext_messages = true },
    function(event, ...)
      if event == "cmdline_show" then
        local content, pos, firstc, prompt, indent = ...

        local chunks = {}
        for _, chunk in ipairs(content) do
          chunks[#chunks + 1] = chunk[2]
        end

        local text = table.concat(chunks)
        if opened and text ~= last_cmdline then
          -- Typing takes priority over the opening animation.
          stop_bounce(true)
        end
        last_cmdline = text

        M.open_cmd_line()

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
          { prefix .. text }
        )

        --redraw after every text update
        vim.schedule(function()
          vim.cmd.redraw()
        end)
      elseif event == "cmdline_hide" then
        M.close_cmd_line()
      elseif event == "msg_show" then
        local kind, content, replace_last, history, append = ...
        -- Internal messages can arrive in fast events; render on the main loop.
        local current_messages = messages
        vim.schedule(function()
          current_messages.show(content, replace_last, append, kind)
        end)
        return true
      end
    end
  )
end

return M
