------------------------------------------------------------ app
local function refresh() pcall(function() ctx:invalidate() end) end
local function is_on()
  local ok, v = pcall(function() return ctx.lockscreen:is_default() end)
  return ok and v == true
end
function on_load() update(false, 20000, 20000, false, refresh) end
function on_resume() refresh() end
function on_draw(_, g)
  draw_all(g, busy and 'Updating...' or note or ('OK: update   Any arrow: screensaver ' .. (is_on() and 'off' or 'on')))
end
function on_input(_, ev)
  if type(ev) ~= 'table' or ev.type ~= 'key' then return false end
  if ev.key == 'back' then
    if ev.phase == 'up' then pcall(function() ctx:quit() end) end
    return true
  end
  if ev.phase ~= 'down' then return false end
  if ev.key == 'ok' then update(true, 20000, 20000, false, refresh); refresh(); return true end
  if ev.key == 'up' or ev.key == 'down' or ev.key == 'left' or ev.key == 'right' then
    local on = is_on()
    local ok = pcall(function()
      if on then ctx.lockscreen:clear_default() else ctx.lockscreen:set_default() end
    end)
    note = not ok and 'This firmware refused the screensaver' or nil
    refresh(); return true
  end
  return false
end
