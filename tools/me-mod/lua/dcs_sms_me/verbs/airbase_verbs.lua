-- dcs_sms_me/verbs/airbase_verbs.lua — read-only airbase queries + coalition flip.
--
-- Verbs: airbase_list, airbase_get, airbase_set_coalition, airbase_nations,
-- airbase_set_coalition_by_nation.
-- See dcs_sms_me/verbs.lua for the aggregator and the verb-naming convention.

local M = {}

local H = require('dcs_sms_me.verb_helpers')
local find_airbase_by_name = H.find_airbase_by_name

-- =============================================================================
-- Airbases
--
-- Three verbs:
--   * airbase_list — lightweight summary, one row per airdrome (no parking).
--   * airbase_get  — deep info for one airdrome, including parking stands and
--                    runways. Used by agents to plan spawns / answer "what
--                    stands does Hama have for an F-16?".
--   * airbase_set_coalition — flip an airbase's coalition via warehouse_ops.
--
-- Read paths are theatre-level, no mission needs to be open; the coalition
-- write path needs a loaded mission for its warehouse entry.

local function _airbase_freqs(ad)
    local out = {}
    local fl = ad.getFrequencyList and ad:getFrequencyList()
    if type(fl) ~= 'table' then return out end
    for _, f in ipairs(fl) do
        local hz = f and f[1]
        if type(hz) == 'number' and hz > 0 then
            out[#out + 1] = { hz = hz, mhz = hz / 1e6 }
        end
    end
    return out
end

local function _airbase_stands(ad, filter)
    local out = {}
    if not ad.getRoadnet then return out end
    local rn_ok, rn = pcall(function() return ad:getRoadnet() end)
    if not rn_ok or not rn then return out end
    local mp_ok, mp = pcall(require, 'me_parking')
    if not mp_ok or not mp or type(mp.getStandList) ~= 'function' then return out end
    local sl_ok, stands = pcall(mp.getStandList, rn)
    if not sl_ok or type(stands) ~= 'table' then return out end
    for _, s in pairs(stands) do
        local p = s.params or {}
        local for_planes = (tonumber(p.FOR_AIRPLANES) or 0) ~= 0
        local for_helicopters = (tonumber(p.FOR_HELICOPTERS) or 0) ~= 0
        local include = true
        if filter == 'plane' then include = for_planes
        elseif filter == 'helicopter' then include = for_helicopters end
        if include then
            local lat, lon
            if type(s.x) == 'number' and type(s.y) == 'number' then
                lat, lon = Terrain.convertMetersToLatLon(s.x, s.y)
            end
            out[#out + 1] = {
                name             = s.name,
                crossroad_index  = s.crossroad_index,
                x                = s.x, y = s.y,
                lat              = lat, lon = lon,
                for_planes       = for_planes,
                for_helicopters  = for_helicopters,
                shelter          = (tonumber(p.SHELTER) or 0) ~= 0,
                width_m          = tonumber(p.WIDTH),
                length_m         = tonumber(p.LENGTH),
                height_m         = tonumber(p.HEIGHT),
            }
        end
    end
    table.sort(out, function(a, b)
        return (a.name or '') < (b.name or '')
    end)
    return out
end

local function _airbase_runways(ad)
    local out = {}
    if not ad.getRoadnet or type(Terrain.getRunwayList) ~= 'function' then return out end
    local rn_ok, rn = pcall(function() return ad:getRoadnet() end)
    if not rn_ok or not rn then return out end
    local rl_ok, rwys = pcall(Terrain.getRunwayList, rn)
    if not rl_ok or type(rwys) ~= 'table' then return out end
    for _, r in ipairs(rwys) do
        local course_rad = tonumber(r.course)
        out[#out + 1] = {
            course_rad = course_rad,
            course_deg = course_rad and (course_rad * 180 / math.pi) or nil,
            edge1 = { name = r.edge1name, x = r.edge1x, y = r.edge1y },
            edge2 = { name = r.edge2name, x = r.edge2x, y = r.edge2y },
        }
    end
    return out
end

function M.airbase_list(args)
    args = args or {}
    if not _G.Terrain then
        return { ok = false, error = "Terrain module not available" }
    end
    local AC_ok, AC = pcall(require, 'Mission.AirdromeController')
    if not AC_ok or not AC or type(AC.getAirdromes) ~= 'function' then
        return { ok = false, error = "Mission.AirdromeController not available" }
    end
    local got_ok, airdromes = pcall(AC.getAirdromes)
    if not got_ok or not airdromes then
        return { ok = false, error = "getAirdromes() failed" }
    end
    local filter = args.coalition
    if filter == 'all' or filter == '' then filter = nil end

    local rows = {}
    for _, ad in ipairs(airdromes) do
        if ad.getName then
            local coal = ad.getCoalitionName and ad:getCoalitionName() or nil
            if filter == nil or coal == filter then
                local x, y = ad.x, ad.y
                local lat, lon
                if type(x) == 'number' and type(y) == 'number' then
                    lat, lon = Terrain.convertMetersToLatLon(x, y)
                end
                rows[#rows + 1] = {
                    name             = ad:getName(),
                    airdrome_number  = ad.getAirdromeNumber and ad:getAirdromeNumber() or nil,
                    coalition        = coal,
                    x = x, y = y,
                    lat = lat, lon = lon,
                }
            end
        end
    end
    table.sort(rows, function(a, b) return (a.name or '') < (b.name or '') end)
    return { ok = true, count = #rows, airbases = rows }
end

-- ED's coalition strings are lowercase, with "neutrals" plural:
--   CoalitionController.blueCoalitionName()    -> "blue"
--   CoalitionController.redCoalitionName()     -> "red"
--   CoalitionController.neutralCoalitionName() -> "neutrals"
-- We normalise user input ("red"/"blue"/"neutral"/"neutrals") to that form.
local function _coalition_canonical(input)
    if type(input) ~= 'string' then return nil end
    local s = input:lower()
    if s == 'red' then return 'red' end
    if s == 'blue' then return 'blue' end
    if s == 'neutral' or s == 'neutrals' then return 'neutrals' end
    return nil
end

-- Warehouse splice for one airdrome number: extract -> set coalition ->
-- apply (apply also calls AirdromeController.setAirdromeCoalition so the map
-- refreshes). Returns true, previous_coalition  or  false, error.
-- Takes the airdrome number directly so batch callers never go through the
-- substring name matcher.
local function _set_coalition_on_airdrome(airdrome_number, coal)
    local wo = require('dcs_sms_me.warehouse_ops')
    local entry = wo.extract(airdrome_number)
    if not entry then
        return false, "no warehouse entry for airdrome " .. tostring(airdrome_number) .. " (mission may not be loaded)"
    end
    local prev = entry.coalition
    entry.coalition = coal
    local ok, err = wo.apply(airdrome_number, entry)
    if not ok then
        return false, err or "warehouse_ops.apply failed"
    end
    return true, prev
end

function M.airbase_set_coalition(args)
    args = args or {}
    if type(args.name) ~= 'string' or args.name == '' then
        return { ok = false, error = "--name is required" }
    end
    local coal = _coalition_canonical(args.coalition)
    if not coal then
        return { ok = false, error = "--coalition must be red, blue, or neutral" }
    end
    local ad = find_airbase_by_name(args.name)
    if not ad then
        return { ok = false, error = string.format("no airbase matching %q", args.name) }
    end
    local airdrome_number = ad.getAirdromeNumber and ad:getAirdromeNumber() or nil
    if not airdrome_number then
        return { ok = false, error = "airbase has no airdrome_number — cannot set coalition" }
    end

    local ok, err = _set_coalition_on_airdrome(airdrome_number, coal)
    if not ok then
        return { ok = false, error = err }
    end

    return {
        ok = true,
        name = ad:getName(),
        airdrome_number = airdrome_number,
        coalition = coal,
    }
end

function M.airbase_get(args)
    args = args or {}
    if type(args.name) ~= 'string' or args.name == '' then
        return { ok = false, error = "--name is required" }
    end
    if not _G.Terrain then
        return { ok = false, error = "Terrain module not available" }
    end
    local ad = find_airbase_by_name(args.name)
    if not ad then
        return { ok = false, error = string.format("no airbase matching %q", args.name) }
    end

    local x, y = ad.x, ad.y
    local lat, lon
    if type(x) == 'number' and type(y) == 'number' then
        lat, lon = Terrain.convertMetersToLatLon(x, y)
    end

    local result = {
        ok               = true,
        name             = ad:getName(),
        airdrome_number  = ad.getAirdromeNumber and ad:getAirdromeNumber() or nil,
        coalition        = ad.getCoalitionName and ad:getCoalitionName() or nil,
        x = x, y = y,
        lat = lat, lon = lon,
        height_m         = ad.getHeight and ad:getHeight() or nil,
        heading_deg      = ad.getAngle and ad:getAngle() or nil,
        frequencies      = _airbase_freqs(ad),
        stands           = _airbase_stands(ad, args.filter),
        runways          = _airbase_runways(ad),
    }
    local wh_ok, wh = pcall(function() return ad.getWarehouses and ad:getWarehouses() end)
    local fd_ok, fd = pcall(function() return ad.getFueldepots and ad:getFueldepots() end)
    if wh_ok and type(wh) == 'table' then result.warehouses_count = #wh end
    if fd_ok and type(fd) == 'table' then result.fueldepots_count = #fd end
    return result
end

-- =============================================================================
-- Coalition by nation
--
--   * airbase_nations: group the current terrain's fixed airfields by the
--     nation in dcs_sms_me.airbase_nations, with each nation's coalition in
--     the mission (mission.coalition.<side>.country[].name). A nation in no
--     coalition reports 'unchanged'. Airfields the data module does not know
--     are listed under `unknown`.
--   * airbase_set_coalition_by_nation: args.nations = { [nation] = side }
--     where side is red / blue / neutral(s) / unchanged. Sets every known
--     airfield of each listed nation; unknown airfields are never touched.
--     One undo slot ('airbase.set_coalition_by_nation') covers the batch.

local UNDO_KIND = 'airbase.set_coalition_by_nation'

local function _current_terrain(args)
    if args and type(args.terrain) == 'string' and args.terrain ~= '' then
        return args.terrain
    end
    local ok, tw = pcall(require, 'Mission.TheatreOfWarData')
    if ok and tw and type(tw.getName) == 'function' then
        local gok, name = pcall(tw.getName)
        if gok and type(name) == 'string' and name ~= '' then return name end
    end
    return nil
end

-- nation name -> 'red' | 'blue' | 'neutrals', from the loaded mission.
local function _mission_nation_sides()
    local out = {}
    local ok, mm = pcall(require, 'me_mission')
    local coal = ok and mm and mm.mission and mm.mission.coalition
    if type(coal) ~= 'table' then return out end
    for _, side in ipairs({ 'red', 'blue', 'neutrals' }) do
        local c = coal[side]
        if type(c) == 'table' and type(c.country) == 'table' then
            for _, cn in ipairs(c.country) do
                if type(cn) == 'table' and type(cn.name) == 'string' then
                    out[cn.name] = side
                end
            end
        end
    end
    return out
end

-- Returns terrain, known rows, unknown rows; or nil, error.
local function _classify_airdromes(args)
    local terrain = _current_terrain(args)
    if not terrain then
        return nil, "cannot read the current terrain (Mission.TheatreOfWarData)"
    end
    local AC_ok, AC = pcall(require, 'Mission.AirdromeController')
    if not AC_ok or not AC or type(AC.getAirdromes) ~= 'function' then
        return nil, "Mission.AirdromeController not available"
    end
    local got_ok, airdromes = pcall(AC.getAirdromes)
    if not got_ok or type(airdromes) ~= 'table' then
        return nil, "getAirdromes() failed"
    end
    local N = require('dcs_sms_me.airbase_nations')
    local known, unknown = {}, {}
    for _, ad in ipairs(airdromes) do
        if ad.getName then
            local name = ad:getName()
            local row = {
                name = name,
                number = ad.getAirdromeNumber and ad:getAirdromeNumber() or nil,
                coalition = ad.getCoalitionName and ad:getCoalitionName() or nil,
            }
            row.info = N.lookup(terrain, name)
            if row.info then
                known[#known + 1] = row
            else
                unknown[#unknown + 1] = { name = name, airdrome_number = row.number, coalition = row.coalition }
            end
        end
    end
    table.sort(known, function(a, b) return (a.name or '') < (b.name or '') end)
    table.sort(unknown, function(a, b) return (a.name or '') < (b.name or '') end)
    return terrain, known, unknown
end

function M.airbase_nations(args)
    args = args or {}
    local terrain, known, unknown = _classify_airdromes(args)
    if not terrain then return { ok = false, error = known } end
    local sides = _mission_nation_sides()
    local by, nations = {}, {}
    for _, r in ipairs(known) do
        local c = r.info.country
        local n = by[c]
        if not n then
            n = { nation = c, count = 0, mission_coalition = sides[c] or 'unchanged',
                  current = { red = 0, blue = 0, neutrals = 0 }, airfields = {} }
            by[c] = n
            nations[#nations + 1] = n
        end
        n.count = n.count + 1
        if r.coalition and n.current[r.coalition] then
            n.current[r.coalition] = n.current[r.coalition] + 1
        end
        n.airfields[#n.airfields + 1] = {
            name = r.name, airdrome_number = r.number, coalition = r.coalition,
            disputed = r.info.disputed or nil, unconfirmed = r.info.unconfirmed or nil,
            note = r.info.note,
        }
        if r.info.disputed then n.disputed = (n.disputed or 0) + 1 end
    end
    table.sort(nations, function(a, b) return a.nation < b.nation end)
    return {
        ok = true, terrain = terrain,
        nations = nations, unknown = unknown,
        known_count = #known, unknown_count = #unknown,
    }
end

local function _side_canonical(v)
    if type(v) == 'string' and v:lower() == 'unchanged' then return 'unchanged' end
    return _coalition_canonical(v)
end

function M.airbase_set_coalition_by_nation(args)
    args = args or {}
    if type(args.nations) ~= 'table' or next(args.nations) == nil then
        return { ok = false, error = "--set NATION=SIDE is required (nations map is empty)" }
    end
    local wanted = {}
    for nation, side in pairs(args.nations) do
        local s = _side_canonical(side)
        if type(nation) ~= 'string' or not s then
            return { ok = false, error = string.format(
                "bad side %q for %q (use red, blue, neutral or unchanged)", tostring(side), tostring(nation)) }
        end
        if s ~= 'unchanged' then wanted[nation] = s end
    end

    local terrain, known, unknown = _classify_airdromes(args)
    if not terrain then return { ok = false, error = known } end

    local present = {}
    for _, r in ipairs(known) do present[r.info.country] = true end
    local not_on_terrain = {}
    for nation in pairs(args.nations) do
        if not present[nation] then not_on_terrain[#not_on_terrain + 1] = nation end
    end
    table.sort(not_on_terrain)

    local changed, already, failed = {}, 0, {}
    for _, r in ipairs(known) do
        local side = wanted[r.info.country]
        if side then
            if r.coalition == side then
                already = already + 1
            elseif not r.number then
                failed[#failed + 1] = { name = r.name, error = "no airdrome_number" }
            else
                local ok, prev_or_err = _set_coalition_on_airdrome(r.number, side)
                if ok then
                    changed[#changed + 1] = {
                        name = r.name, airdrome_number = r.number, nation = r.info.country,
                        prev = prev_or_err or r.coalition, coalition = side,
                    }
                else
                    failed[#failed + 1] = { name = r.name, error = prev_or_err }
                end
            end
        end
    end

    if #changed > 0 then
        local uok, undo = pcall(require, 'dcs_sms_me.undo')
        if uok and type(undo) == 'table' and undo.record_generic then
            local rows = {}
            for i, c in ipairs(changed) do
                rows[i] = { airdrome_number = c.airdrome_number, name = c.name, prev = c.prev }
            end
            pcall(undo.record_generic, UNDO_KIND, { rows = rows })
        end
    end

    return {
        ok = #failed == 0,
        error = (#failed > 0) and string.format("%d airfield(s) failed", #failed) or nil,
        terrain = terrain,
        changed_count = #changed, already_count = already,
        changed = changed, failed = failed,
        unknown = unknown, unknown_count = #unknown,
        nations_not_on_terrain = not_on_terrain,
    }
end

-- Undo: put each airfield back to its previous coalition (by airdrome number).
local function _undo_by_nation(payload)
    local rows = payload and payload.rows or {}
    local done, errs = 0, {}
    for _, r in ipairs(rows) do
        local coal = _coalition_canonical(r.prev)
        if coal then
            local ok, err = _set_coalition_on_airdrome(r.airdrome_number, coal)
            if ok then done = done + 1 else errs[#errs + 1] = (r.name or '?') .. ': ' .. tostring(err) end
        end
    end
    if #errs > 0 then
        return nil, string.format("restored %d of %d airfields; %s", done, #rows, table.concat(errs, '; '))
    end
    return true, string.format("restored coalition on %d airfield(s)", done)
end

do
    local ok, undo = pcall(require, 'dcs_sms_me.undo')
    if ok and type(undo) == 'table' and undo.register_handler then
        undo.register_handler(UNDO_KIND, _undo_by_nation)
    end
end

return M
