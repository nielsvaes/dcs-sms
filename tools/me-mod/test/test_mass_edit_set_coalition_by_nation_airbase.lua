-- Standalone test for mass_edit_forms/set_coalition_by_nation_airbase:
-- _load defaults, _apply filtering and toasts, and the mounted panel with
-- fake dxgui widgets (row build, Apply reads the combos).

package.path = '../?.lua;../lua/dcs_sms_me/?.lua;../lua/?.lua;' .. package.path

local nations_res = {
    ok = true, terrain = 'Caucasus', unknown_count = 1, known_count = 5,
    nations = {
        { nation = 'Abkhazia', count = 1, mission_coalition = 'unchanged' },
        { nation = 'Georgia',  count = 2, mission_coalition = 'blue' },
        { nation = 'Russia',   count = 2, mission_coalition = 'red' },
    },
}
local set_calls = {}
local set_res = { ok = true, changed_count = 3, already_count = 1, failed = {}, unknown_count = 1 }

package.preload['dcs_sms_me.verbs'] = function()
    return {
        airbase_nations = function() return nations_res end,
        airbase_set_coalition_by_nation = function(args)
            set_calls[#set_calls + 1] = args
            return set_res
        end,
    }
end

-- Fake dxgui widgets.
local function widget()
    local w = { visible = false }
    function w:setText(t) self.text = t end
    function w:setVisible(v) self.visible = v end
    function w:setBounds(x, y, ww, h) self.bounds = { x, y, ww, h } end
    function w:addMouseDownCallback(fn) self.cb = fn end
    function w:setSkin() end
    return w
end
package.preload['Static'] = function() return { new = widget } end
package.preload['Button'] = function() return { new = widget } end
package.preload['ListBoxItem'] = function()
    return { new = function(text) local i = widget(); i.text = text; return i end }
end
package.preload['ComboList'] = function()
    return { new = function()
        local c = widget(); c.items = {}
        function c:insertItem(i) self.items[#self.items + 1] = i end
        function c:selectItem(i) self.selected = i end
        function c:getSelectedItem() return self.selected end
        return c
    end }
end
package.preload['Mission.TheatreOfWarData'] = function() return { getName = function() return 'Caucasus' end } end

local form = require('dcs_sms_me.mass_edit_forms.set_coalition_by_nation_airbase')

local failures = 0
local function check(name, ok, msg)
    if ok then print('PASS ' .. name)
    else print('FAIL ' .. name .. ': ' .. tostring(msg)); failures = failures + 1 end
end

-- _load
local data = form._load()
check('load terrain', data and data.terrain == 'Caucasus')
check('load 3 rows', data and #data.rows == 3)
check('Abkhazia default unchanged', data.rows[1].nation == 'Abkhazia' and data.rows[1].default == 'unchanged')
check('Georgia default blue', data.rows[2].default == 'blue')
check('Russia default red', data.rows[3].default == 'red')
check('unknown count passed', data.unknown_count == 1)

-- _apply filters 'unchanged'
local r = form._apply({ Russia = 'red', Georgia = 'neutrals', Abkhazia = 'unchanged' })
check('apply ok', r.ok == true, r.toast)
check('one verb call', #set_calls == 1)
local sent = set_calls[1] and set_calls[1].nations or {}
check('Abkhazia not sent', sent.Abkhazia == nil)
check('Russia + Georgia sent', sent.Russia == 'red' and sent.Georgia == 'neutrals')
check('toast text', r.toast == '3 airfields changed, 1 already set, 1 unknown left alone', r.toast)

-- all unchanged -> no call
set_calls = {}
r = form._apply({ Russia = 'unchanged' })
check('all unchanged -> warning, no call', r.ok == false and #set_calls == 0 and r.toast:find('Unchanged', 1, true))

-- verb error
set_res = { ok = false, error = 'cannot read the current terrain' }
r = form._apply({ Russia = 'red' })
check('verb error -> toast', r.ok == false and r.toast == 'cannot read the current terrain', r.toast)

-- partial failure
set_res = { ok = false, error = '1 airfield(s) failed', changed = {}, changed_count = 1,
            already_count = 0, failed = { { name = 'X' } }, unknown_count = 0 }
r = form._apply({ Russia = 'red' })
check('partial failure toast', r.ok == false and r.toast == '1 airfield changed, 1 failed', r.toast)

-- Mounted panel with fake widgets.
set_res = { ok = true, changed_count = 2, already_count = 0, failed = {}, unknown_count = 0 }
set_calls = {}
local parent = { kids = {} }
function parent:insertWidget(w) self.kids[#self.kids + 1] = w end
function parent:removeWidget() end
local toasts = {}
local panel = form.new(parent, function() return {} end, function(res) toasts[#toasts + 1] = res end)
panel.show()
local rows = panel._rows()
check('panel built 3 rows', #rows == 3)
check('panel height', panel.get_height() == 28 * 5, panel.get_height())
check('Russia combo defaults to Red', rows[3].combo.selected and rows[3].combo.selected._side_value == 'red')
check('Abkhazia combo defaults to Unchanged', rows[1].combo.selected._side_value == 'unchanged')
check('header names terrain', (panel._status() or ''):find('Caucasus', 1, true))
panel.set_bounds(nil, 0, 0, 300, 200)
check('rows laid out', rows[1].combo.bounds ~= nil)

-- Change Georgia to Neutral, press Apply.
rows[2].combo:selectItem(rows[2].items.neutrals)
local apply_btn = panel.widgets[3]
apply_btn.cb()
local sent2 = set_calls[1] and set_calls[1].nations or {}
check('Apply sends combo choices', sent2.Georgia == 'neutrals' and sent2.Russia == 'red' and sent2.Abkhazia == nil)
check('Apply toast delivered', toasts[1] and toasts[1].toast == '2 airfields changed', toasts[1] and toasts[1].toast)

-- Reset button restores mission defaults.
panel.widgets[2].cb()
rows = panel._rows()
check('reset restores Georgia blue', rows[2].combo.selected._side_value == 'blue')

panel.hide()
check('hide hides rows', rows[1].combo.visible == false)

if failures > 0 then os.exit(1) end
