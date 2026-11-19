-- test_verbs_airbase_nations.lua -- unit tests for the coalition-by-nation
-- verbs in verbs/airbase_verbs.lua (airbase_nations,
-- airbase_set_coalition_by_nation and its undo handler).
--
-- Mocked ME: Caucasus terrain, six airdromes (one the nation table does not
-- know), mission coalitions red = Russia, blue = Georgia, Abkhazia in none.

local here = (arg and arg[0] and arg[0]:match('^(.*[\\/])')) or './'
package.path = here .. '?.lua;' .. here .. '../lua/?.lua;' .. here .. '../lua/?/init.lua;' .. package.path

-- ------------------------------------------------------------------
-- Stubs
-- ------------------------------------------------------------------

local terrain_name = 'Caucasus'
package.preload['Mission.TheatreOfWarData'] = function()
    return { getName = function() return terrain_name end }
end

local function make_airdrome(name, number, coalition)
    return {
        _name = name, _number = number, _coalition = coalition,
        getName = function(self) return self._name end,
        getAirdromeNumber = function(self) return self._number end,
        getCoalitionName = function(self) return self._coalition end,
    }
end

local airdromes, by_number, wh = {}, {}, {}
local function reset_world()
    airdromes = {
        make_airdrome('Anapa-Vityazevo',  12, 'blue'),      -- Russia
        make_airdrome('Krasnodar-Center', 13, 'red'),       -- Russia
        make_airdrome('Batumi',           22, 'neutrals'),  -- Georgia
        make_airdrome('Kutaisi',          25, 'red'),       -- Georgia
        make_airdrome('Gudauta',          21, 'neutrals'),  -- Abkhazia (disputed)
        make_airdrome('Nowhere Field',    99, 'red'),       -- not in the table
    }
    by_number, wh = {}, {}
    for _, ad in ipairs(airdromes) do
        by_number[ad._number] = ad
        wh[ad._number] = { coalition = ad._coalition, resources = { fuel = 100 } }
    end
end
reset_world()

package.preload['Mission.AirdromeController'] = function()
    return { getAirdromes = function() return airdromes end }
end

local apply_calls = 0
package.preload['dcs_sms_me.warehouse_ops'] = function()
    return {
        extract = function(n)
            local e = wh[n]
            if not e then return nil end
            return { coalition = e.coalition, resources = e.resources }
        end,
        apply = function(n, entry)
            if not wh[n] then return false, 'no warehouse for ' .. tostring(n) end
            apply_calls = apply_calls + 1
            wh[n] = entry
            by_number[n]._coalition = entry.coalition   -- setAirdromeCoalition
            return true
        end,
    }
end

local mission = { coalition = {
    red      = { country = { { name = 'Russia' } } },
    blue     = { country = { { name = 'Georgia' }, { name = 'USA' } } },
    neutrals = { country = {} },
} }
package.preload['me_mission'] = function() return { mission = mission } end

local undo_handlers, undo_records = {}, {}
package.preload['dcs_sms_me.undo'] = function()
    return {
        register_handler = function(name, fn) undo_handlers[name] = fn end,
        record_generic = function(name, payload)
            undo_records[#undo_records + 1] = { name = name, payload = payload }
        end,
    }
end

local V = require('dcs_sms_me.verbs.airbase_verbs')

-- ------------------------------------------------------------------
-- Harness
-- ------------------------------------------------------------------

local passed, failed = 0, 0
local function check(name, ok, msg)
    if ok then passed = passed + 1; print('PASS ' .. name)
    else failed = failed + 1; print('FAIL ' .. name .. (msg and (': ' .. tostring(msg)) or '')) end
end
local function coal(n) return by_number[n]._coalition end
local function nation(res, name)
    for _, n in ipairs(res.nations or {}) do if n.nation == name then return n end end
end

-- ------------------------------------------------------------------
-- airbase_nations: defaults follow the mission
-- ------------------------------------------------------------------

do
    local res = V.airbase_nations({})
    check('nations ok', res.ok == true, res.error)
    check('nations terrain', res.terrain == 'Caucasus')
    check('nations known/unknown counts', res.known_count == 5 and res.unknown_count == 1,
          tostring(res.known_count) .. '/' .. tostring(res.unknown_count))
    check('unknown lists Nowhere Field', res.unknown[1] and res.unknown[1].name == 'Nowhere Field')
    local ru, ge, ab = nation(res, 'Russia'), nation(res, 'Georgia'), nation(res, 'Abkhazia')
    check('Russia default red (mission)', ru and ru.mission_coalition == 'red' and ru.count == 2)
    check('Georgia default blue (mission)', ge and ge.mission_coalition == 'blue' and ge.count == 2)
    check('Abkhazia in no coalition -> unchanged', ab and ab.mission_coalition == 'unchanged')
    check('Abkhazia disputed counted', ab and ab.disputed == 1)
    check('USA not on terrain -> no row', nation(res, 'USA') == nil)
    check('Russia current tally', ru and ru.current.red == 1 and ru.current.blue == 1)
end

-- ------------------------------------------------------------------
-- set by nation: only chosen nations change, unknown untouched, one undo
-- ------------------------------------------------------------------

do
    reset_world(); undo_records = {}; apply_calls = 0
    local res = V.airbase_set_coalition_by_nation({ nations = {
        Russia = 'red', Georgia = 'Neutral', Abkhazia = 'unchanged', Iran = 'blue' } })
    check('set ok', res.ok == true, res.error)
    -- Russia: Anapa blue->red (changed), Krasnodar already red.
    -- Georgia: Batumi already neutrals, Kutaisi red->neutrals (changed).
    check('set changed_count 2', res.changed_count == 2, res.changed_count)
    check('set already_count 2', res.already_count == 2, res.already_count)
    check('Anapa now red', coal(12) == 'red')
    check('Kutaisi now neutrals', coal(25) == 'neutrals')
    check('Abkhazia (unchanged) untouched', coal(21) == 'neutrals')
    check('unknown airfield untouched', coal(99) == 'red' and wh[99].coalition == 'red')
    check('unknown reported', res.unknown_count == 1)
    check('nation not on terrain reported', res.nations_not_on_terrain[1] == 'Iran')
    check('two warehouse applies', apply_calls == 2, apply_calls)
    check('one undo record', #undo_records == 1, #undo_records)
    local rec = undo_records[1]
    check('undo kind', rec and rec.name == 'airbase.set_coalition_by_nation')
    check('undo rows = changed', rec and #rec.payload.rows == 2)

    -- Undo restores the previous coalitions.
    local h = undo_handlers['airbase.set_coalition_by_nation']
    check('undo handler registered', type(h) == 'function')
    if h and rec then
        local ok, msg = h(rec.payload)
        check('undo ok', ok == true, msg)
        check('undo: Anapa back to blue', coal(12) == 'blue')
        check('undo: Kutaisi back to red', coal(25) == 'red')
        check('undo: Krasnodar still red', coal(13) == 'red')
        check('undo: unknown still red', coal(99) == 'red')
    end
end

-- ------------------------------------------------------------------
-- Errors and no-ops
-- ------------------------------------------------------------------

do
    reset_world(); undo_records = {}
    local res = V.airbase_set_coalition_by_nation({ nations = { Russia = 'purple' } })
    check('bad side -> error', res.ok == false and res.error and res.error:find('bad side', 1, true), res.error)
    check('bad side -> nothing changed', coal(12) == 'blue' and #undo_records == 0)

    res = V.airbase_set_coalition_by_nation({ nations = {} })
    check('empty map -> error', res.ok == false and res.error:find('--set NATION=SIDE', 1, true), res.error)

    res = V.airbase_set_coalition_by_nation({ nations = { Russia = 'unchanged' } })
    check('all unchanged -> no changes, no undo', res.ok == true and res.changed_count == 0 and #undo_records == 0)

    terrain_name = 'Moon'
    res = V.airbase_nations({})
    check('unknown terrain -> every airfield unknown', res.ok == true and res.known_count == 0 and res.unknown_count == 6)
    terrain_name = 'Caucasus'

    -- Warehouse failure is reported per airfield, others still change.
    reset_world(); undo_records = {}
    wh[12] = nil
    res = V.airbase_set_coalition_by_nation({ nations = { Russia = 'neutrals' } })
    check('failure reported', res.ok == false and #res.failed == 1 and res.failed[1].name == 'Anapa-Vityazevo')
    check('other airfield still changed', coal(13) == 'neutrals' and res.changed_count == 1)
    check('undo recorded for the partial batch', #undo_records == 1)
end

-- GermanyColdWar alias resolves through the terrain alias table.
do
    reset_world()
    terrain_name = 'GermanyColdWar'
    local res = V.airbase_nations({})
    check('GermanyColdWar alias accepted', res.ok == true and res.terrain == 'GermanyColdWar')
    terrain_name = 'Caucasus'
end

print(string.format('test_verbs_airbase_nations: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
