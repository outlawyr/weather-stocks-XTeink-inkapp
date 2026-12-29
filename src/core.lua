-- The place comes from location.txt on the card. These two lines can be changed to suit.
local SLOTS = { 0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22 }   -- update hours, 24-hour clock
local CHART_DAYS = 31

local W, H = 480, 800
local MAX_TRIES = 3           -- per update slot, one try an hour
local EARLY_S = 120           -- the reader can wake a little before the hour
local UA = 'XteinkWeatherStock/0.5'
local DAYS = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }
local MONTHS = { 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec' }
local busy, note = false, nil

local function clip(t, n)      -- at most n characters, never cutting one in half
  local ok, i = pcall(utf8.offset, t, n + 1)
  return ok and i and t:sub(1, i - 1) or t
end

local function read(name)
  local ok, s = pcall(function() return ctx.storage:read(name) end)
  return ok and type(s) == 'string' and s or nil
end
local function write(name, s) pcall(function() ctx.storage:write(name, s) end) end

------------------------------------------------------------ dates
local function day_number(y, m, d)
  if m <= 2 then y, m = y - 1, m + 12 end
  return 365 * y + y // 4 - y // 100 + y // 400 + (153 * (m - 3) + 2) // 5 + d
end
local function from_day_number(n)
  local y = (n * 400) // 146097 + 1
  while day_number(y, 3, 1) > n do y = y - 1 end
  local r = n - day_number(y, 3, 1)
  local mp = (5 * r + 2) // 153
  local d = r - (153 * mp + 2) // 5 + 1
  local m = mp + 3
  if m > 12 then m, y = m - 12, y + 1 end
  return y, m, d
end
local function clock()
  local ok, t = pcall(function() return ctx.clock:now() end)
  if ok and type(t) == 'table' and t.valid ~= false and t.year and t.month and t.day and t.year > 2024 then return t end
end
local function weekday(iso)
  local y, m, d = iso:match('^(%d+)-(%d+)-(%d+)')
  if not y then return '' end
  return DAYS[(day_number(tonumber(y), tonumber(m), tonumber(d)) + 2) % 7 + 1]
end
local function short_date(iso)
  local m, d = iso:match('^%d+-(%d+)-(%d+)')
  return m and (MONTHS[tonumber(m)] .. ' ' .. tonumber(d)) or ''
end

-- The update slot that covers this moment, as a number that grows with time.
local function slot_key(t)
  local dn = day_number(t.year, t.month, t.day)
  local sec = (t.hour or 0) * 3600 + (t.minute or 0) * 60 + (t.second or 0) + EARLY_S
  if sec >= 86400 then dn, sec = dn + 1, sec - 86400 end   -- woke just before midnight
  local n = 0
  for i, h in ipairs(SLOTS) do if sec >= h * 3600 then n = i end end
  if n == 0 then dn, n = dn - 1, #SLOTS end
  return tostring(dn * 100 + n)
end
local function slot_state(key)
  local k, tries, wx, sp = (read('slot2.txt') or ''):match('^(%d+);(%d+);(%d);(%d)')
  if k ~= key then return { tries = 0, wx = false, sp = false } end
  return { tries = tonumber(tries), wx = wx == '1', sp = sp == '1' }
end
local function save_slot(key, s)
  write('slot2.txt', key .. ';' .. s.tries .. ';' .. (s.wx and 1 or 0) .. ';' .. (s.sp and 1 or 0))
end

------------------------------------------------------------ data
local function round(x) return type(x) == 'number' and math.floor(x + 0.5) or nil end

-- location.txt: a town ("Denver, CO"), a postal code, or "latitude, longitude name". A second line
-- with just C gives Celsius and km/h. Returns a table, or nil and what is wrong.
local function location()
  local text = read('location.txt') or read('location.txt.txt')
  if not text then return nil, 'Weather, no location: add location.txt', '' end
  text = text:gsub('^\239\187\191', ''):gsub('\226\136\146', '-'):gsub('\r', '\n'):gsub(';', ' ')
  local lines = {}
  for raw in text:gmatch('[^\n]+') do
    local l = raw:gsub('^%s+', ''):gsub('%s+$', '')
    if l ~= '' then lines[#lines + 1] = l end
  end
  local first = lines[1]
  if not first then return nil, 'Weather, no location: location.txt is empty', '' end
  local loc = { metric = (lines[2] or ''):upper() == 'C', first = first }
  loc.id = first .. (loc.metric and '|C' or '|F')
  local la, lo, name = first:match('^(%-?%d+%.?%d*)%s*,%s*(%-?%d+%.?%d*)%s*(.*)$')
  if la then
    if math.abs(tonumber(la)) > 90 then return nil, 'location.txt: latitude must be -90 to 90', loc.id end
    if math.abs(tonumber(lo)) > 180 then return nil, 'location.txt: longitude must be -180 to 180', loc.id end
    loc.lat, loc.lon, loc.name = la, lo, name ~= '' and name or string.format('%.2f, %.2f', tonumber(la), tonumber(lo))
    return loc
  end
  -- a town found earlier is kept, so it is looked up only once
  local known, plat, plon, pname = (read('place.txt') or ''):match('^([^\n]*)\n([^\n]*)\n([^\n]*)\n([^\n]*)')
  if known == first then loc.lat, loc.lon, loc.name = plat, plon, pname end
  return loc
end
local function lookup_url(loc)
  local q = loc.first:gsub('[^%w%-_%.~]', function(c) return string.format('%%%02X', c:byte()) end)
  return 'https://geocoding-api.open-meteo.com/v1/search?name=' .. q .. '&count=1&language=en&format=json'
end
-- Fills in loc from the reply. loc.missing means the service answered but knows no such place.
local function store_place(loc, body)
  local r = ctx.json:decode(body)
  local hit = type(r.results) == 'table' and r.results[1]
  if not hit then loc.missing = true; error('no place') end
  loc.lat, loc.lon = string.format('%.4f', hit.latitude), string.format('%.4f', hit.longitude)
  loc.name = tostring(hit.name):gsub('[;\n]', ' ')
  write('place.txt', table.concat({ loc.first, loc.lat, loc.lon, loc.name }, '\n') .. '\n')
end

local function weather_url(loc)
  return 'https://api.open-meteo.com/v1/forecast?latitude=' .. loc.lat .. '&longitude=' .. loc.lon ..
    '&current=temperature_2m,apparent_temperature,weather_code,wind_speed_10m' ..
    '&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max' ..
    (loc.metric and '' or '&temperature_unit=fahrenheit&wind_speed_unit=mph') .. '&timezone=auto&forecast_days=4'
end
local function store_weather(loc, body)
  local d = ctx.json:decode(body)
  local c, dd = d.current, d.daily
  if not round(c.temperature_2m) then error('no temperature') end
  local out = { table.concat({ 'now', round(c.temperature_2m), round(c.apparent_temperature) or '',
    round(c.wind_speed_10m) or '', round(c.weather_code) or 3 }, ';') }
  for i, date in ipairs(dd.time) do
    out[#out + 1] = table.concat({ date, round(dd.temperature_2m_max[i]) or '', round(dd.temperature_2m_min[i]) or '',
      round((dd.precipitation_probability_max or {})[i]) or '', round(dd.weather_code[i]) or 3 }, ';')
  end
  local t = clock()
  if t then out[#out + 1] = string.format('at;%d;%d;%d;%d', t.month, t.day, t.hour or 0, t.minute or 0) end
  table.insert(out, 1, 'place;' .. loc.name)
  table.insert(out, 2, 'wind;' .. (loc.metric and 'km/h' or 'mph'))
  write('wx.txt', table.concat(out, '\n'))
end
local function load_weather()
  local s = read('wx.txt')
  if not s then return end
  local f = { days = {} }
  for line in s:gmatch('[^\n]+') do
    local a, b, c, d, e = line:match('^([^;]*);([^;]*);([^;]*);([^;]*);([^;]*)$')
    if a == 'now' then f.temp, f.feels, f.wind, f.code = b, c, d, tonumber(e)
    elseif a == 'at' then f.at = { tonumber(b), tonumber(c), tonumber(d), tonumber(e) }
    elseif line:match('^place;') then f.place = line:sub(7)
    elseif line:match('^wind;') then f.unit = line:sub(6)
    elseif a and a:match('^%d+%-%d+%-%d+$') then f.days[#f.days + 1] = { date = a, hi = b, lo = c, rain = d, code = tonumber(e) } end
  end
  return f.temp and f.place and f or nil   -- a file left by an older version is ignored
end

-- The free FRED API key: 32 letters and digits, saved in fredkey.txt in this app's files folder on the
-- card (XTApps/wxmarket/files). Windows can hide a doubled .txt ending, so that name works too.
local function fred_key()
  local text = read('fredkey.txt') or read('fredkey.txt.txt')
  if not text then return end
  for w in text:gmatch('%w+') do if #w == 32 then return w:lower() end end
  return nil, 'fredkey.txt has no 32-character key'
end
local function market_url(t, key)
  local y, m, d = from_day_number(day_number(t.year, t.month, t.day) - CHART_DAYS)
  return string.format('https://api.stlouisfed.org/fred/series/observations?series_id=SP500&file_type=json&observation_start=%04d-%02d-%02d&api_key=%s', y, m, d, key)
end
local function parse_market(s)
  local rows = {}
  for date, v in (s or ''):gmatch('(%d%d%d%d%-%d%d%-%d%d),([%d%.]+)') do
    v = tonumber(v)
    if v then rows[#rows + 1] = { date = date, v = v } end   -- market holidays are blank and skipped
  end
  return rows
end
local function store_market(body)
  body = body:gsub('"date"%s*:%s*"([%d%-]+)"%s*,%s*"value"%s*:%s*"([%d%.]+)"', '%1,%2')   -- the API's JSON, as CSV pairs
  local rows, out = parse_market(body), {}
  if #rows < 2 then error('no prices') end
  for i, r in ipairs(rows) do out[i] = r.date .. ',' .. string.format('%.2f', r.v) end
  write('sp.txt', table.concat(out, '\n'))
end

-- One request at a time: the weather, then the prices. done() runs once at the end.
local function get(url, headers, timeout, store, finish)
  local tries = 0
  local function start()
    local ok, job, err = pcall(function()
      return ctx.net:request({ url = url, method = 'GET', headers = headers, timeout_ms = timeout },
        function(_, r)
          local good, why = false, nil
          if type(r) ~= 'table' or r.ok == false or type(r.body) ~= 'string' then
            why = type(r) == 'table' and (tostring(r.err or 'HTTP') .. ' ' .. tostring(r.status or '')) or 'no reply'
          elseif (tonumber(r.status) or 200) ~= 200 then why = 'HTTP ' .. tostring(r.status)
          else
            local oks, e = pcall(store, r.body)
            good, why = oks, not oks and 'unreadable reply' or nil
          end
          finish(good, why)
        end)
    end)
    if ok and job then return end
    if ok and err == 'busy' and tries < 10 then
      tries = tries + 1
      if ctx:after(300, start) then return end
    end
    finish(false, tostring(ok and err or job))
  end
  start()
end

local GAP_MS = 1500           -- rest between downloads, so the last connection can close
local function later(f)
  local ok, h = pcall(function() return ctx:after(GAP_MS, f) end)
  if not (ok and h) then f() end
end

local function add_note(x) note = (note and note .. '. ' or '') .. x end

-- Brings the data up to date: finds the place if location.txt is new, then the weather, then the prices.
-- brief is for the lock screen, whose session is short: a place lookup leaves the prices for the next wake.
local function update(force, wx_ms, sp_ms, brief, done)
  local t = clock()
  if busy then return false end
  if not t then note = 'Set the clock on the reader first'; return false end
  if not ctx.net then note = 'No network'; return false end
  local loc, bad, id = location()
  id = loc and loc.id or id
  local fkey, badkey = fred_key()
  local key = slot_key(t)
  local s = slot_state(key)
  if force then s = { tries = 0, wx = false, sp = false } end
  if read('place_seen.txt') ~= id then     -- location.txt changed: fetch now, whatever the hour
    write('place_seen.txt', id)
    s.tries, s.wx = 0, false
  end
  note = nil
  if bad then add_note(bad) end
  if not fkey then add_note(badkey or 'S&P, no key: add fredkey.txt') end
  local need_wx, need_sp = loc and not s.wx, fkey and not s.sp
  if not (need_wx or need_sp) or s.tries >= MAX_TRIES then return false end
  s.tries = s.tries + 1
  save_slot(key, s)          -- counted first, so a session cut short still counts
  busy = true
  local headers, looked = { ['User-Agent'] = UA }, false
  local function finish() busy = false; done() end
  local function market()
    if not need_sp or (brief and looked) then return finish() end
    local first
    local function try(last)
      get(market_url(t, fkey), headers, sp_ms, store_market, function(ok, why)
        if not ok and not last then first = tostring(why); return later(function() try(true) end) end
        if not ok then add_note('S&P with key: ' .. first .. ' / ' .. tostring(why)) end
        s.sp = ok; save_slot(key, s)
        finish()
      end)
    end
    try(false)
  end
  local function weather()
    get(weather_url(loc), headers, wx_ms, function(body) store_weather(loc, body) end, function(ok, why)
      s.wx = ok; save_slot(key, s)
      if not ok then add_note('Weather download failed: ' .. tostring(why)) end
      if need_sp and not (brief and looked) then later(market) else finish() end
    end)
  end
  if not need_wx then market()
  elseif loc.lat then weather()
  else
    looked = true
    get(lookup_url(loc), headers, wx_ms, function(body) store_place(loc, body) end, function(ok, why)
      if ok then return later(weather) end
      add_note(loc.missing and ('location.txt: no place called ' .. clip(loc.first, 20)) or ('Place lookup failed: ' .. tostring(why)))
      if need_sp then later(market) else finish() end
    end)
  end
  return true
end

------------------------------------------------------------ drawing
local function font(name) local ok, f = pcall(function() return ctx.fonts[name] end); return ok and f or nil end
-- Large numerals as filled rectangles (width, then x,y,w,h ...), since the reader's fonts stop at a small size.
local BIG = {
  ['0'] = { 74, '31,0,12,2 25,2,24,2 22,4,30,2 19,6,36,2 17,8,39,2 16,10,15,2 43,10,15,2 14,12,14,2 46,12,13,2 13,14,13,2 48,14,12,2 12,16,12,2 49,16,12,2 12,18,11,2 50,18,12,2 11,20,12,2 51,20,12,2 10,22,12,2 52,22,12,2 10,24,11,2 53,24,11,4 9,26,12,2 9,28,11,4 53,28,12,2 54,30,11,4 8,32,12,4 54,34,12,6 8,36,11,18 55,40,11,10 54,50,12,6 8,54,12,4 54,56,11,4 9,58,11,4 53,60,12,2 9,62,12,2 53,62,11,4 10,64,11,2 10,66,12,2 52,66,12,2 11,68,12,2 51,68,12,2 12,70,11,2 50,70,12,2 12,72,12,2 49,72,12,2 13,74,13,2 48,74,12,2 14,76,14,2 46,76,13,2 16,78,15,2 43,78,15,2 17,80,39,2 19,82,36,2 22,84,30,2 25,86,24,2 31,88,12,2' },
  ['1'] = { 74, '30,2,14,2 20,4,24,2 13,6,31,6 13,12,13,2 33,12,11,66 13,14,3,2 14,78,49,10' },
  ['2'] = { 74, '27,0,13,2 18,2,29,2 13,4,38,2 9,6,45,2 9,8,47,2 9,10,15,2 41,10,17,2 9,12,10,2 44,12,15,2 9,14,6,2 46,14,14,2 9,16,3,2 48,16,13,2 49,18,12,2 50,20,11,2 50,22,12,6 50,28,11,2 49,30,12,2 48,32,13,2 47,34,13,2 46,36,13,2 45,38,13,2 43,40,14,2 42,42,13,2 40,44,14,2 38,46,14,2 36,48,14,2 35,50,14,2 33,52,14,2 31,54,14,2 29,56,14,2 27,58,14,2 25,60,14,2 23,62,14,2 21,64,14,2 19,66,14,2 17,68,14,2 16,70,14,2 14,72,14,2 12,74,14,2 10,76,14,2 8,78,54,10' },
  ['3'] = { 74, '27,0,15,2 17,2,32,2 11,4,42,2 11,6,45,2 11,8,47,2 11,10,11,2 42,10,17,2 11,12,5,2 46,12,14,2 48,14,13,2 50,16,12,4 51,20,12,4 51,24,11,4 50,28,12,2 49,30,12,2 48,32,12,2 45,34,13,2 39,36,17,2 23,38,31,2 23,40,26,2 23,42,29,2 23,44,32,2 39,46,19,2 45,48,15,2 48,50,13,2 50,52,12,2 51,54,12,2 52,56,12,2 53,58,11,2 53,60,12,4 53,64,11,4 52,68,12,2 51,70,13,2 50,72,13,2 9,74,1,2 49,74,13,2 9,76,5,2 46,76,15,2 9,78,11,2 42,78,17,2 9,80,49,2 9,82,46,2 9,84,43,2 14,86,34,2 24,88,16,2' },
  ['4'] = { 74, '40,2,15,2 39,4,16,2 38,6,17,2 37,8,18,2 35,10,20,2 34,12,21,2 33,14,9,2 44,14,11,44 31,16,10,2 30,18,10,2 29,20,10,2 27,22,10,2 26,24,10,2 25,26,10,2 23,28,11,2 22,30,10,2 21,32,10,2 20,34,10,2 18,36,11,2 17,38,10,2 16,40,10,2 14,42,11,2 13,44,11,2 12,46,10,2 10,48,11,2 9,50,11,2 8,52,10,2 7,54,10,2 6,56,10,2 6,58,61,10 44,68,11,20' },
  ['5'] = { 74, '12,2,46,10 12,12,11,20 12,32,32,2 12,34,37,2 12,36,41,2 12,38,43,2 12,40,13,2 36,40,21,2 12,42,5,2 42,42,17,2 45,44,15,2 47,46,14,2 49,48,13,2 50,50,12,2 51,52,12,2 52,54,11,2 52,56,12,8 52,64,11,2 51,66,12,4 50,70,12,2 48,72,13,2 9,74,2,2 47,74,14,2 9,76,6,2 44,76,15,2 9,78,12,2 40,78,18,2 9,80,47,2 9,82,45,2 9,84,42,2 14,86,33,2 24,88,15,2' },
  ['6'] = { 74, '37,0,13,2 30,2,29,2 26,4,35,2 23,6,38,2 21,8,40,2 19,10,16,2 54,10,7,2 17,12,14,2 60,12,1,2 16,14,12,2 15,16,12,2 13,18,12,2 13,20,11,2 12,22,11,2 11,24,11,2 10,26,12,2 10,28,11,2 9,30,12,2 34,30,11,2 9,32,11,4 28,32,24,2 25,34,30,2 8,36,12,4 23,36,35,2 21,38,39,2 8,40,23,2 45,40,16,2 8,42,20,2 48,42,15,2 8,44,18,2 50,44,14,2 8,46,17,2 52,46,12,2 8,48,16,2 53,48,12,2 8,50,15,2 54,50,12,4 8,52,14,4 55,54,11,4 9,56,13,6 55,58,12,4 10,62,12,4 55,62,11,4 11,66,11,2 54,66,12,4 11,68,12,2 12,70,12,2 53,70,12,2 13,72,12,2 52,72,12,2 14,74,12,2 50,74,13,2 15,76,13,2 48,76,14,2 16,78,15,2 45,78,16,2 18,80,41,2 20,82,37,2 23,84,32,2 26,86,25,2 32,88,13,2' },
  ['7'] = { 74, '9,2,55,6 9,8,54,4 49,12,13,2 49,14,12,2 48,16,12,2 47,18,13,2 46,20,13,2 46,22,12,2 45,24,12,2 44,26,12,2 43,28,13,2 43,30,12,2 42,32,12,2 41,34,12,2 40,36,13,2 40,38,12,2 39,40,12,2 38,42,12,2 37,44,13,2 37,46,12,2 36,48,12,2 35,50,12,2 34,52,12,4 33,56,12,2 32,58,12,2 31,60,12,2 30,62,13,2 30,64,12,2 29,66,12,2 28,68,12,2 27,70,13,2 27,72,12,2 26,74,12,2 25,76,12,2 24,78,13,2 24,80,12,2 23,82,12,2 22,84,12,2 21,86,12,2' },
  ['8'] = { 74, '30,0,14,2 23,2,28,2 19,4,36,2 17,6,40,2 15,8,44,2 13,10,16,2 44,10,17,2 12,12,14,2 48,12,14,2 11,14,13,2 50,14,13,2 11,16,12,2 51,16,12,2 10,18,12,4 52,18,12,10 10,22,11,4 10,26,12,2 11,28,11,2 52,28,11,2 11,30,12,2 51,30,11,2 12,32,12,2 50,32,12,2 13,34,13,2 48,34,12,2 15,36,14,2 45,36,14,2 18,38,38,2 21,40,32,2 24,42,26,2 19,44,36,2 16,46,42,2 14,48,15,2 45,48,15,2 12,50,13,2 49,50,13,2 11,52,12,2 51,52,12,2 10,54,12,2 52,54,12,2 9,56,12,2 53,56,12,2 8,58,12,4 54,58,11,2 54,60,12,10 8,62,11,4 8,66,12,4 9,70,12,2 53,70,12,2 9,72,13,2 52,72,13,2 10,74,13,2 51,74,13,2 11,76,14,2 49,76,14,2 12,78,17,2 45,78,17,2 13,80,47,2 15,82,43,2 18,84,38,2 22,86,30,2 29,88,15,2' },
  ['9'] = { 74, '29,0,12,2 23,2,25,2 19,4,32,2 17,6,37,2 15,8,41,2 13,10,16,2 42,10,15,2 12,12,13,2 46,12,13,2 10,14,13,2 48,14,12,2 10,16,12,2 49,16,12,2 9,18,12,2 50,18,12,2 8,20,12,4 51,20,11,2 51,22,12,2 8,24,11,2 52,24,12,6 7,26,12,8 52,30,13,6 8,34,11,2 8,36,12,4 51,36,14,2 51,38,15,2 9,40,12,2 50,40,16,2 9,42,13,2 49,42,17,2 10,44,13,2 48,44,18,2 11,46,14,2 46,46,20,2 13,48,16,2 43,48,23,2 14,50,39,2 54,50,11,6 16,52,35,2 19,54,30,2 22,56,24,2 53,56,12,2 28,58,12,2 53,58,11,4 52,62,11,2 51,64,12,2 51,66,11,2 50,68,11,2 49,70,11,2 47,72,12,2 45,74,13,2 13,76,1,2 43,76,14,2 13,78,7,2 39,78,16,2 13,80,40,2 13,82,38,2 13,84,35,2 14,86,30,2 23,88,14,2' },
  ['-'] = { 42, '6,52,30,8' },
}
local BIG_GAP = 2
local function big_number(g, s, x, y)
  for ch in s:gmatch('.') do
    local d = BIG[ch]
    if d then
      for a, b, w, h in d[2]:gmatch('(%d+),(%d+),(%d+),(%d+)') do
        g:rect(x + math.tointeger(tonumber(a)), y + math.tointeger(tonumber(b)), math.tointeger(tonumber(w)), math.tointeger(tonumber(h)), { fill = true })
      end
      x = x + d[1] + BIG_GAP
    end
  end
  for k = 0, 4 do g:circle(x + 14, y + 13, 12 - k) end   -- degree sign
end
local function sky(code)
  code = code or 3
  if code <= 1 then return 'sun', 'Clear' end
  if code == 2 then return 'partly', 'Partly cloudy' end
  if code == 3 then return 'cloud', 'Overcast' end
  if code <= 48 then return 'fog', 'Fog' end
  if code <= 57 then return 'rain', 'Drizzle' end
  if code <= 67 then return 'rain', 'Rain' end
  if code <= 77 then return 'snow', 'Snow' end
  if code <= 82 then return 'rain', 'Showers' end
  if code <= 86 then return 'snow', 'Snow showers' end
  return 'storm', 'Thunderstorm'
end
local function fl(x) return math.floor(x + 0.5) end
local function thick(g, x1, y1, x2, y2)
  x1, y1, x2, y2 = fl(x1), fl(y1), fl(x2), fl(y2)
  g:line(x1, y1, x2, y2); g:line(x1, y1 + 1, x2, y2 + 1); g:line(x1 + 1, y1, x2 + 1, y2)
end
local function sun(g, cx, cy, r)
  for k = 0, 2 do g:circle(fl(cx), fl(cy), fl(r) - k) end
  for k = 0, 7 do
    local a = k * math.pi / 4
    thick(g, cx + math.cos(a) * r * 1.4, cy + math.sin(a) * r * 1.4, cx + math.cos(a) * r * 1.9, cy + math.sin(a) * r * 1.9)
  end
end
-- Cloud outline sampled from three bumps on a flat base, inside a box w wide at x, y.
local function cloud(g, x, y, w)
  local bumps = { { 0.22, 0.42, 0.18 }, { 0.48, 0.28, 0.26 }, { 0.78, 0.40, 0.20 } }
  local base, px, py = y + 0.6 * w, nil, nil
  for i = 0, 24 do
    local u = 0.04 + i / 24 * 0.94
    local top = 0.6
    for _, b in ipairs(bumps) do
      local q = b[3] * b[3] - (u - b[1]) * (u - b[1])
      if q > 0 then top = math.min(top, b[2] - math.sqrt(q)) end
    end
    local nx, ny = x + u * w, y + top * w
    if px then thick(g, px, py, nx, ny) else thick(g, nx, base, nx, ny) end
    px, py = nx, ny
  end
  thick(g, px, py, px, base)
  thick(g, x + 0.04 * w, base, px, base)
end
local function icon(g, kind, x, y, s)
  if kind == 'sun' then return sun(g, x + s / 2, y + s / 2, s * 0.24) end
  if kind == 'partly' then sun(g, x + s * 0.3, y + s * 0.22, s * 0.11); return cloud(g, x + s * 0.12, y + s * 0.38, s * 0.85) end
  if kind == 'cloud' then return cloud(g, x, y + s * 0.18, s) end
  if kind == 'fog' then
    for k = 0, 4 do local dx = (k % 2) * s * 0.1; thick(g, x + s * 0.1 + dx, y + s * (0.22 + k * 0.14), x + s * 0.8 + dx, y + s * (0.22 + k * 0.14)) end
    return
  end
  cloud(g, x, y, s)
  for k = 0, 2 do
    local px, py = x + s * (0.28 + k * 0.23), y + s * 0.7
    if kind == 'snow' then
      local r = s * 0.06
      thick(g, px - r, py + r, px + r, py + r); thick(g, px, py, px, py + 2 * r)
    elseif kind == 'rain' then thick(g, px, py, px - s * 0.06, py + s * 0.18) end
  end
  if kind == 'storm' then
    thick(g, x + s * 0.55, y + s * 0.66, x + s * 0.43, y + s * 0.8)
    thick(g, x + s * 0.43, y + s * 0.8, x + s * 0.57, y + s * 0.8)
    thick(g, x + s * 0.57, y + s * 0.8, x + s * 0.45, y + s * 0.96)
  end
end
local function commas(v)
  local s = string.format('%.0f', v)
  return (s:reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', ''))
end
local function signed(p) return string.format('%s%.1f%%', p >= 0 and '+' or '-', math.abs(p)) end

local function draw_weather(g)
  local L, M, S = font('large'), font('medium'), font('small')
  local f = load_weather()
  if not f then
    local loc = location()
    g:text(24, 18, loc and 'No weather yet' or 'Set your location', { font = L })
    if loc then g:text(24, 80, 'Place: ' .. clip(loc.first, 24), { font = M })
    else
      for i, l in ipairs({ '1. On a computer, make a text file', '    with your town, like: Denver, CO', '2. Save it as location.txt',
        '3. Put it on the SD card in', '    XTApps/wxmarket/files', '4. Open this app and press OK' }) do
        g:text(24, 60 + i * 38, l, { font = S })
      end
    end
    return
  end
  g:text(24, 18, clip(f.place, 22), { font = L })
  local kind, words = sky(f.code)
  if f.days[1] then g:text(24, 60, weekday(f.days[1].date) .. ', ' .. short_date(f.days[1].date), { font = S }) end
  big_number(g, f.temp, 22, 104)
  icon(g, kind, 290, 60, 150)
  g:text(24, 214, words, { font = L })
  g:text(24, 258, 'Feels ' .. f.feels .. '°   Wind ' .. f.wind .. ' ' .. (f.unit or 'mph'), { font = M })
  g:line(24, 304, W - 24, 304)
  for i = 1, 3 do
    local d = f.days[i]
    if d then
      local cx = 96 + (i - 1) * 144
      g:text(cx, 314, i == 1 and 'Today' or weekday(d.date):sub(1, 3), { font = M, align = 'center' })
      icon(g, (sky(d.code)), cx - 32, 350, 64)
      g:text(cx, 420, d.hi .. '° / ' .. d.lo .. '°', { font = M, align = 'center' })
      if d.rain ~= '' then g:text(cx, 452, d.rain .. '% precip', { font = S, align = 'center' }) end
    end
  end
  return f
end

local function draw_market(g)
  local L, M, S = font('large'), font('medium'), font('small')
  g:line(24, 488, W - 24, 488)
  local rows = parse_market(read('sp.txt'))
  local n = #rows
  if n < 2 then g:text(24, 500, 'S&P 500', { font = L }); g:text(24, 600, 'No prices yet', { font = M }); return end
  local last = rows[n]
  g:text(24, 498, 'S&P 500  ' .. commas(last.v), { font = L })
  g:text(24, 540, 'Day ' .. signed((last.v / rows[n - 1].v - 1) * 100) .. '   Month ' .. signed((last.v / rows[1].v - 1) * 100), { font = M })
  local lo, hi = rows[1].v, rows[1].v
  for _, r in ipairs(rows) do lo, hi = math.min(lo, r.v), math.max(hi, r.v) end
  local x0, x1, y0, y1 = 24, 396, 590, 726
  local span = hi > lo and hi - lo or 1
  local function px(i) return x0 + (i - 1) / (n - 1) * (x1 - x0) end
  local function py(v) return y1 - (v - lo) / span * (y1 - y0) end
  for x = x0, x1, 12 do g:line(x, y0, x + 4, y0); g:line(x, y1, x + 4, y1) end
  for i = 2, n do thick(g, px(i - 1), py(rows[i - 1].v), px(i), py(rows[i].v)) end
  g:circle(fl(px(n)), fl(py(last.v)), 4); g:circle(fl(px(n)), fl(py(last.v)), 5)
  g:text(406, y0 - 10, commas(hi), { font = S })
  g:text(406, y1 - 10, commas(lo), { font = S })
  g:text(x0, 734, short_date(rows[1].date), { font = S })
  g:text(x1 - 28, 734, short_date(last.date), { font = S, align = 'center' })
end

local function draw_all(g, footer)
  local ok, e = pcall(function()
    g:clear(0)
    local f = draw_weather(g)
    draw_market(g)
    local a = f and f.at
    local at = a and string.format('Updated %s %d, %d:%02d %s', MONTHS[a[1]], a[2], (a[3] + 11) % 12 + 1, a[4], a[3] < 12 and 'AM' or 'PM')
    g:text(24, 768, clip(footer or at or '', 46), { font = font('small') })
  end)
  if not ok then pcall(function() g:text(10, 770, 'error: ' .. tostring(e):sub(-50)) end) end
end
