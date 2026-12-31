-- XIFO_WIDE_POI: the NPC / POI search rows of VanaMaps' Monsters tab.
--
-- data/wide_places.lua is written by xifo_vanamaps_wide_npc_gen.py from XIFO's
-- server zones/*/npcs.yaml (widescan: true, with an `at`): every wide-scannable
-- NPC, chest, home point, manual, ... that stands at a fixed spot. The kind comes
-- from widepoints.lua's classify() (the same split the map dots use), so one
-- source of truth for colours and names. Clicking a row marks that spot on the
-- map through C.mark (which also switches to its floor and centres there).
local WP = require('widepoints')
local M = {}

    -- short labels for the list rows and the NPC / POI chips
    M.SHORT = {
        npc = 'NPC', chest = 'Chest', mining = 'Mining', harvest = 'Harvest',
        books = 'Books', travel = 'Travel', interact = 'POI',
    }

    function M.cat_short(cat)
        return M.SHORT[cat] or tostring(cat or 'point')
    end

    function M.cat_color(cat)
        local c = WP.by_id[cat] or WP.by_id.npc
        return (c and c.color) or '#3DDC84'
    end

    function M.cat_label(cat)
        local c = WP.by_id[cat] or WP.by_id.npc
        return (c and c.label) or tostring(cat or 'point')
    end

    local source_read, source = false, nil
    local function places_data()
        if source_read then return source end
        source_read = true
        local ok, d = pcall(require, 'data.wide_places')
        if ok and type(d) == 'table' then source = d end
        return source
    end

    local cache = {}
    -- Every wide-scannable fixed point of a zone, sorted by name. Entry:
    -- { idx, key, name, cat, zone, x, north, height } (x / north are the map plane, height is y).
    function M.for_zone(zone)
        zone = tonumber(zone)
        if zone == nil then return {} end
        if cache[zone] ~= nil then return cache[zone] end
        local out = {}
        local d = places_data()
        local rows = d and d[zone]
        if type(rows) == 'table' then
            for _, e in ipairs(rows) do
                if type(e) == 'table' and type(e.name) == 'string' and e.name ~= ''
                    and tonumber(e.x) ~= nil and tonumber(e.z) ~= nil then
                    out[#out + 1] = {
                        idx = tonumber(e.idx) or 0,
                        key = tostring(zone) .. ':' .. tostring(e.idx or 0) .. ':' .. e.name,
                        name = e.name,
                        cat = WP.classify(e.name),
                        zone = zone,
                        x = tonumber(e.x),
                        north = tonumber(e.z),
                        height = tonumber(e.y) or 0,
                    }
                end
            end
        end
        table.sort(out, function (a, b)
            local la, lb = a.name:lower(), b.name:lower()
            if la ~= lb then return la < lb end
            if a.idx ~= b.idx then return a.idx < b.idx end
            return a.x < b.x
        end)
        cache[zone] = out
        return out
    end

    -- Distance in yalms from the character, only when standing in that zone.
    function M.distance(p, me)
        if me ~= nil and me.ok and me.zone == p.zone and type(me.x) == 'number' and type(me.y) == 'number' then
            local dx, dy = p.x - me.x, p.north - me.y
            return math.sqrt(dx * dx + dy * dy)
        end
    end

    -- The floor the point is on (only the current zone's collision can answer), or nil.
    function M.floor_of(p, me, DATA)
        local z = DATA and DATA.zones and DATA.zones[p.zone]
        if z == nil then return nil end
        if #z.floors > 1 and me ~= nil and me.ok and me.zone == p.zone then
            local f = DATA.floor_at(p.x, p.north, p.height or 0)
            if f ~= nil and z.by_floor[f] ~= nil then return f end
        end
        return nil
    end

    -- "G-10" (the game's grid square), and the map floor it belongs to; nil if unknown.
    function M.grid_of(p, me, DATA)
        local z = DATA and DATA.zones and DATA.zones[p.zone]
        if z == nil or DATA == nil then return nil, nil end
        local floor = M.floor_of(p, me, DATA)
        if #z.floors > 1 and floor == nil then return nil, nil end
        local f = DATA.floor(p.zone, floor)
        if f == nil then return nil, nil end
        local ok, sq = pcall(DATA.grid, f, p.x, p.north)
        if ok and type(sq) == 'string' and sq ~= '?-?' then return sq, f.floor end
        return nil, f.floor
    end

    -- The rows for a search / filter:
    --   opts.q (string), opts.npc = true (plain NPCs), opts.poi = true (everything else),
    --   opts.sort = 'near' (by distance from you; falls back to name elsewhere), opts.me = C.me
    -- With neither npc nor poi set, every kind is included (the search-only preview).
    -- Returns the matching entries and the zone's total count.
    function M.filter(zone, opts)
        opts = opts or {}
        local q = tostring(opts.q or ''):lower():gsub('^%s+', ''):gsub('%s+$', '')
        local only_npc, only_poi = opts.npc == true, opts.poi == true
        local all = M.for_zone(zone)
        local out = {}
        for _, p in ipairs(all) do
            local is_npc = p.cat == 'npc'
            local type_ok = (not only_npc and not only_poi) or (only_npc and is_npc) or (only_poi and not is_npc)
            if type_ok then
                local hay = (p.name .. ' ' .. M.cat_short(p.cat) .. ' ' .. M.cat_label(p.cat)):lower()
                if q == '' or hay:find(q, 1, true) ~= nil then out[#out + 1] = p end
            end
        end
        if opts.sort == 'near' and opts.me ~= nil and opts.me.ok and opts.me.zone == tonumber(zone) then
            local me = opts.me
            table.sort(out, function (a, b)
                local da = ((a.x - me.x) ^ 2 + (a.north - me.y) ^ 2)
                local db = ((b.x - me.x) ^ 2 + (b.north - me.y) ^ 2)
                if da ~= db then return da < db end
                return a.name:lower() < b.name:lower()
            end)
        end
        return out, #all
    end

    -- Mark the point on the map (C.mark switches to its floor and centres on it) and
    -- remember it on C.marks.place_key so its row can show as picked / click to clear.
    function M.mark(C, L, p)
        local DATA = C.DATA
        local fl = M.floor_of(p, C.me, DATA)
        local sq = M.grid_of(p, C.me, DATA)
        local sub = M.cat_short(p.cat)
        if sq ~= nil then sub = sub .. '  ·  ' .. sq end
        local z = DATA and DATA.zones and DATA.zones[p.zone]
        if z ~= nil and #z.floors > 1 and fl ~= nil then
            local f = DATA.floor(p.zone, fl)
            if f ~= nil then sub = sub .. '  ·  Map ' .. tostring(f.place or fl) end
        end
        local ok = C.mark(nil, {
            zone = p.zone, title = p.name, color = M.cat_color(p.cat), sub = sub,
            points = { { x = p.x, y = p.height or 0, z = p.north } },
        })
        if ok and C.marks ~= nil then
            C.marks.place_key, C.marks.place = p.key, p
            if L ~= nil then
                L.sel, L.view, L.marked, L.place = nil, nil, nil, p
            end
            -- the monster page at the map's right has nothing for a point; fold it out of the way
            if C.cfg ~= nil and C.cfg.monsters_pane ~= false then
                C.cfg.monsters_pane = false
                if C.save ~= nil then pcall(C.save) end
            end
        end
        return ok
    end

    function M.clear(C, p)
        if C.marks ~= nil and C.marks.place_key == p.key then
            C.marks = nil
            return true
        end
        return false
    end

return M
