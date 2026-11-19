-- mass_edit_forms/set_coalition_by_nation_airbase.lua -- Mass Edit form:
-- set airfield coalitions by nation (airbase scope).
--
-- One row per nation found on the current terrain: "Russia (12)" + a
-- Red / Blue / Neutral / Unchanged combo, defaulted from the mission's
-- coalition setup (mission.coalition.<side>.country[]). A nation that is in
-- no coalition defaults to Unchanged. Footer: "Use mission coalitions"
-- (re-reads the mission and resets every row) and "Apply".
--
-- Works on the whole terrain, not on the checked airbases, so the host's
-- checkbox gating is ignored (set_enabled keeps the form enabled).
-- Apply calls verbs.airbase_set_coalition_by_nation, which records ONE undo
-- slot for the whole batch. Airfields the nation table does not know are
-- never touched; the toast says how many were skipped.

local M = {}

M.scope = 'airbase'
M.title = 'Coalition by nation'

local verbs       = require('dcs_sms_me.verbs')
local skin_helper = require('dcs_sms_me.skin_helper')

local Static       do local ok, m = pcall(require, 'Static');      if ok then Static       = m end end
local ComboList;   do local ok, m = pcall(require, 'ComboList');   if ok then ComboList   = m end end
local ListBoxItem; do local ok, m = pcall(require, 'ListBoxItem'); if ok then ListBoxItem = m end end
local Button;      do local ok, m = pcall(require, 'Button');      if ok then Button      = m end end

M.SIDE_ITEMS = {
    { value = 'red',       label = 'Red',       skin = 'listBoxItemCoalRedSkin'     },
    { value = 'blue',      label = 'Blue',      skin = 'listBoxItemCoalBlueSkin'    },
    { value = 'neutrals',  label = 'Neutral',   skin = 'listBoxItemCoalNeutralSkin' },
    { value = 'unchanged', label = 'Unchanged', skin = nil                          },
}

local ROW_H = 28

-- ---------------------------------------------------------------------------
-- Testable logic (no dxgui).
-- ---------------------------------------------------------------------------

-- Returns { terrain, rows = { {nation, count, default} ... }, unknown_count }
-- or nil, error. default = the nation's coalition in the mission, or
-- 'unchanged' when it is in no coalition.
function M._load()
    local res = verbs.airbase_nations({})
    if not (res and res.ok) then
        return nil, (res and res.error) or 'airbase_nations failed'
    end
    local rows = {}
    for _, n in ipairs(res.nations or {}) do
        rows[#rows + 1] = { nation = n.nation, count = n.count,
                            default = n.mission_coalition or 'unchanged' }
    end
    return { terrain = res.terrain, rows = rows, unknown_count = res.unknown_count or 0 }
end

-- choices = { [nation] = side }. Only non-'unchanged' entries are sent.
function M._apply(choices)
    local nations, n = {}, 0
    for nation, side in pairs(choices or {}) do
        if side and side ~= 'unchanged' then nations[nation] = side; n = n + 1 end
    end
    if n == 0 then
        return { ok = false, toast = 'every nation is set to Unchanged', sev = 'warning' }
    end
    local res = verbs.airbase_set_coalition_by_nation({ nations = nations })
    if not res then
        return { ok = false, toast = 'set by nation failed', sev = 'warning' }
    end
    if res.ok == false and not res.changed then
        return { ok = false, toast = res.error or 'set by nation failed', sev = 'warning' }
    end
    local parts = { string.format('%d airfield%s changed', res.changed_count or 0,
                                  (res.changed_count == 1) and '' or 's') }
    if (res.already_count or 0) > 0 then parts[#parts + 1] = res.already_count .. ' already set' end
    if res.failed and #res.failed > 0 then parts[#parts + 1] = #res.failed .. ' failed' end
    if (res.unknown_count or 0) > 0 then parts[#parts + 1] = res.unknown_count .. ' unknown left alone' end
    return {
        ok = res.ok ~= false,
        toast = table.concat(parts, ', '),
        sev = (res.ok ~= false) and 'info' or 'warning',
        result = res,
    }
end

-- ---------------------------------------------------------------------------
-- Mount.
-- ---------------------------------------------------------------------------

function M.new(parent_raw, _get_checked, on_after_apply, _get_categories)
    local owned = {}     -- fixed widgets (header, buttons)
    local rows  = {}     -- { nation, label, combo, items = {value -> lbi} }
    local loaded_terrain = nil
    local visible = false
    local status_text = nil

    local function insert(w) pcall(parent_raw.insertWidget, parent_raw, w); return w end
    local function add(w) owned[#owned + 1] = w; return insert(w) end

    local function make_static(text)
        if not (Static and Static.new) then return nil end
        local ok, s = pcall(Static.new)
        if not (ok and s) then return nil end
        if s.setText then pcall(s.setText, s, text) end
        skin_helper.apply(s, 'staticSkin_ME')
        return s
    end

    local function make_button(text)
        if not (Button and Button.new) then return nil end
        local ok, b = pcall(Button.new)
        if not (ok and b) then return nil end
        skin_helper.apply(b, 'sms_button')
        if b.setText then pcall(b.setText, b, text) end
        return b
    end

    local header = make_static('Coalition by nation')
    if header then add(header) end
    local reset_btn = make_button('Use mission coalitions')
    if reset_btn then add(reset_btn) end
    local apply_btn = make_button('Apply')
    if apply_btn then add(apply_btn) end

    local function select_side(row, side)
        local lbi = row.items[side] or row.items.unchanged
        if lbi and row.combo and row.combo.selectItem then
            pcall(row.combo.selectItem, row.combo, lbi)
        end
    end

    local function clear_rows()
        for _, r in ipairs(rows) do
            for _, w in ipairs({ r.label, r.combo }) do
                if w then
                    if w.setVisible then pcall(w.setVisible, w, false) end
                    if parent_raw.removeWidget then pcall(parent_raw.removeWidget, parent_raw, w) end
                end
            end
        end
        rows = {}
    end

    local function set_header(text)
        status_text = text
        if header and header.setText then pcall(header.setText, header, text) end
    end

    -- (Re)build rows from the current terrain + mission.
    local function reload()
        clear_rows()
        local data, err = M._load()
        if not data then
            loaded_terrain = nil
            set_header('Coalition by nation: ' .. tostring(err))
            return
        end
        loaded_terrain = data.terrain
        local hdr = string.format('Coalition by nation (%s)', tostring(data.terrain))
        if data.unknown_count > 0 then
            hdr = hdr .. string.format(', %d unknown left alone', data.unknown_count)
        end
        set_header(hdr)
        for _, d in ipairs(data.rows) do
            local row = { nation = d.nation, items = {} }
            row.label = make_static(string.format('%s (%d)', d.nation, d.count))
            if row.label then insert(row.label) end
            if ComboList and ComboList.new and ListBoxItem and ListBoxItem.new then
                local ok, c = pcall(ComboList.new)
                if ok and c then
                    skin_helper.apply(c, 'comboListSkinNew_')
                    for _, it in ipairs(M.SIDE_ITEMS) do
                        local ok_i, lbi = pcall(ListBoxItem.new, it.label)
                        if ok_i and lbi then
                            if it.skin then skin_helper.apply(lbi, it.skin) end
                            if c.insertItem then pcall(c.insertItem, c, lbi) end
                            lbi._side_value = it.value
                            row.items[it.value] = lbi
                        end
                    end
                    row.combo = insert(c)
                end
            end
            select_side(row, d.default)
            for _, w in ipairs({ row.label, row.combo }) do
                if w and w.setVisible then pcall(w.setVisible, w, visible) end
            end
            rows[#rows + 1] = row
        end
    end

    local function current_terrain()
        local ok, tw = pcall(require, 'Mission.TheatreOfWarData')
        if ok and tw and tw.getName then
            local gok, n = pcall(tw.getName)
            if gok then return n end
        end
        return nil
    end

    local function request_relayout()
        local me = package.loaded['dcs_sms_me.mass_edit']
        if type(me) == 'table' and type(me.request_relayout) == 'function' then
            pcall(me.request_relayout)
        end
    end

    if reset_btn and reset_btn.addMouseDownCallback then
        pcall(reset_btn.addMouseDownCallback, reset_btn, function()
            pcall(function()
                reload()
                request_relayout()
                if type(on_after_apply) == 'function' then
                    on_after_apply({ ok = true, toast = 'nation rows reset to mission coalitions', sev = 'info' })
                end
            end)
        end)
    end

    if apply_btn and apply_btn.addMouseDownCallback then
        pcall(apply_btn.addMouseDownCallback, apply_btn, function()
            pcall(function()
                local choices = {}
                for _, r in ipairs(rows) do
                    local item = r.combo and r.combo.getSelectedItem and r.combo:getSelectedItem()
                    choices[r.nation] = (item and item._side_value) or 'unchanged'
                end
                local result = M._apply(choices)
                if type(on_after_apply) == 'function' then on_after_apply(result) end
            end)
        end)
    end

    local LABEL_MIN = 90
    local COMBO_W   = 110
    local BTN_W     = 90
    local RESET_W   = 160
    local PAD       = 4

    local panel = {
        widgets = owned,
        get_height = function() return ROW_H * (#rows + 2) end,
        set_bounds = function(_, x, y, w, h)
            local function at(widget, wx, wy, ww)
                if widget and widget.setBounds then pcall(widget.setBounds, widget, wx, wy, ww, 24) end
            end
            local yy = y + 2
            at(header, x, yy, w)
            yy = yy + ROW_H
            local combo_x = x + w - COMBO_W
            local label_w = math.max(LABEL_MIN, combo_x - x - PAD)
            for _, r in ipairs(rows) do
                at(r.label, x, yy, label_w)
                at(r.combo, combo_x, yy, COMBO_W)
                yy = yy + ROW_H
            end
            at(reset_btn, x, yy, math.min(RESET_W, w - BTN_W - PAD))
            at(apply_btn, x + w - BTN_W, yy, BTN_W)
        end,
        show = function()
            visible = true
            -- Rebuild when the terrain changed (or nothing is loaded yet) so
            -- the host's relayout that follows show() sees the right height.
            local t = current_terrain()
            if loaded_terrain == nil or (t and t ~= loaded_terrain) then pcall(reload) end
            for _, w in ipairs(owned) do if w.setVisible then pcall(w.setVisible, w, true) end end
            for _, r in ipairs(rows) do
                for _, w in ipairs({ r.label, r.combo }) do
                    if w and w.setVisible then pcall(w.setVisible, w, true) end
                end
            end
        end,
        hide = function()
            visible = false
            for _, w in ipairs(owned) do if w.setVisible then pcall(w.setVisible, w, false) end end
            for _, r in ipairs(rows) do
                for _, w in ipairs({ r.label, r.combo }) do
                    if w and w.setVisible then pcall(w.setVisible, w, false) end
                end
            end
        end,
        -- Terrain-wide form: stays enabled whatever is checked.
        set_enabled = function() end,
        -- Test hooks.
        _reload = function() reload() end,
        _rows = function() return rows end,
        _status = function() return status_text end,
    }
    return panel
end

return M
