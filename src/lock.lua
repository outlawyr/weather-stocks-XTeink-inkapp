------------------------------------------------------------ screensaver
-- The reader wakes at most an hour apart, so this wakes hourly and goes online only when a slot is due.
function on_load()
  pcall(function() ctx.lock:set_interval(3600) end)
  pcall(function() update(false, 8000, 7000, true, function() pcall(function() ctx:invalidate() end) end) end)
end
function on_draw(_, g)
  draw_all(g)
  if not busy then pcall(function() ctx.lock:done() end) end
end
function on_input() return false end
