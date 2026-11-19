-- test_airbase_nations_data.lua -- data checks for dcs_sms_me.airbase_nations.
--
-- Every airfield name in the nation table must exist in the terrain's DCS
-- name list (fixtures/airbase_names_moose.lua, from MOOSE) by exact or
-- normalised match, or be flagged (unconfirmed = true, or alias = true for an
-- old or radio.lua spelling). Terrains with no name list must have every
-- entry flagged or be on the KNOWN_NO_LIST list.

package.path = '../?.lua;../lua/dcs_sms_me/?.lua;../lua/?.lua;./fixtures/?.lua;' .. package.path

local N = require('dcs_sms_me.airbase_nations')
local names = require('airbase_names_moose')

local failures = 0
local function check(name, ok, msg)
    if ok then print('PASS ' .. name)
    else print('FAIL ' .. name .. (msg and (': ' .. tostring(msg)) or '')); failures = failures + 1 end
end

-- Terrains with no MOOSE list: names checked by hand against radio.lua.
local KNOWN_NO_LIST = { MarianaIslandsWWII = true }

local VALID_SIDES = {}
for _, s in ipairs({ 'red', 'blue', 'neutrals' }) do VALID_SIDES[s] = true end

for _, terrain in ipairs(N.terrains()) do
    local src = names[terrain]
    local list = nil
    local norm = {}
    if src then
        list = {}
        for _, key in ipairs({ 'moose', 'moose_dev', 'installed' }) do
            for _, n in ipairs(src[key] or {}) do list[#list + 1] = n; norm[N.normalize(n)] = n end
        end
    end
    local missing, count = {}, 0
    for name, e in pairs(N.data[terrain]) do
        count = count + 1
        local found = list and norm[N.normalize(name)]
        local alias_ok = e.alias and true or false   -- old / radio.lua spelling, noted
        if not (found or alias_ok or e.unconfirmed or (not list and KNOWN_NO_LIST[terrain])) then
            missing[#missing + 1] = name
        end
        if type(e.country) ~= 'string' or e.country == '' then
            missing[#missing + 1] = name .. ' (no country)'
        end
        if e.disputed and not e.note then
            missing[#missing + 1] = name .. ' (disputed without note)'
        end
    end
    table.sort(missing)
    check(string.format('%s: %d names in DCS list or flagged', terrain, count),
          #missing == 0, table.concat(missing, ', '))
end

-- Lookup behaviour.
check('exact lookup', (N.lookup('Caucasus', 'Batumi') or {}).country == 'Georgia')
check('normalised lookup', (N.lookup('Caucasus', 'anapa vityazevo') or {}).country == 'Russia')
check('terrain alias (GermanyColdWar)', N.canonical_terrain('GermanyColdWar') == 'GermanyCW')
check('disputed flag', (N.lookup('Caucasus', 'Gudauta') or {}).disputed == true)
check('unknown name -> nil', N.lookup('Caucasus', 'Nowhere Field') == nil)
check('unknown terrain -> nil', N.lookup('Moon', 'Batumi') == nil)
check('VALID_SIDES sanity', VALID_SIDES.red and VALID_SIDES.neutrals)

if failures > 0 then os.exit(1) end
