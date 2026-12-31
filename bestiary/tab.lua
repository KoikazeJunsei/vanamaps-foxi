-- The Monsters tab (VanaMaps on CatsEyeXI; once the Bestiary addon's browser): every monster of the zone the map shows,
-- and, the other way round, every monster that drops an item. Picking a monster marks its spawn points on the map (the
-- marks layer, C.mark) and opens its page in a panel at the map's right: its levels, how it behaves, the whole drop
-- table, an NM's pops. A monster's drop opens that item's page; an item's dropper opens its zone's map at it.
--
-- The data is the site's (bestiary/data.lua): /api/zone/<id>/mobs, /api/mob/spawn/<id> (the card's own answer, so a page
-- and a card share their cache), /api/item/<id>/drops. Item names are searched here. Drawn with the card's pieces (C.BK).
return function (C)
    local U, K = C.U, C.BK
    local D, I, G = K.D, K.I, K.G
    local S, u32, mix = U.S, U.u32, U.mix
    local P, F, T = U.P, U.fonts(), U.sizes()
    local imgui = vana.imgui
    local cfg, st = C.cfg, C.st
    local glyph, tip, PAD_X = K.glyph, K.tip, K.PAD_X
    local PL = require('places') -- XIFO_WIDE_POI: searchable NPC / point rows (Wide Scan points with fixed places)
    local DATA = C.DATA
    local MOB_H, ITEM_H = 40, 30 -- a monster's row and an item's, with the gap under them

    local BT = {}
    local L = {
        view = nil,             -- what the pane shows: 'mob' (the monster picked) or 'item' (who drops the item picked)
        zone = nil,             -- the zone the list is of (the map's)
        sel = nil,              -- the monster picked: its key
        item = nil,             -- the item picked
        pane = 0,               -- the pane's opening, 0 (just its pull) to 1
        want = nil,             -- a monster to pick once its zone is in: { zone, poolid, name }
        q = { '' },
        only = { aggro = false, nm = false, drops = false, npc = false, poi = false },
        sort = 'name',
        seek = nil,
        marked = nil,           -- the monster whose spawns are on the map
    }
    BT.L = L

    ---------------------------------------------------------------------------
    -- Pieces
    ---------------------------------------------------------------------------

    local function field(id, hint, buf, x, y, w)
        imgui.SetCursorScreenPos({ x, y })
        return C.G.field(id, hint, buf, w, T.small, 48)
    end

    -- a scrolling list of rows, only those in view drawn
    local function list(id, x, y, w, h, rows, seek)
        imgui.SetCursorScreenPos({ x, y })
        if imgui.BeginChild(id, { w, h }, 0, 0) then
            local ok, err = pcall(function ()
                local dl = imgui.GetWindowDrawList()
                local ox, oy = imgui.GetCursorScreenPos()
                local scroll = imgui.GetScrollY()
                local at, inner, margin = 0, w - S(10), S(90)
                for _, row in ipairs(rows) do
                    if at + row.h >= scroll - margin and at <= scroll + h + margin then row.draw(dl, ox, oy + at, inner, row.h) end
                    at = at + row.h
                end
                imgui.SetCursorScreenPos({ ox, oy + at })
                imgui.Dummy({ 1, S(6) })
                if seek then imgui.SetScrollY(math.max(0, seek - h / 3)) end
            end)
            if not ok then K.fail('monsters list', err) end
        end
        imgui.EndChild()
    end

    local function panel(id, x, y, w, h, fn)
        imgui.SetCursorScreenPos({ x, y })
        if imgui.BeginChild(id, { w, h }, 0, 0) then
            local ok, err = pcall(function ()
                local dl = imgui.GetWindowDrawList()
                local ox, oy = imgui.GetCursorScreenPos()
                local bottom = fn(dl, ox, oy, w - S(10))
                imgui.SetCursorScreenPos({ ox, bottom })
                imgui.Dummy({ 1, S(8) })
            end)
            if not ok then K.fail('monster page', err) end
        end
        imgui.EndChild()
    end

    local function pill_toggle(dl, key, x, cy, label, on, color, g)
        local lw = U.measure(label, F.semi, T.tiny)
        local w, h = lw + S(g and 28 or 16), S(20)
        imgui.SetCursorScreenPos({ x, cy - h / 2 })
        local pressed, _, hv = U.hit(key, w, h, h / 2)
        dl:AddRectFilled({ x, cy - h / 2 }, { x + w, cy + h / 2 }, u32(color, on and 0.24 or (0.04 + 0.08 * hv)), h / 2)
        dl:AddRect({ x, cy - h / 2 }, { x + w, cy + h / 2 }, u32(color, on and 0.9 or (0.25 + 0.35 * hv)), h / 2, 15, 1)
        local tx = x + S(8)
        if g then
            glyph(dl, tx + S(6), cy, g, on and color or mix(color, P.dim, 0.4), T.tiny)
            tx = tx + S(14)
        end
        U.text_mid(dl, tx, cy, label, on and P.text or P.dim, F.semi, T.tiny)
        return pressed, w
    end

    local function shimmer(dl, x, y, w, h, t)
        dl:AddRectFilled({ x, y }, { x + w, y + h }, u32(P.card_hi, 0.6), S(6))
        local f = (t * 0.7) % 1.4 - 0.2
        local sx = x + w * f
        dl:PushClipRect({ x, y }, { x + w, y + h }, true)
        dl:AddRectFilledMultiColor({ sx - S(60), y }, { sx, y + h }, u32('#FFFFFF', 0), u32('#FFFFFF', 0.06), u32('#FFFFFF', 0.06), u32('#FFFFFF', 0))
        dl:AddRectFilledMultiColor({ sx, y }, { sx + S(60), y + h }, u32('#FFFFFF', 0.06), u32('#FFFFFF', 0), u32('#FFFFFF', 0), u32('#FFFFFF', 0.06))
        dl:PopClipRect()
    end

    local function empty(dl, x, y, w, h, g, line1, line2, color)
        local cy = y + h * 0.35
        glyph(dl, x + w / 2, cy - S(22), g, color or P.faint, T.title)
        U.text_center(dl, x, cy + S(8), w, line1, color or P.dim, F.semi, T.small)
        if line2 then
            local lines = U.wrap(line2, F.text, T.tiny, w - S(40))
            for i, l in ipairs(lines) do U.text_center(dl, x, cy + S(22) + i * S(15), w, l, P.faint, F.text, T.tiny) end
        end
    end

    local function key_of(m) return tostring(m.poolid) .. '-' .. tostring(m.groupid) .. '-' .. tostring(m.name) end

    local function level_color(hi)
        local my = K.me().level
        local d = my and hi and D.difficulty(my, hi)
        return d and D.DIFFICULTY[d].color or P.dim, d
    end

    local function level_words(lo, hi)
        if not lo and not hi then return nil end
        lo, hi = lo or hi, hi or lo
        return lo == hi and ('Lv ' .. lo) or ('Lv ' .. lo .. '–' .. hi)
    end

    local function sigil_of(family)
        local _, key = D.family_name(family)
        local g = key and K.FAMILY_GLYPH[key] or G.paw
        if g ~= G.paw and not K.has_glyph(g) then g = G.paw end
        return g
    end

    local function find_sel(data)
        for _, m in ipairs(data and data.mobs or {}) do
            if key_of(m) == L.sel then return m end
        end
    end

    ---------------------------------------------------------------------------
    -- The map: a picked monster's spawn points marked, the map fitted to them
    ---------------------------------------------------------------------------

    local function mark(m)
        if not m or not m.spawns or #m.spawns == 0 then C.marks = nil L.marked = nil return end
        local col = level_color(m.maxLevel)
        local n = #m.spawns
        local lv = level_words(m.minLevel, m.maxLevel)
        C.mark(nil, {
            zone = L.zone, title = D.pretty(m.name) or '?', color = col, points = m.spawns,
            sub = (lv and (lv .. '  ·  ') or '') .. n .. (n == 1 and ' spawn point' or ' spawn points'),
            from = { zone = L.zone, poolid = m.poolid, name = m.name },
        })
        L.marked = key_of(m)
    end

    -- XIFO_SCAN_SELECT / XIFO_HEX: selecting a monster sets the /filterscan filter to the WIDE SCAN TARGET SLOTS
    -- (hex target index) of the mob and of its placeholders (PH): a spawn's target index is its mobid % 4096 (the
    -- low 12 bits; filterscan's npclist masks ids with 0x0FFF the same way, e.g. 17215868 -> 0x17c, its Rock Lizard
    -- placeholder 17215867 -> 0x17b). filterscan matches "tidx == tonumber(entry, 16)", so the game's Wide Scan list
    -- and vanamaps' dots show exactly those slots, not every mob sharing the name. Names (escaped) are only the
    -- fallback when the picked row has no mobid at all.
    local function xifo_set_filter(m)
        if cfg.auto_filter == false then return end
        local lines, idx_seen, names, name_seen = {}, {}, {}, {}
        local function add_idx(mobid)
            local n = tonumber(mobid)
            if n == nil then return end
            local ix = n % 4096
            if ix == 0 or idx_seen[ix] then return end
            idx_seen[ix] = true
            lines[#lines + 1] = string.format('0x%x', ix)
        end
        local function add_name(s)
            s = tostring(D.pretty(s) or '')
            local k = s:lower()
            if k ~= '' and not name_seen[k] then name_seen[k] = true; names[#names + 1] = s end
        end
        add_name(m.name)
        for _, sp in ipairs(m.spawns or {}) do
            local mid = tonumber(sp.mobid)
            add_idx(mid)
            local mob = mid and D.get(mid, m.dynamic and m.name or nil, m.dynamic ~= nil)
            local nm = mob and mob.nm
            if nm then
                for _, ph in ipairs(nm.placeholders or {}) do add_name(ph.name) end
                for _, pid in ipairs(nm.ph_ids or {}) do add_idx(pid) end
            end
        end
        if #lines == 0 then -- (no target index known: the old behaviour, names as Lua patterns)
            for _, n in ipairs(names) do
                lines[#lines + 1] = (n:lower():gsub('([%^%$%(%)%%%.%[%]%*%+%-%?])', '%%%1'))
            end
        end
        if #lines == 0 then return end
        local ok = vana.settings.write('filterscan_filter.txt', table.concat(lines, '\n'))
        if not ok then return end
        -- XIFO_FILTERSCAN: also run filterscan's own /filterscan command (live filter, chat line, file write-back)
        local okA, addons = pcall(vana.addons.loaded)
        if okA and type(addons) == 'table' then
            for _, a in ipairs(addons) do
                if tostring(a.name or ''):lower() == 'filterscan' then
                    pcall(vana.chat.run, '/filterscan ' .. table.concat(lines, ','))
                    break
                end
            end
        end
        local txt = table.concat(names, ', ')
        if #lines <= 8 then txt = txt .. ' — ' .. table.concat(lines, ' ') end
        pcall(U.toast, 'info', 'Wide Scan filter set', txt, 4)
    end

    -- XIFO_TARGET_TOGGLE: second click on the already-selected monster row cancels the target.
    -- Clears the /filterscan filter file + live filterscan, then the map marks and watch/Track state.
    local function xifo_clear_filter()
        local ok = vana.settings.write('filterscan_filter.txt', '')
        local okA, addons = pcall(vana.addons.loaded)
        if okA and type(addons) == 'table' then
            for _, a in ipairs(addons) do
                if tostring(a.name or ''):lower() == 'filterscan' then
                    pcall(vana.chat.run, '/filterscan')
                    break
                end
            end
        end
        return ok
    end

    local function xifo_clear_target()
        L.sel = nil
        if L.view == 'mob' then L.view = nil end
        mark(nil)
        if cfg.auto_filter ~= false then xifo_clear_filter() end
        if C.clear_watch ~= nil then pcall(C.clear_watch)
        else C.watch, C.watch_targets, C.watch_near, C.watch_live = nil, nil, nil, nil end
        local msg = cfg.auto_filter ~= false and 'Map marks, watch and Wide Scan filter cleared'
            or 'Map marks and watch cleared'
        pcall(U.toast, 'info', 'Target selection cleared', msg, 4)
    end

    -- XIFO_WATCH: remember the picked monster as the tracked target; vanamaps.lua chimes + tells and the map
    -- draws arrows/blips toward it and its placeholder slots (C.watch -> C.watch_targets). XIFO_TRACK: slots are
    -- the mob's spawn target indexes (idx = mobid % 4096) and its placeholder slots (ph = true), same list the
    -- /filterscan filter uses, so the watch can follow every one of them by Wide Scan packet / Track / live body.
    local function xifo_watch(m)
        local nm = D.pretty(m.name)
        if nm == nil or nm == '' then return end
        local slots, seen = {}, {}
        local function add_slot(mobid, label, ph)
            local n = tonumber(mobid)
            if n == nil then return end
            local ix = n % 4096
            if ix == 0 or seen[ix] then return end
            seen[ix] = true
            local lb = D.pretty(label) or nm
            slots[#slots + 1] = { idx = ix, label = lb, key = tostring(lb):lower():gsub('_', ' '), ph = ph == true }
        end
        for _, sp in ipairs(m.spawns or {}) do
            local mid = tonumber(sp.mobid)
            add_slot(mid, nm, false)
            local mob = mid and D.get(mid, m.dynamic and m.name or nil, m.dynamic ~= nil)
            local n = mob and mob.nm
            if n then
                local pnames = n.ph_names or {}
                for i, pid in ipairs(n.ph_ids or {}) do
                    add_slot(pid, pnames[i] or (n.placeholders and n.placeholders[1] and n.placeholders[1].name) or 'PH', true)
                end
            end
        end
        C.watch = { zone = L.zone, key = tostring(nm):lower(), label = nm, slots = slots }
    end

    local function pick(m)
        L.sel, L.view = key_of(m), 'mob'
        cfg.monsters_pane = true
        mark(m)
        xifo_set_filter(m)
        xifo_watch(m)
    end

    local function pick_row(m)
        if L.sel == key_of(m) then xifo_clear_target() else pick(m) end
    end

    local function pick_item(id)
        L.item, L.view = id, 'item'
        cfg.monsters_pane = true
    end

    -- a mark of ours clicked on the map: its page
    function BT.mark_clicked(from)
        L.view = 'mob'
        cfg.monsters_pane = true
        if from and from.zone == L.zone then
            local data = D.zone(L.zone)
            for _, m in ipairs(data and data.mobs or {}) do
                if m.poolid == from.poolid and m.name == from.name then L.sel = key_of(m) end
            end
        end
    end

    ---------------------------------------------------------------------------
    -- Opening it from elsewhere (the card's map button, /bes book, zone, item)
    ---------------------------------------------------------------------------

    function BT.show(opts)
        opts = opts or {}
        if not st.open then C.open(true) end
        C.show_side(true)
        cfg.side_tab = 'monsters'
        st.settings_open = false
        if opts.item then
            pick_item(opts.item)
        else
            local z = opts.zone or (C.me.ok and C.me.zone) or st.zone
            if z and z ~= st.zone then C.show(z) end
            if opts.poolid or opts.name then L.want = { zone = z, poolid = opts.poolid, name = opts.name } end
        end
    end

    ---------------------------------------------------------------------------
    -- The sidebar: the zone's monsters
    ---------------------------------------------------------------------------

    local function visible(data)
        local out = {}
        local q = (L.q[1] or ''):lower()
        for _, m in ipairs(data.mobs or {}) do
            local name = (D.pretty(m.name) or ''):lower()
            if (q == '' or name:find(q, 1, true)) and (not L.only.aggro or m.aggro) and (not L.only.nm or m.nm)
                and (not L.only.drops or (m.drops or 0) > 0) then
                out[#out + 1] = m
            end
        end
        if L.sort == 'level' then
            table.sort(out, function (a, b)
                local la, lb = a.minLevel or a.maxLevel or 0, b.minLevel or b.maxLevel or 0
                if la ~= lb then return la < lb end
                return (a.name or '') < (b.name or '')
            end)
        end
        return out
    end

    local function mob_row(m, i)
        return { h = S(MOB_H), draw = function (dl, x, y, w, h)
            local on = L.sel == key_of(m)
            imgui.SetCursorScreenPos({ x, y })
            local pressed, hovered, hv = U.hit('##vm_bm' .. i, w, h - S(3), S(8))
            if on then
                C.G.marked(dl, x, y, w, h - S(3), 0.2)
            elseif hv > 0.01 then
                dl:AddRectFilled({ x, y }, { x + w, y + h - S(3) }, u32(P.text, 0.06 * hv), S(8))
            end
            local col = level_color(m.maxLevel)
            local cx, cy, r = x + S(18), y + (h - S(3)) / 2, S(12)
            dl:AddCircleFilled({ cx, cy }, r, u32(mix(col, P.ink, 0.8)), 24)
            dl:AddCircle({ cx, cy }, r, u32(col, 0.8), 24, S(1.2))
            glyph(dl, cx, cy, m.nm and G.crown or sigil_of(m.family), m.nm and P.gold or col, T.small)
            local rx = x + w - S(10)
            if (m.drops or 0) > 0 then
                local n = tostring(m.drops)
                local nw = U.measure(n, F.semi, T.tiny)
                U.text_mid(dl, rx - nw, cy, n, P.dim, F.semi, T.tiny)
                glyph(dl, rx - nw - S(9), cy, G.sack, P.faint, T.tiny)
                rx = rx - nw - S(22)
            end
            if m.link then glyph(dl, rx - S(6), cy, G.link, P.warn, T.tiny) rx = rx - S(17) end
            if m.aggro then glyph(dl, rx - S(6), cy, G.eye, P.danger, T.tiny) rx = rx - S(17) end
            if m.dynamic then glyph(dl, rx - S(6), cy, G.flag, '#7FB8FF', T.tiny) rx = rx - S(17) end
            local nx = x + S(36)
            local name = D.pretty(m.name) or '?'
            U.text(dl, nx, cy - S(15), U.fit(name, F.semi, T.small, rx - nx - S(4)), on and '#FFFFFF' or P.text, F.semi, T.small)
            local n = #(m.spawns or {})
            local sub = (level_words(m.minLevel, m.maxLevel) or 'Lv ?') .. (n > 0 and ('  ·  ' .. n .. (n == 1 and ' spawn' or ' spawns')) or '')
            U.text(dl, nx, cy + S(1), U.fit(sub, F.text, T.tiny, rx - nx - S(4)),
                mix(col, P.dim, 0.35), F.text, T.tiny)
            if hovered then
                local words = {}
                if m.aggro then words[#words + 1] = 'aggressive' end
                if m.link then words[#words + 1] = 'links' end
                if m.nm then words[#words + 1] = 'a notorious monster' end
                if m.dynamic then words[#words + 1] = (m.dynamic.kind or 'a') .. ' camp' end
                tip(name .. (#words > 0 and ('\n' .. table.concat(words, ', ')) or '') .. (on
                    and '\nClick again: clear target selection (marks, watch, filter)'
                    or '\nClick: where it spawns, and its page'))
            end
            if pressed then pick_row(m) end -- XIFO_TARGET_TOGGLE: second click clears
        end }
    end

    -- XIFO_WIDE_POI: an NPC / point row (data/wide_places.lua). Same shape as a monster's row; the colour and
    -- badge come from widepoints.lua's kind, and clicking marks the spot on the map (C.mark via places.lua).
    local PLACE_GLYPH = { npc = G.user, chest = G.box, mining = G.pin, harvest = G.leaf, books = G.book, travel = G.clock, interact = G.pin }
    local function place_glyph(cat)
        local g = PLACE_GLYPH[cat] or G.pin
        if K.has_glyph ~= nil and not K.has_glyph(g) then g = G.pin end
        return g
    end

    local function place_row(p, i)
        local col = PL.cat_color(p.cat)
        local short = PL.cat_short(p.cat)
        local g = place_glyph(p.cat)
        return { h = S(MOB_H), draw = function (dl, x, y, w, h)
            local on = C.marks ~= nil and C.marks.place_key == p.key
            imgui.SetCursorScreenPos({ x, y })
            local pressed, hovered, hv = U.hit('##vm_bp' .. i, w, h - S(3), S(8))
            if on then
                C.G.marked(dl, x, y, w, h - S(3), 0.2)
            elseif hv > 0.01 then
                dl:AddRectFilled({ x, y }, { x + w, y + h - S(3) }, u32(P.text, 0.06 * hv), S(8))
            end
            local cx, cy, r = x + S(18), y + (h - S(3)) / 2, S(12)
            dl:AddCircleFilled({ cx, cy }, r, u32(mix(col, P.ink, 0.8)), 24)
            dl:AddCircle({ cx, cy }, r, u32(col, 0.8), 24, S(1.2))
            glyph(dl, cx, cy, g, col, T.small)
            local rx = x + w - S(10)
            local dist = PL.distance(p, C.me)
            if dist ~= nil then
                local n = string.format('%dy', math.floor(dist + 0.5))
                local nw = U.measure(n, F.semi, T.tiny)
                U.text_mid(dl, rx - nw, cy, n, P.dim, F.semi, T.tiny)
                rx = rx - nw - S(8)
            end
            local nx = x + S(36)
            U.text(dl, nx, cy - S(15), U.fit(p.name, F.semi, T.small, rx - nx - S(4)), on and '#FFFFFF' or P.text, F.semi, T.small)
            local sq = PL.grid_of(p, C.me, DATA)
            local sub = short .. (sq and ('  ·  ' .. sq) or '')
            U.text(dl, nx, cy + S(1), U.fit(sub, F.text, T.tiny, rx - nx - S(4)), mix(col, P.dim, 0.35), F.text, T.tiny)
            if hovered then
                tip(p.name .. '\n' .. PL.cat_label(p.cat) .. (on
                    and '\nClick again: clear the mark'
                    or '\nClick: mark it on the map and focus there'))
            end
            if pressed then
                if on then
                    PL.clear(C, p)
                    if L.place == p then L.place = nil end
                else
                    -- an old monster target (filterscan/watch) would hide this point's Wide Scan: clear it first
                    if L.sel ~= nil or C.watch ~= nil then xifo_clear_target() end
                    PL.mark(C, L, p)
                    if C.pad_on then st.pad_mode = 'map' end
                end
            end
        end }
    end

    local function zone_side(dl, x, y, w, h, t)
        local bottom = y + h
        local data, state, why = D.zone(L.zone)
        field('##vm_bq', 'Filter monsters, items, NPCs and points', L.q, x, y, w)
        y = y + S(30)
        -- XIFO_WIDE_POI: the flags wrap onto another row when the sidebar is narrow (Aggro/NM/Drops/NPC/POI + sort)
        local cx, cy = x, y
        local function flag(key, label, color, g)
            local lw = U.measure(label, F.semi, T.tiny)
            local cw = lw + S(g and 28 or 16)
            if cx > x and cx + cw > x + w then cx, cy = x, cy + S(24) end
            local p = pill_toggle(dl, '##vm_bf' .. key, cx, cy + S(11), label, L.only[key], color, g)
            if p then
                L.only[key] = not L.only[key]
                -- XIFO_WIDE_POI: monster flags and NPC/POI flags are two modes; turning one on turns the other group off
                if L.only[key] then
                    if key == 'npc' or key == 'poi' then
                        L.only.aggro, L.only.nm, L.only.drops = false, false, false
                    else
                        L.only.npc, L.only.poi = false, false
                    end
                end
            end
            cx = cx + cw + S(4)
        end
        flag('aggro', 'Aggro', P.danger, G.eye)
        flag('nm', 'NM', P.gold, G.crown)
        flag('drops', 'Drops', P.accent, G.sack)
        flag('npc', 'NPC', P.ok, G.user)
        flag('poi', 'POI', P.cyan, G.pin)
        local sw = U.measure(L.sort == 'level' and 'Lv' or 'A–Z', F.semi, T.tiny) + S(16)
        if cx > x and cx + sw > x + w then cx, cy = x, cy + S(24) end
        local sp = pill_toggle(dl, '##vm_bsort', cx, cy + S(11), L.sort == 'level' and 'Lv' or 'A–Z', true, P.dim)
        if sp then L.sort = L.sort == 'level' and 'name' or 'level' end
        y = cy + S(28)
        local lh = bottom - y
        local place_mode = L.only.npc or L.only.poi
        if not place_mode then
            if state == 'loading' then
                for i = 1, 7 do
                    shimmer(dl, x + S(8), y + (i - 1) * S(MOB_H) + S(6), S(24), S(24), t)
                    shimmer(dl, x + S(36), y + (i - 1) * S(MOB_H) + S(8), w * 0.5, S(12), t)
                end
                return
            end
            if state == 'none' then
                empty(dl, x, y, w, lh, G.search, 'No monsters listed here', 'A town, or a zone whose monsters the server makes as it runs.')
                return
            end
            if state == 'error' then
                empty(dl, x, y, w, lh, G.warn, "Can't reach catseyexi.com", 'Trying again in a moment' .. (why and (' (' .. why .. ')') or '') .. '.', P.warn)
                return
            end
        end
        local q = L.q[1] or ''
        local qt = q:lower():gsub('^%s+', ''):gsub('%s+$', '')
        local mobs = {}
        if place_mode then
            L.want = nil
        elseif data then
            mobs = visible(data)
            if L.want and L.want.zone == L.zone then
                for _, m in ipairs(data.mobs or {}) do
                    if (L.want.poolid and m.poolid == L.want.poolid) or (not L.want.poolid and L.want.name and D.pretty(m.name) == D.pretty(L.want.name)) then
                        L.only, L.q[1] = { aggro = false, nm = false, drops = false, npc = false, poi = false }, ''
                        mobs = visible(data)
                        pick(m)
                        for j, v in ipairs(mobs) do if key_of(v) == L.sel then L.seek = (j - 1) * S(MOB_H) end end
                        break
                    end
                end
                L.want = nil
            end
        else
            L.want = nil
        end
        -- XIFO_WIDE_POI: NPCs & other Wide Scan points. With NPC or POI on they are the list; otherwise a name
        -- typed in the search box also finds them (their section follows the monsters and items).
        local places, total_places = {}, 0
        if place_mode or qt ~= '' then
            if place_mode then
                places, total_places = PL.filter(L.zone, { q = qt, npc = L.only.npc, poi = L.only.poi })
            else
                places, total_places = PL.filter(L.zone, { q = qt })
            end
        end
        local count
        if place_mode then
            count = #places .. (#places == 1 and ' point' or ' points') .. ((#places ~= total_places) and (' of ' .. total_places) or '')
        elseif data then
            count = #mobs .. (#mobs == 1 and ' monster' or ' monsters') .. ((#mobs ~= #(data.mobs or {})) and (' of ' .. #data.mobs) or '')
            if #places > 0 then count = count .. '  ·  ' .. #places .. (#places == 1 and ' NPC/POI' or ' NPCs/POIs') end
        else
            count = ''
        end
        U.text(dl, x + S(2), y - S(2), count, P.faint, F.semi, T.tiny)
        y = y + S(18)
        local rows = {}
        for i, m in ipairs(mobs) do rows[#rows + 1] = mob_row(m, i) end
        if place_mode then
            for i, p in ipairs(places) do rows[#rows + 1] = place_row(p, i) end
        else
            -- items whose name has what's typed: who drops them, in the pane
            local items = BT.items_for(q)
            if #items > 0 then
                rows[#rows + 1] = { h = S(34), draw = function (rdl, rx, ry, rw)
                    K.section(rdl, rx - S(PAD_X) + S(2), ry + S(8), rw + S(PAD_X), 'ITEMS', #items)
                end }
                for i, it in ipairs(items) do rows[#rows + 1] = BT.item_row(it, i) end
            end
            if #places > 0 then
                rows[#rows + 1] = { h = S(34), draw = function (rdl, rx, ry, rw)
                    K.section(rdl, rx - S(PAD_X) + S(2), ry + S(8), rw + S(PAD_X), 'NPCs & POINTS', #places)
                end }
                for i, p in ipairs(places) do rows[#rows + 1] = place_row(p, i) end
            end
        end
        if #rows == 0 then
            local hint = place_mode and 'Clear the NPC/POI filter or try another name.'
                or (qt ~= '' and 'No monster, NPC, point or item matches.' or 'Clear the filter to see every monster here.')
            empty(dl, x, y, w, lh - S(18), G.search, 'Nothing matches', hint)
            return
        end
        list(place_mode and '##vm_bplaces' or '##vm_bmobs', x, y, w, lh - S(18), rows, L.seek)
        L.seek = nil
    end

    ---------------------------------------------------------------------------
    -- Items found by the search box (from two letters on): a row each, who drops it in the pane
    ---------------------------------------------------------------------------

    local found, found_for = {}, nil
    function BT.items_for(q)
        if #q < 2 then return {} end
        if q ~= found_for then found, found_for = D.find_items(q, 20), q end
        return found
    end

    function BT.item_row(it, i)
        return { h = S(ITEM_H), draw = function (rdl, rx, ry, rw, rh)
            imgui.SetCursorScreenPos({ rx, ry })
            local p, hov, hv = U.hit('##vm_bi' .. i, rw, rh - S(2), S(8))
            local on = L.view == 'item' and L.item == it.id
            if on then
                C.G.marked(rdl, rx, ry, rw, rh - S(2), 0.2)
            elseif hv > 0.01 then
                rdl:AddRectFilled({ rx, ry }, { rx + rw, ry + rh - S(2) }, u32(P.text, 0.06 * hv), S(8))
            end
            local isz = S(20)
            local ix, iy = rx + S(9), ry + (rh - S(2) - isz) / 2
            rdl:AddRectFilled({ ix - 1, iy - 1 }, { ix + isz + 1, iy + isz + 1 }, u32(P.well), S(6))
            local tex = I.icon(it.id)
            if tex then rdl:AddImage(tex, { ix, iy }, { ix + isz, iy + isz }, { 0, 0 }, { 1, 1 }, u32('#FFFFFF'))
            else glyph(rdl, ix + isz / 2, iy + isz / 2, G.box, P.faint, T.small) end
            U.text_mid(rdl, ix + isz + S(9), ry + (rh - S(2)) / 2, U.fit(it.name, F.text, T.small, rw - isz - S(26)), on and '#FFFFFF' or P.text, F.text, T.small)
            if hov then
                local d = I.description(it.id)
                tip(it.name .. (d and ('\n\n' .. d) or '') .. '\n\nClick: every monster that drops it')
            end
            if p then pick_item(it.id) end
        end }
    end

    -- The tab's side of the sidebar
    function BT.draw_side(dl, x, y, w, h, t)
        if L.zone ~= st.zone then
            L.zone, L.sel, L.want = st.zone, nil, (L.want and L.want.zone == st.zone) and L.want or nil
            if L.view == 'mob' then L.view = nil end
            if C.marks and C.marks.sender == nil and C.marks.zone ~= st.zone then C.marks = nil end
        end
        zone_side(dl, x, y, w, h, t)
    end

    ---------------------------------------------------------------------------
    -- The page, over the map's right side
    ---------------------------------------------------------------------------

    local KIND = { Steal = { 'STEAL', '#5BD1FF' }, Despoil = { 'DESPOIL', '#C98BFF' } }

    local function mob_page(dl, x, y, w, h, t)
        local data = D.zone(L.zone)
        local m = find_sel(data)
        if not m then return false end
        -- XIFO_NMWATCH: only a selected NM, with the map's page open, lets the addon poll the server
        if C.nmwatch then C.nmwatch.focus(m.nm and m.name or nil, C.zone_name(L.zone)) end
        local first = m.spawns and m.spawns[1]
        local mob, state = nil, 'none'
        if first and first.mobid then mob, state = D.get(first.mobid, m.dynamic and m.name or nil, m.dynamic ~= nil) end
        panel('##vm_bpage', x, y, w, h, function (pdl, px, py, pw)
            local col, d = level_color(m.maxLevel)
            local hh = S(60)
            C.G.glow(pdl, px, py, pw, hh, t, S(8))
            local cx, cy, r = px + S(30), py + hh / 2, S(17)
            for k = 3, 1, -1 do pdl:AddCircleFilled({ cx, cy }, r + S(2.5) * k, u32(col, 0.035), 32) end
            pdl:AddCircleFilled({ cx, cy }, r, u32(mix(col, P.ink, 0.78)), 32)
            pdl:AddCircle({ cx, cy }, r, u32(col, 0.85), 32, S(1.5))
            glyph(pdl, cx, cy, m.nm and G.crown or sigil_of(m.family), m.nm and P.gold or col, T.h2)
            local nx = px + S(58)
            local lv = level_words(m.minLevel, m.maxLevel)
            local pill_w = 0
            if lv then
                local tw, th = U.measure(lv, F.dispb, T.body)
                local pw2, ph = tw + S(16), th + S(8)
                local lx, ly = px + pw - S(10) - pw2, py + S(9)
                pdl:AddRectFilled({ lx, ly }, { lx + pw2, ly + ph }, u32(col, 0.16), ph / 2)
                pdl:AddRect({ lx, ly }, { lx + pw2, ly + ph }, u32(col, 0.75), ph / 2, 15, 1)
                U.text(pdl, lx + S(8), ly + (ph - th) / 2, lv, col, F.dispb, T.body)
                pill_w = pw2
                if d then
                    local word = D.DIFFICULTY[d].short
                    local ww = U.measure(word, F.semi, T.tiny)
                    U.text(pdl, lx + pw2 - ww, ly + ph + S(3), word, mix(col, P.dim, 0.25), F.semi, T.tiny)
                    pill_w = math.max(pw2, ww)
                end
            end
            local name_w = pw - (nx - px) - pill_w - S(22)
            U.text(pdl, nx, py + S(10), U.fit(D.pretty(m.name) or '?', F.dispb, T.h2, name_w), P.text, F.dispb, T.h2)
            local fam = m.ecosystem or D.family_name(m.family) -- XIFO_FAMILY
            local nw = nil -- XIFO_NMWATCH: live NM timer under the name
            if m.nm and C.nmwatch then nw = C.nmwatch.status(m.name, C.zone_name(L.zone)) end
            local subline = (fam and (fam .. '  ·  ') or '') .. C.zone_name(L.zone) .. (nw and ('  ·  ' .. nw) or '')
            U.text(pdl, nx, py + S(32), U.fit(subline, F.text, T.small, name_w),
                m.nm and mix(P.gold, P.dim, 0.3) or P.dim, F.text, T.small)
            local yy = py + hh + S(8)
            if mob then
                yy = K.draw_behaviour(pdl, px, yy, pw, mob, { id = first.mobid }, K.me())
            else
                local chips = {}
                chips[#chips + 1] = m.aggro and { 'Aggressive', P.danger, { G.eye }, 'Attacks you on its own.' } or { 'Passive', P.ok, { G.leaf }, 'Leaves you alone unless you attack it.' }
                if m.link then chips[#chips + 1] = { 'Links', P.warn, { G.link }, 'Others of its kind nearby join in.' } end
                if m.trueDetection then chips[#chips + 1] = { 'True sight', '#C98BFF', { G.binoculars }, 'Sees through Sneak and Invisible.' } end
                yy = K.chips(pdl, px + S(PAD_X), yy, pw - S(PAD_X) * 2, chips) + S(14)
            end
            local n = #(m.spawns or {})
            local where = n .. (n == 1 and ' spawn point' or ' spawn points') .. ', marked on the map'
            if m.respawntime and m.respawntime > 0 and not m.nm then where = where .. '  ·  back about ' .. K.long_duration(m.respawntime) .. ' after it dies' end
            local lines = U.wrap(where, F.text, T.tiny, pw - S(PAD_X) * 2 - S(20))
            glyph(pdl, px + S(PAD_X) + S(6), yy + S(8), G.pin, col, T.tiny)
            for i, l in ipairs(lines) do U.text(pdl, px + S(PAD_X) + S(20), yy + (i - 1) * S(15), l, P.faint, F.text, T.tiny) end
            yy = yy + #lines * S(15) + S(14)
            if mob then
                K.set_item_click(function (id) pick_item(id) end)
                local ok, err = pcall(function ()
                    yy = K.draw_drops(pdl, px, yy, pw, mob, true)
                    if mob.nm then yy = K.draw_nm(pdl, px, yy, pw, mob) end
                end)
                K.set_item_click(nil)
                if not ok then error(err, 0) end
            elseif state == 'loading' then
                for i = 1, 4 do
                    shimmer(pdl, px + S(PAD_X), yy + (i - 1) * S(32), S(24), S(24), t)
                    shimmer(pdl, px + S(PAD_X) + S(34), yy + (i - 1) * S(32) + S(6), pw * 0.45, S(12), t)
                end
                yy = yy + S(132)
            else
                local line = m.dynamic and "A camp the server makes as it runs: its drop table isn't on catseyexi.com yet."
                    or ((m.drops or 0) > 0 and ('It drops ' .. m.drops .. " things; catseyexi.com didn't answer for them just now.") or 'It drops nothing.')
                local wl = U.wrap(line, F.text, T.small, pw - S(PAD_X) * 2)
                for i, l in ipairs(wl) do U.text(pdl, px + S(PAD_X), yy + (i - 1) * S(18), l, P.faint, F.text, T.small) end
                yy = yy + #wl * S(18) + S(10)
            end
            if m.poolid then
                imgui.SetCursorScreenPos({ px + S(PAD_X) - S(4), yy })
                local label = 'Open it on catseyexi.com'
                local lw2 = U.measure(label, F.semi, T.tiny)
                local p, hov, hv = U.hit('##vm_bsite', lw2 + S(30), S(22), S(6))
                glyph(pdl, px + S(PAD_X) + S(5), yy + S(11), G.out, mix(P.dim, P.accent, hv), T.tiny)
                U.text_mid(pdl, px + S(PAD_X) + S(16), yy + S(11), label, mix(P.dim, P.accent, hv), F.semi, T.tiny)
                if hov then tip('Every spawn, its abilities, the full drop table') end
                if p then K.open_page(D.SITE .. '/mob/' .. m.poolid) end
                yy = yy + S(30)
            end
            return yy
        end)
        return true
    end

    local function item_page(dl, x, y, w, h, t)
        local id = L.item
        if not id then return false end
        local rows, state, why = D.item_drops(id)
        local name = D.item_name(id)
        panel('##vm_bipage', x, y, w, h, function (pdl, px, py, pw)
            local hh = S(60)
            C.G.glow(pdl, px, py, pw, hh, t, S(8))
            local isz = S(34)
            local ix, iy = px + S(14), py + (hh - isz) / 2
            pdl:AddRectFilled({ ix - 2, iy - 2 }, { ix + isz + 2, iy + isz + 2 }, u32(P.well), S(8))
            local tex = I.icon(id)
            if tex then pdl:AddImage(tex, { ix, iy }, { ix + isz, iy + isz }, { 0, 0 }, { 1, 1 }, u32('#FFFFFF'))
            else glyph(pdl, ix + isz / 2, iy + isz / 2, G.box, P.faint, T.h1) end
            local nx = ix + isz + S(12)
            U.text(pdl, nx, py + S(10), U.fit(name, F.dispb, T.h2, pw - (nx - px) - S(30)), P.text, F.dispb, T.h2)
            local desc = I.description(id)
            if desc then
                U.text(pdl, nx, py + S(32), U.fit((desc:gsub('\n.*', '')), F.text, T.small, pw - (nx - px) - S(14)), P.dim, F.text, T.small)
            end
            local yy = py + hh + S(10)
            yy = K.section(pdl, px, yy, pw, 'DROPPED BY', rows and #rows > 0 and #rows or nil)
            if state == 'loading' then
                for i = 1, 4 do
                    shimmer(pdl, px + S(PAD_X), yy + (i - 1) * S(40), pw * 0.5, S(14), t)
                    shimmer(pdl, px + S(PAD_X), yy + (i - 1) * S(40) + S(20), pw * 0.3, S(10), t)
                end
                return yy + S(160)
            end
            if state == 'error' then
                U.text(pdl, px + S(PAD_X), yy, "Can't reach catseyexi.com" .. (why and (' (' .. why .. ')') or '') .. '.', P.warn, F.text, T.small)
                return yy + S(30)
            end
            if not rows or #rows == 0 then
                U.text(pdl, px + S(PAD_X), yy, 'No monster drops it.', P.faint, F.text, T.small)
                return yy + S(30)
            end
            for i, r in ipairs(rows) do
                local rh = S(42)
                local rx, rw = px + S(PAD_X) - S(6), pw - S(PAD_X) * 2 + S(12)
                imgui.SetCursorScreenPos({ rx, yy })
                local p, hov, hv = U.hit('##vm_bby' .. i, rw, rh - S(4), S(8))
                if hv > 0.01 then pdl:AddRectFilled({ rx, yy }, { rx + rw, yy + rh - S(4) }, u32(P.card_hi, 0.85 * hv), S(8)) end
                local chance = r.chance or 0
                local tr = K.tier(chance)
                local word = K.percent(chance)
                local ww = U.measure(word, F.dispb, T.body)
                local kind = KIND[r.kind]
                local tx = px + S(PAD_X)
                local name_w = pw - S(PAD_X) * 2 - ww - S(16) - (kind and S(66) or 0)
                U.text(pdl, tx, yy + S(3), U.fit(r.name or '?', F.semi, T.small, name_w), P.text, F.semi, T.small)
                U.text(pdl, tx, yy + S(21), U.fit(r.zone_name or '', F.text, T.tiny, name_w), P.faint, F.text, T.tiny)
                if kind then
                    local kw = U.measure(kind[1], F.semi, T.tiny) + S(14)
                    local kx = px + pw - S(PAD_X) - ww - S(12) - kw
                    pdl:AddRectFilled({ kx, yy + S(9) }, { kx + kw, yy + S(27) }, u32(kind[2], 0.14), S(9))
                    U.text_mid(pdl, kx + S(7), yy + S(18), kind[1], kind[2], F.semi, T.tiny)
                end
                U.text_mid(pdl, px + pw - S(PAD_X) - ww, yy + S(15), word, tr.color, F.dispb, T.body)
                local by = yy + rh - S(7)
                local bx0, bx1 = tx, px + pw - S(PAD_X)
                pdl:AddRectFilled({ bx0, by }, { bx1, by + S(2) }, u32(P.line, 0.45), S(1))
                local f = math.sqrt(math.min(100, chance) / 100)
                pdl:AddRectFilledMultiColor({ bx0, by }, { bx0 + (bx1 - bx0) * f, by + S(2) }, u32(tr.color, 0.35), u32(tr.color, 0.95), u32(tr.color, 0.95), u32(tr.color, 0.35))
                if hov then
                    local lines = { (r.name or '?') .. '  ·  ' .. (r.zone_name or ''), K.percent(chance) .. ' base chance  ·  ' .. tr.name }
                    if r.group_rate and r.group_rate < 100 then lines[#lines + 1] = 'One of a group that drops ' .. K.percent(r.group_rate) .. ' of the time' end
                    lines[#lines + 1] = ''
                    lines[#lines + 1] = 'Click: its zone\'s map, where it spawns'
                    tip(table.concat(lines, '\n'))
                end
                if p and r.zone then
                    if r.zone ~= st.zone then C.show(r.zone) end
                    L.want = { zone = r.zone, poolid = r.poolid, name = r.name }
                end
                yy = yy + rh
            end
            return yy + S(10)
        end)
        return true
    end

    -- The pane: the third column of the window, right of the map, on the Monsters tab. Its pull, a tab on its outer
    -- (right) edge, folds it to just that and back (cfg.monsters_pane): the pull stays put either way. The window grows by its width rather than the map
    -- shrinking (vanamaps.lua's draw_main asks BT.pane_width).
    local PULL, FULL = 14, 356
    function BT.pane_shown() return cfg.sidebar and cfg.side_tab == 'monsters' and C.on_cexi() end
    function BT.pane_width(dt)
        local open = cfg.monsters_pane ~= false
        L.pane = U.lerp(L.pane, open and 1 or 0, math.min(1, dt * 12))
        if math.abs(L.pane - (open and 1 or 0)) < 0.002 then L.pane = open and 1 or 0 end
        return math.floor(S(PULL) + (S(FULL) - S(PULL)) * U.ease(L.pane))
    end

    function BT.draw_pane(dl, x, y, w, h, t)
        C.page_rect = nil
        local open = cfg.monsters_pane ~= false
        -- its pull: a slim tab down its outer (right) edge, where it stays open or folded
        local pw, ph = S(PULL), S(72)
        local hx, hy = x + w - pw, y + (h - ph) / 2
        imgui.SetCursorScreenPos({ hx - S(4), hy })
        local pressed, hovered, hv = U.hit('##vm_bpull', pw + S(8), ph, S(8))
        dl:AddRectFilled({ hx, hy }, { hx + pw, hy + ph }, u32(P.card_hi, 0.8 + 0.2 * hv), S(8))
        dl:AddRect({ hx, hy }, { hx + pw, hy + ph }, u32(hv > 0.01 and P.accent or P.line, 0.6 + 0.4 * hv), S(8), 15, 1)
        -- (folded it points out, the way the pane comes; open, back in)
        glyph(dl, hx + pw / 2, hy + ph / 2, open and G.left or G.right, mix(P.dim, P.text, hv), T.tiny)
        if hovered then tip(open and 'Fold the monster pane' or 'The monster pane') end
        if pressed then cfg.monsters_pane = not open C.save() end
        if L.pane < 0.35 then return end
        -- the pane itself, left of its pull
        local px, pw2 = x, w - pw - S(6)
        local a = U.ease((L.pane - 0.35) / 0.65)
        dl:PushClipRect({ px, y }, { px + pw2, y + h }, true)
        U.panel(dl, px, y, pw2, h, P.glass, 1, S(10), P.line)
        if L.view == nil or (L.view == 'mob' and not L.sel) or (L.view == 'item' and not L.item) then
            empty(dl, px, y, pw2, h, G.paw, 'Pick a monster', 'Its spawn points on the map, how it behaves, and everything it drops. Or find an item, to see who drops it.')
            dl:PopClipRect()
            return
        end
        local sh = S(26)
        glyph(dl, px + S(16), y + sh / 2 + S(1), L.view == 'item' and G.sack or G.paw, P.accent2, T.tiny)
        U.text_mid(dl, px + S(28), y + sh / 2 + S(1), L.view == 'item' and 'WHO DROPS IT' or 'MONSTER', mix(P.dim, P.bg, 1 - a), F.semi, T.tiny)
        dl:PopClipRect()
        if a < 0.5 then return end
        local ok, err = pcall(function ()
            local cy0, ch = y + sh, h - sh - S(5)
            local drew
            if L.view == 'item' then drew = item_page(dl, px + S(4), cy0, pw2 - S(6), ch, t)
            else drew = mob_page(dl, px + S(4), cy0, pw2 - S(6), ch, t) end
            if not drew then L.view = nil end
        end)
        if not ok then K.fail('pane', err) end
    end

    function BT.typing() return C.G.typing() end

    return BT
end
