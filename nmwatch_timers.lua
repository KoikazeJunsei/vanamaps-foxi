-- XIFO_NMWATCH: live NM timers inside VanaMaps, fed by the server's !nmwatch command
-- (server\modules\custom\late\nmwatch.lua). The [NM-WATCH] chat lines are dropped at the packet;
-- the live timer is shown only on the Monsters tab's selected monster page while the map is open.
local M = {}
local MARK = '[NM-WATCH] '
local ASK  = '!nmwatch'
local EVERY, SLOW = 20, 120

local S = { zone = nil, rows = {}, by = {}, got = 0, pending = nil, next_ask = 0, unanswered = 0, hide_until = 0,
            focus_until = 0, focus_name = nil, focus_zone = nil, focus_key = nil }

local function clock() return os.clock() end
local function norm(s) return tostring(s or ''):gsub('_', ' '):gsub('%s+', ' '):lower() end
local function ago(secs)
    secs = math.max(0, math.floor(secs))
    if secs < 60 then return 'just now' end
    if secs < 3600 then return ('%d min'):format(math.floor(secs / 60)) end
    return ('%dh %02dm'):format(math.floor(secs / 3600), math.floor(secs / 60) % 60)
end

local function left_text(secs)
    secs = math.max(0, math.floor(secs))
    if secs >= 3600 then return ('%d:%02d:%02d'):format(math.floor(secs / 3600), math.floor(secs / 60) % 60, secs % 60) end
    return ('%d:%02d'):format(math.floor(secs / 60), secs % 60)
end

function M.reset()
    S.zone, S.rows, S.by, S.got, S.pending = nil, {}, {}, 0, nil
    S.next_ask, S.unanswered, S.hide_until = 0, 0, 0
    S.focus_until, S.focus_name, S.focus_zone, S.focus_key = 0, nil, nil, nil
end

function M.zone_changed()
    S.zone, S.rows, S.by, S.got, S.pending = nil, {}, {}, 0, nil
    S.next_ask, S.unanswered = clock() + 5, 0
    S.focus_until = 0
end

-- The Monsters tab's selected NM page calls this every frame it is on screen. Without that
-- (map closed, another tab, no NM selected) nothing is polled and no timer is shown anywhere.
function M.focus(name, zone_name)
    if name == nil or zone_name == nil then
        S.focus_until = 0
        return
    end
    local t = clock()
    local key = norm(zone_name) .. '|' .. norm(name)
    if S.focus_key ~= key then
        S.focus_key = key
        S.focus_name, S.focus_zone = name, zone_name
        if S.zone == nil or norm(S.zone) ~= norm(zone_name) or S.by[norm(name)] == nil then
            S.next_ask = 0 -- we have no answer for this NM yet: ask on the next update
        end
    end
    S.focus_until = t + 1.0
end

function M.ask()
    S.hide_until = clock() + 5
    S.unanswered = S.unanswered + 1
    pcall(vana.chat.run, ASK)
end

function M.update(C)
    local t = clock()
    if t > S.focus_until then return end
    if t < S.next_ask then return end
    local ok, id, zone = pcall(function () return vana.game.self() end)
    if not ok then return end
    if type(id) == 'table' then id, zone = id.id, id.zone end
    if id == nil or id == 0 or zone == nil or zone == 0 then return end
    S.next_ask = t + ((S.unanswered >= 3) and SLOW or EVERY)
    M.ask()
end

local function feed(text)
    local at = text:find(MARK, 1, true)
    if not at then return false end
    local body = text:sub(at + #MARK):gsub('[%c]+$', '')
    local p = {}
    for part in (body .. '|'):gmatch('(.-)|') do p[#p + 1] = part end
    local kind = p[1]
    if kind == 'z' then
        S.pending = { zone = p[2], rows = {} }
    elseif kind == 'n' and S.pending then
        S.pending.rows[#S.pending.rows + 1] = { name = p[2], state = p[3], secs = tonumber(p[4]) or 0, chance = tonumber(p[5]) or 0 }
    elseif kind == 'e' and S.pending then
        S.zone, S.rows, S.got = S.pending.zone, S.pending.rows, os.time()
        S.by = {}
        for _, r in ipairs(S.rows) do
            local k = norm(r.name)
            local had = S.by[k]
            if had == nil then S.by[k] = r
            elseif (r.state == 'up' and had.state ~= 'up') then S.by[k] = r end
        end
        S.pending, S.unanswered = nil, 0
    end
    return true
end

function M.on_text(e)
    local text = e.message_modified or e.message or ''
    if type(text) ~= 'string' then return end
    if text:find(MARK, 1, true) then
        e.blocked = true
        e.message_modified = ''
        feed(text)
        return true
    elseif text:find(ASK, 1, true) or (clock() < S.hide_until and text:match('A command error occurred')) then
        e.blocked = true
        e.message_modified = ''
        return true
    end
end

-- Packet-level hiding: a chat packet (0x017) carrying an NM-WATCH line is dropped before it
-- reaches the chat log, and still parsed here so the map can show it when asked.
function M.on_packet(data)
    if type(data) ~= 'string' then return false end
    local line = data:sub(0x18)
    if not line:find(MARK, 1, true) then return false end
    feed(line)
    return true
end

local COL = { up = '#5EE39A', timer = '#FFE066', cd = '#FFA666', open = '#99D9FF' }
function M.colour(kind) return COL[kind] or '#C9D1E0' end

function M.status(name, zone_name)
    if S.zone == nil or name == nil then return nil end
    if zone_name ~= nil and norm(zone_name) ~= norm(S.zone) then return nil end
    local r = S.by[norm(name)]
    if r == nil then return nil end
    local elapsed = math.max(0, os.time() - S.got)
    if r.state == 'up' then
        return 'UP  ' .. ago(r.secs + elapsed), 'up'
    elseif r.state == 'timer' then
        local left = r.secs - elapsed
        if left <= 0 then return 'due now', 'timer' end
        return 'pops in ' .. left_text(left), 'timer'
    elseif r.state == 'cd' then
        local left = r.secs - elapsed
        if left <= 0 then return ('window open  %s%%'):format(tostring(r.chance)), 'open' end
        return 'window in ' .. left_text(left), 'cd'
    end
    return ('window open  %s%%'):format(tostring(r.chance)), 'open'
end

function M.count() return #S.rows end

return M
