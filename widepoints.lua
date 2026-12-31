-- XIFO_WIDE_NPC: non-monster Wide Scan points on VanaMaps.
--
-- The game's Wide Scan answers an outgoing 0x00F4 (flags = 1) with:
--   0x00F6  list start / end   (u32 Type at 0x04: 1 = start, 2 = end)
--   0x00F4  one entry          (u16 Index at 0x04, u8 Level at 0x06, u8 Type at 0x07,
--                               s16 X offset at 0x08, s16 Y offset at 0x0A, 16 bytes sName at 0x0C)
-- Type is 1 for NPCs and every non-monster entity (chests, mining points, NPCs, ...) and 2 for
-- monsters; the server leaves sName empty. The zone's NPC names are in data/wide_npcs.lua
-- (generated from XIFO's server zones/*/npcs.yaml, keyed by zone and target index), which gives
-- both the name and its kind here.
--
-- While a map is shown and any kind is enabled, this asks for a Wide Scan every 2 s, collects the
-- entries of one answer (offsets are relative to where the player stood at scan time) and keeps
-- the snapshot for 5 s. vanamaps.lua puts the list on C.wide_points; canvas.lua draws each point
-- in its kind's colour when the matching switch is on.

local M = {}

M.REFRESH = 2.0        -- seconds between Wide Scan requests while a map shows (server limit: 1 s)
M.KEEP = 5.0           -- seconds a snapshot stays drawable without a newer answer
M.REQUEST = string.char(0, 0, 0, 0, 1, 0, 0, 0) -- outgoing 0x00F4: Flags = 1 (the map button's request)

-- The kinds shown (order = settings + /vmap wide). field = config switch, color = dot colour.
M.CATEGORIES = {
    { id = 'npc',      field = 'wide_npc',      label = 'NPCs and other non-monster targets', color = '#3DDC84' },
    { id = 'chest',    field = 'wide_chest',    label = 'Chests, coffers, pyxises and crates', color = '#FFD166' },
    { id = 'mining',   field = 'wide_mining',   label = 'Mining points', color = '#7FE7FF' },
    { id = 'harvest',  field = 'wide_harvest',  label = 'Harvesting / logging points, soil and vegetation', color = '#A8E06C' },
    { id = 'books',    field = 'wide_books',    label = 'Field Manuals, Grounds Tomes and parchments', color = '#FFB86B' },
    { id = 'travel',   field = 'wide_travel',   label = 'Home Points, Survival Guides, rifts, portals and runes', color = '#C792EA' },
    { id = 'interact', field = 'wide_interact', label = '??? / blank points, Ergon Loci and Noetic Ascension', color = '#FF7EB6' },
}

M.by_id = {}
M.by_field = {}
for _, c in ipairs(M.CATEGORIES) do
    M.by_id[c.id] = c
    M.by_field[c.field] = c
end

-- Which kind a wide-scannable NPC is, from its name. Anything not matched is a plain NPC (the
-- wide scan itself only separates NPCs from monsters; the objects are named NPCs on the server).
local function has(name, needle)
    return name:find(needle, 1, true) ~= nil
end

function M.classify(name)
    local n = tostring(name or ''):lower():gsub('^%s+', ''):gsub('%s+$', '')

    if n == 'mining point' then
        return 'mining'
    end

    if has(n, 'harvesting point') or has(n, 'logging point') or has(n, 'overturned soil')
        or has(n, 'big harvest') or has(n, 'vegetation') then
        return 'harvest'
    end

    if has(n, 'chest') or has(n, 'coffer') or has(n, 'pyxis') or has(n, 'lockbox')
        or has(n, 'reliquary') or has(n, 'crate') then
        return 'chest'
    end

    if n == 'field manual' or n == 'grounds tome' or has(n, 'grounds tome')
        or n == 'field parchment' or n == 'tome of magic'
        or n == 'legion tome' or n == 'ambuscade tome' then
        return 'books'
    end

    if has(n, 'home point') or n == 'survival guide' or has(n, 'waypoint')
        or has(n, 'geomagnetic fount') or has(n, 'geomantic reservoir')
        or has(n, 'planar rift') or has(n, 'cavernous maw')
        or has(n, 'veridical conflux') or has(n, 'portal')
        or has(n, 'rune of transfer') or has(n, 'rune of release')
        or has(n, 'ethereal junction') or has(n, 'spatial displacement') then
        return 'travel'
    end

    if has(n, 'ergon locus') or has(n, 'noetic ascension') or has(n, 'living cairn')
        or has(n, '???') or n == 'blank' then
        return 'interact'
    end

    return 'npc'
end

-- data/wide_npcs.lua: { [zone] = { [index] = name } } (read once).
M.data = nil
local data_read = false

local function zone_data()
    if M.data ~= nil then
        return M.data
    end
    if not data_read then
        data_read = true
        local ok, d = pcall(require, 'data.wide_npcs')
        if ok and type(d) == 'table' then
            M.data = d
        end
    end
    return M.data
end

local function now()
    if vana ~= nil and vana.time ~= nil and vana.time.clock ~= nil then
        local t = vana.time.clock()
        if type(t) == 'number' then return t end
    end
    return os.clock()
end

local function u16(d, o)
    local a, b = d:byte(o + 1, o + 2)
    if a == nil or b == nil then return nil end
    return a + b * 0x100
end

local function u32(d, o)
    local a, b, c, e = d:byte(o + 1, o + 4)
    if a == nil or b == nil or c == nil or e == nil then return nil end
    return a + b * 0x100 + c * 0x10000 + e * 0x1000000
end

local function s16(d, o)
    local v = u16(d, o)
    if v == nil then return nil end
    if v >= 0x8000 then v = v - 0x10000 end
    return v
end

local state = {
    zone = nil,       -- zone of the snapshot in `list`
    list = nil,       -- { { idx, x, y, floor, zone, name, cat }, ... }
    at = -1e9,        -- when the snapshot was finished
    next_at = -1e9,   -- next Wide Scan request
    open = false,     -- an answer is being collected
    open_at = -1e9,
    base = nil,       -- where the player stood when the answer started
    entries = nil,
}

function M.reset()
    state.zone, state.list, state.at, state.next_at = nil, nil, -1e9, -1e9
    state.open, state.open_at, state.base, state.entries = false, -1e9, nil, {}
end

local function start_batch(me, t)
    state.open = true
    state.open_at = t
    state.entries = {}
    if me ~= nil and me.ok and type(me.zone) == 'number' and type(me.x) == 'number' and type(me.y) == 'number' then
        state.base = { zone = me.zone, x = me.x, y = me.y, floor = me.floor or 0 }
    else
        state.base = nil
    end
end

local function finish_batch(t)
    if not state.open then return end
    local base = state.base
    local entries = state.entries or {}
    state.open, state.base, state.entries = false, nil, {}

    if base == nil then return end

    local names = zone_data() and zone_data()[base.zone] or nil
    local list, seen = {}, {}

    for _, e in ipairs(entries) do
        if not seen[e.idx] then
            seen[e.idx] = true
            local name = names ~= nil and names[e.idx] or nil
            if (name == nil or name == '') and e.name ~= nil and e.name ~= '' then
                name = e.name
            end
            if type(name) == 'string' and name ~= '' then
                list[#list + 1] = {
                    idx = e.idx,
                    x = base.x + e.dx,
                    y = base.y + e.dy,
                    floor = base.floor,
                    zone = base.zone,
                    name = name,
                    cat = M.classify(name),
                }
            end
        end
    end

    state.list, state.at, state.zone = list, t, base.zone
end

-- A packet from the game: 0x00F6 (list start / end) and 0x00F4 (one entry).
function M.on_packet(e, me)
    if type(e) ~= 'table' or type(e.data) ~= 'string' then return end
    local d, id, t = e.data, e.id, now()

    if id == 0x0F6 then
        if #d < 8 then return end
        local kind = u32(d, 0x04)
        if kind == 1 then
            start_batch(me, t)
        elseif kind == 2 then
            finish_batch(t)
        end
        return
    end

    if id ~= 0x0F4 or #d < 0x1C then return end

    if not state.open then
        start_batch(me, t)
    end
    if not state.open then return end

    local idx = u16(d, 0x04)
    local typ = (d:byte(0x07 + 1) or 0) % 8

    if idx == nil or typ == 2 then return end -- (monsters stay the nearby dots' own)

    local dx, dy = s16(d, 0x08), s16(d, 0x0A)
    if dx == nil or dy == nil then return end

    local nm = d:sub(0x0C + 1, 0x0C + 16):gsub('%z.*$', ''):match('^%s*(.-)%s*$')

    state.entries[#state.entries + 1] = {
        idx = idx, dx = dx, dy = dy, typ = typ, name = nm,
    }
end

-- Called every frame while a map is shown (track in vanamaps.lua): asks for a fresh Wide Scan
-- when any kind is on and the map is visible, and returns the points of the current zone.
-- enabled: any category switch on; visible: at least one drawn map shows dots.
function M.update(zone, me, enabled, visible)
    local t = now()

    if state.zone ~= nil and state.zone ~= zone then
        M.reset()
    end

    if state.open and t - state.open_at > 1.5 then
        finish_batch(t) -- (a missing end marker; the entries are complete after a quiet moment)
    end

    if state.list ~= nil and t - state.at > M.KEEP then
        state.list = nil
    end

    if enabled and visible and zone ~= nil and me ~= nil and me.ok
        and me.zone == zone and t >= state.next_at
        and vana ~= nil and vana.packets ~= nil and vana.packets.inject ~= nil then

        pcall(vana.packets.inject, false, 0x00F4, M.REQUEST)
        state.next_at = t + M.REFRESH
    end

    if state.list ~= nil and state.zone == zone and me ~= nil and me.ok then
        return state.list
    end

    return nil
end

return M
