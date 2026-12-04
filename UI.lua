local _, ns = ...
-- The NgcDestroyer page in the NgcFarm window (sidebar -> Modules -> NgcDestroyer), NgcFarm look
-- (NgcFarmAPI.UI). Top: Auto, Free slots, order. Middle: add an item, the rules. Bottom: free
-- slots / target, status, Clean up / Stop, the last run. Details live in short tooltips.
-- Deleting happens only in the OnClick handlers of the buttons here and of the Delete next prompt
-- (one stack per click: DeleteCursorItem needs that click); the page has no input hooks.
local D = ns.D
local UI = {}
D.UI = UI

local API = _G.NgcFarmAPI
local MEDIA = 'Interface\\AddOns\\NgcDestroyer\\Media\\'
D.ICON, D.LOGO = MEDIA .. 'destroyer', MEDIA .. 'destroyer_logo'
local WHITE = 'Interface\\Buttons\\WHITE8X8'
local QUESTION = 'Interface\\Icons\\INV_Misc_QuestionMark'
local ROW, ROWS = 26, 13
local LIST_X, LIST_Y, LIST_W = 16, -150, 744
-- column x inside a row
local COL = {name = 34, bags = 374, keep = 452, price = 520, up = 650, down = 672, x = 712}
local GOLD_HEX, GREEN_HEX, DIM_HEX, RED_HEX, ORANGE_HEX = 'd9a16b', '8bd5ab', '8f8f94', 'ff6b6b', 'ffb35c'
local DEFAULT_THEME = {bg = {.055, .055, .06, .97}, card = {.11, .11, .12, 1}, line = {.2, .2, .22, 1},
    control = {.13, .13, .14, 1}, controlEdge = {.27, .27, .29, 1}, text = {.92, .92, .92}, dim = {.58, .58, .6},
    accent = {.85, .63, .42}}

local function try(obj, method, ...)
    local fn = obj and obj[method]
    if type(fn) == 'function' then return fn(obj, ...) end
end
local function kit() return API and API.UI or {} end
local function theme() return kit().THEME or DEFAULT_THEME end
local function gold() return kit().GOLD or theme().accent or DEFAULT_THEME.accent end
local function place(w, ...) try(w, 'ClearAllPoints'); w:SetPoint(...) end
local function skin(f, bg, edge)
    if kit().skin then return kit().skin(f, bg, edge) end
    try(f, 'SetBackdrop', {bgFile = WHITE, edgeFile = WHITE, edgeSize = 1})
    try(f, 'SetBackdropColor', bg[1], bg[2], bg[3], bg[4] or 1)
    try(f, 'SetBackdropBorderColor', edge[1], edge[2], edge[3], edge[4] or 1)
end
local function label(parent, text, x, y, width, size)
    if kit().label then return kit().label(parent, text, x, y, width, size) end
    local f = parent:CreateFontString(nil, 'OVERLAY', 'GameFontNormal')
    f:SetPoint('TOPLEFT', x, y); try(f, 'SetWidth', width); try(f, 'SetJustifyH', 'LEFT')
    try(f, 'SetFont', STANDARD_TEXT_FONT or 'Fonts\\FRIZQT__.TTF', size or 14)
    f:SetText(text); return f
end
local function dim(fs) local T = theme(); try(fs, 'SetTextColor', T.dim[1], T.dim[2], T.dim[3]); return fs end
local function button(parent, text, x, y, w, fn)
    if kit().button then return kit().button(parent, text, x, y, w, fn) end
    local b = CreateFrame('Button', nil, parent, 'UIPanelButtonTemplate')
    b:SetPoint('TOPLEFT', x, y); b:SetSize(w, 25); b:SetText(text); b:SetScript('OnClick', fn)
    return b
end
local function setEnabled(b, on)
    if type(b.SetEnabled) == 'function' then b:SetEnabled(on and true or false)
    elseif on then try(b, 'Enable') else try(b, 'Disable') end
    try(b, 'SetAlpha', on and 1 or .4)
end
local function tip(owner, title, lines)
    if not GameTooltip then return end
    if kit().tooltip then return kit().tooltip(owner, title, lines or {}) end
    GameTooltip:SetOwner(owner, 'ANCHOR_RIGHT'); GameTooltip:SetText(title)
    for _, l in ipairs(lines or {}) do GameTooltip:AddLine(type(l) == 'table' and l[1] or l, 1, 1, 1, true) end
    GameTooltip:Show()
end
local function hideTip() if GameTooltip then GameTooltip:Hide() end end
-- Tooltip on hover: lines may be a function (evaluated when shown).
local function hover(f, title, lines)
    f:SetScript('OnEnter', function(self)
        local t, l = title, lines
        if type(t) == 'function' then t, l = t(self) elseif type(l) == 'function' then l = l(self) end
        if t then tip(self, t, l) end
    end)
    f:SetScript('OnLeave', hideTip)
end
local function edit(parent, x, y, w, numeric)
    local e
    if kit().edit then e = kit().edit(parent, x, y, w) else
        e = CreateFrame('EditBox', nil, parent, 'InputBoxTemplate'); e:SetSize(w, 23); e:SetPoint('TOPLEFT', x, y)
        try(e, 'SetAutoFocus', false)
    end
    if numeric then try(e, 'SetNumeric', true); try(e, 'SetMaxLetters', 5); try(e, 'SetJustifyH', 'CENTER') end
    return e
end
local function paintTab(b, active)
    local T, g = theme(), gold()
    skin(b, active and T.card or T.control, active and {g[1], g[2], g[3], 1} or T.controlEdge)
    local fs = try(b, 'GetFontString')
    if fs then try(fs, 'SetTextColor', active and g[1] or T.text[1], active and g[2] or T.text[2], active and g[3] or T.text[3]) end
end
local function shortMoney(c)
    if type(c) ~= 'number' then return '|cff' .. DIM_HEX .. '—|r' end
    c = math.floor(c + .5)
    local g, s, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    if g > 0 then return ('%d|cffffd700g|r %d|cffc7c7cfs|r'):format(g, s) end
    if s > 0 then return ('%d|cffc7c7cfs|r %d|cffeda55fc|r'):format(s, cc) end
    return ('%d|cffeda55fc|r'):format(cc)
end
UI.ShortMoney = shortMoney
local function money(c)
    if type(c) ~= 'number' then return 'no price' end
    return API and API.Money and API.Money(c) or shortMoney(c)
end

-- Item name, link (quality colour) and icon; asks the client for item data it does not have yet.
local function itemData(id)
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    local name, link
    if info then name, link = info(id) end
    if not name and C_Item and C_Item.GetItemNameByID then name = C_Item.GetItemNameByID(id) end
    local icon = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)) or (GetItemIcon and GetItemIcon(id))
    if not name and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
    return name, link, icon
end
UI.ItemData = itemData

---------------------------------------------------------------------------------------------
-- Adding: drag an item onto the slot or the list, paste a link (Shift-click while the box has the
-- focus) or type an item ID.
---------------------------------------------------------------------------------------------
local function addMessage(text, bad)
    local page = UI.page
    if not page then return end
    page.addMsg:SetText(text and ('|cff%s%s|r'):format(bad and RED_HEX or DIM_HEX, text) or '')
end
function UI.Add(input)
    local ok, res, existed = D.AddRule(input)
    if not ok then addMessage(res, true); return false end
    local name = itemData(res)
    addMessage(existed and ((name or ('item ' .. res)) .. ' is already listed.') or ('Added ' .. (name or ('item ' .. res)) .. '.'))
    UI.ScrollTo(res)
    UI.Paint()
    return true
end
local function acceptDrop()
    local kind, id = GetCursorInfo()
    if kind ~= 'item' or not id then return end
    ClearCursor()                                   -- the item goes back to its bag slot
    UI.Add(id)
end
UI.AcceptDrop = acceptDrop
local function dropTarget(f)
    f:SetScript('OnReceiveDrag', acceptDrop)
    if f.HookScript then f:HookScript('OnMouseUp', function() if GetCursorInfo() == 'item' then acceptDrop() end end) end
end
local lastLink, lastLinkAt
local function onInsertLink(link)
    local page = UI.page
    if type(link) ~= 'string' or not (page and page.addBox) or not try(page.addBox, 'HasFocus') then return end
    local t = GetTime and GetTime() or 0
    if link == lastLink and lastLinkAt == t then return end   -- both hooks fire for one Shift-click
    lastLink, lastLinkAt = link, t
    if D.ParseItem(link) then page.addBox:SetText(''); UI.Add(link) end
end
local function hookInsertLink()
    if not hooksecurefunc then return end
    if ChatFrameUtil and type(ChatFrameUtil.InsertLink) == 'function' then pcall(hooksecurefunc, ChatFrameUtil, 'InsertLink', onInsertLink) end
    if type(ChatEdit_InsertLink) == 'function' then pcall(hooksecurefunc, 'ChatEdit_InsertLink', onInsertLink) end
end

---------------------------------------------------------------------------------------------
-- The rule list
---------------------------------------------------------------------------------------------
local function smallButton(parent, w, h, texture)
    local b = CreateFrame('Button', nil, parent)
    b:SetSize(w, h)
    if texture then
        try(b, 'SetNormalTexture', texture .. '-Up'); try(b, 'SetPushedTexture', texture .. '-Down')
        try(b, 'SetDisabledTexture', texture .. '-Disabled')
    end
    try(b, 'SetHighlightTexture', WHITE)
    local hl = try(b, 'GetHighlightTexture'); if hl then try(hl, 'SetVertexColor', 1, 1, 1, .1) end
    return b
end

local function commitKeep(e)
    local r = e.row and e.row.rule
    if not r then return end
    if not D.SetKeep(r.id, e:GetText()) then
        e:SetText(tostring(r.keep or 0))
        addMessage('Keep: a whole number, 0 or more.', true)
    end
end

local function newRow(list, i)
    local T, g = theme(), gold()
    local r = CreateFrame('Frame', nil, list)
    r:SetSize(LIST_W - 10, ROW)
    place(r, 'TOPLEFT', 0, -(i - 1) * ROW)
    local bg = r:CreateTexture(nil, 'BACKGROUND'); try(bg, 'SetAllPoints')
    try(bg, 'SetColorTexture', 1, 1, 1, i % 2 == 0 and .03 or 0)
    r.sel = r:CreateTexture(nil, 'BORDER'); try(r.sel, 'SetAllPoints')
    try(r.sel, 'SetColorTexture', g[1], g[2], g[3], .16); r.sel:Hide()
    -- icon: the game's item tooltip; drop an item on it to add that item
    r.iconButton = CreateFrame('Button', nil, r)
    r.iconButton:SetSize(22, 22); place(r.iconButton, 'LEFT', 6, 0)
    r.icon = r.iconButton:CreateTexture(nil, 'ARTWORK'); try(r.icon, 'SetAllPoints')
    try(r.icon, 'SetTexCoord', .07, .93, .07, .93)
    r.iconButton:SetScript('OnEnter', function(self)
        local rule = r.rule
        if not (rule and GameTooltip) then return end
        GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
        if GameTooltip.SetItemByID then GameTooltip:SetItemByID(rule.id) else GameTooltip:SetHyperlink('item:' .. rule.id) end
        GameTooltip:Show()
    end)
    r.iconButton:SetScript('OnLeave', hideTip)
    dropTarget(r.iconButton)
    r.nextBar = r:CreateTexture(nil, 'ARTWORK'); r.nextBar:SetSize(3, ROW - 4); place(r.nextBar, 'LEFT', 0, 0)
    try(r.nextBar, 'SetColorTexture', 1, .1, .1, 1); r.nextBar:Hide()
    r.name = label(r, '', COL.name, -6, COL.bags - COL.name - 50, 13)
    r.nameHit = CreateFrame('Frame', nil, r); r.nameHit:SetSize(COL.bags - COL.name - 50, ROW); place(r.nameHit, 'TOPLEFT', COL.name, 0)
    try(r.nameHit, 'EnableMouse', true)
    hover(r.nameHit, function()
        local rule, plan = r.rule, D.plan
        if not (rule and plan) then return nil end
        if plan.rule and plan.rule.id == rule.id then return 'Next to delete', {'Smallest stack Keep allows goes first.'} end
        if (plan.eligible[rule.id] or 0) == 0 then return 'Nothing to delete', {'Keep, or no stack in ordinary bags.'} end
        return 'Waiting its turn', {'Items above it go first.'}
    end)
    try(r.name, 'SetWordWrap', false); try(r.name, 'SetHeight', 15)
    r.count = label(r, '', COL.bags - 20, -7, 60, 12); try(r.count, 'SetJustifyH', 'RIGHT')
    r.keep = edit(r, COL.keep, -2, 52, true)
    r.keep.row = r
    r.keep:SetScript('OnEnterPressed', function(self) commitKeep(self); try(self, 'ClearFocus') end)
    r.keep:SetScript('OnEditFocusLost', function(self) commitKeep(self) end)
    r.keep:SetScript('OnEscapePressed', function(self)
        if r.rule then self:SetText(tostring(r.rule.keep or 0)) end
        try(self, 'ClearFocus')
    end)
    hover(r.keep, 'Keep', {'Pieces that always stay in your bags (all bags, this character).', '0 = all may go.'})
    r.price = label(r, '', COL.price, -7, 110, 12); try(r.price, 'SetJustifyH', 'RIGHT')
    r.priceHit = CreateFrame('Frame', nil, r); r.priceHit:SetSize(110, ROW); place(r.priceHit, 'TOPLEFT', COL.price, 0)
    try(r.priceHit, 'EnableMouse', true)
    hover(r.priceHit, function()
        local rule = r.rule
        if not rule then return nil end
        local ah, vendor = D.UnitPrices(rule.id)
        local lines = {'AH: ' .. money(ah), 'Vendor: ' .. money(vendor)}
        if not D.PricesAvailable() then lines[#lines + 1] = {'NgcFarm prices are not available.', warn = true}
        else lines[#lines + 1] = 'NgcFarm prices (source in NgcFarm Settings). No price sorts last.' end
        return 'Price per piece', lines
    end)
    r.up = smallButton(r, 20, 20, 'Interface\\ChatFrame\\UI-ChatIcon-ScrollUp'); place(r.up, 'TOPLEFT', COL.up, -3)
    r.down = smallButton(r, 20, 20, 'Interface\\ChatFrame\\UI-ChatIcon-ScrollDown'); place(r.down, 'TOPLEFT', COL.down, -3)
    r.up:SetScript('OnClick', function() if r.rule then D.MoveRule(r.rule.id, -1); UI.ScrollTo(r.rule.id) end end)
    r.down:SetScript('OnClick', function() if r.rule then D.MoveRule(r.rule.id, 1); UI.ScrollTo(r.rule.id) end end)
    local function moveTip(dir) return function()
        if D.Order() ~= 'manual' then return dir, {'Manual order only.'} end
        return dir, {'Earlier = deleted first.'}
    end end
    hover(r.up, moveTip('Move up')); hover(r.down, moveTip('Move down'))
    r.remove = smallButton(r, 20, 20); place(r.remove, 'TOPLEFT', COL.x, -3)
    r.remove.text = label(r.remove, '|cffff3b3bx|r', 0, 0, 20, 13); place(r.remove.text, 'CENTER', r.remove, 'CENTER', 0, 0)
    try(r.remove.text, 'SetJustifyH', 'CENTER')
    r.remove:SetScript('OnClick', function() if r.rule then hideTip(); D.RemoveRule(r.rule.id) end end)
    hover(r.remove, 'Remove rule', {'Only the rule. The item stays in your bags.'})
    r:Hide()
    return r
end

local function makeList(parent)
    local L = CreateFrame('Frame', nil, parent)
    place(L, 'TOPLEFT', LIST_X, LIST_Y)
    L:SetSize(LIST_W, ROW * ROWS)
    L.rows, L.offset, L.data = {}, 0, {}
    try(L, 'EnableMouse', true)
    dropTarget(L)
    local g = gold()
    L.track = L:CreateTexture(nil, 'BACKGROUND'); place(L.track, 'TOPRIGHT', 0, 0); L.track:SetSize(3, ROW * ROWS)
    try(L.track, 'SetColorTexture', 1, 1, 1, .06)
    L.thumb = L:CreateTexture(nil, 'ARTWORK'); L.thumb:SetWidth(3)
    try(L.thumb, 'SetColorTexture', g[1], g[2], g[3], .8)
    try(L, 'EnableMouseWheel', true)
    L:SetScript('OnMouseWheel', function(self, delta) self.offset = self.offset - (delta or 0) * 3; UI.Paint() end)
    for i = 1, ROWS do L.rows[i] = newRow(L, i) end
    L.empty = dim(label(L, 'No items yet. Drag an item here from your bags.', 8, -10, LIST_W - 20, 12))
    return L
end

-- Keep the given item in view (after Add, or when an item added twice is selected).
function UI.ScrollTo(id)
    local page = UI.page
    if not page then return end
    local rows = D.OrderedRules()
    for i, e in ipairs(rows) do
        if e.rule.id == id then
            local L = page.list
            if i <= L.offset then L.offset = i - 1 elseif i > L.offset + ROWS then L.offset = i - ROWS end
            return
        end
    end
end

---------------------------------------------------------------------------------------------
-- Painting
---------------------------------------------------------------------------------------------
local STATUS_HEX = {waiting = ORANGE_HEX, cleaning = GOLD_HEX, target = GREEN_HEX, ready = GREEN_HEX, keep = RED_HEX,
    none = RED_HEX, failed = RED_HEX, locked = ORANGE_HEX, cursor = ORANGE_HEX, below = ORANGE_HEX, unreadable = RED_HEX,
    done = GREEN_HEX, blocked = RED_HEX}
local STATUS_TIPS = {
    ready = 'Enough free slots.',
    below = 'Fewer free slots than the target. Click Clean up.',
    waiting = 'Click Delete next: the game deletes one stack per click.',
    cleaning = 'Waiting for the bags to confirm the delete.',
    target = 'Free slots reached the target.',
    none = 'No listed item in your ordinary bags.',
    keep = 'Keep stops every listed stack. No stacks are split.',
    locked = 'The next stack is locked. Waits until it is free.',
    cursor = 'You hold something on the cursor. Waits until it is empty.',
    failed = 'The game did not delete the stack. Stopped.',
    blocked = 'The game blocked the delete. Nothing is retried; click Clean up to try one stack.',
    stopped = 'Stopped by you.',
    autooff = 'Auto was turned off.',
    unreadable = 'The game does not show bag contents now.',
    done = 'Every listed stack that Keep allows is gone.',
}

local function paintRows(page)
    local L, ordered, order = page.list, D.OrderedRules(), D.Order()
    local plan = D.plan
    local totals = plan and plan.scan.totals or {}
    L.data = ordered
    L.offset = math.max(0, math.min(L.offset, #ordered - ROWS))
    local manual = order == 'manual'
    for i = 1, ROWS do
        local row, e = L.rows[i], ordered[L.offset + i]
        row.rule = e and e.rule
        if e then
            local id = e.rule.id
            local name, link, icon = itemData(id)
            try(row.icon, 'SetTexture', icon or QUESTION)
            row.name:SetText(link and link:gsub('[%[%]]', '') or name or ('item:' .. id))
            local n = totals[id] or 0
            row.count:SetText(n > 0 and tostring(n) or ('|cff%s0|r'):format(DIM_HEX))
            if not try(row.keep, 'HasFocus') then row.keep:SetText(tostring(e.rule.keep or 0)) end
            local price = e.price
            if order == 'manual' then local ah = D.UnitPrices(id); price = ah end
            row.price:SetText(shortMoney(price))
            setEnabled(row.up, manual and e.index > 1)
            setEnabled(row.down, manual and e.index < #ordered)
            if D.selected == id then row.sel:Show() else row.sel:Hide() end
            -- the list in deleting order: red bar = next item; dimmed = nothing of it may go now
            local isNext = plan and plan.rule and plan.rule.id == id
            if isNext then row.nextBar:Show() else row.nextBar:Hide() end
            try(row.name, 'SetAlpha', plan and (plan.eligible[id] or 0) == 0 and .45 or 1)
            row:Show()
        else
            row:Hide()
        end
    end
    if #ordered == 0 then L.empty:Show() else L.empty:Hide() end
    if #ordered > ROWS then
        local h = ROW * ROWS
        local th = math.max(16, h * ROWS / #ordered)
        L.thumb:SetHeight(th)
        place(L.thumb, 'TOPRIGHT', 0, -(h - th) * L.offset / (#ordered - ROWS))
        L.thumb:Show(); L.track:Show()
    else
        L.thumb:Hide(); L.track:Hide()
    end
    page.priceHead:SetText(order == 'vendor' and 'VENDOR' or 'AH PRICE')
end

function UI.Paint()
    local page = UI.page
    if not page or try(page, 'IsVisible') == false then return end
    local T = theme()
    page.auto:SetChecked(D.AutoOn()); try(page.auto, 'Paint')
    if not try(page.slots, 'HasFocus') then page.slots:SetText(tostring(D.FreeSlots())) end
    page.report:SetChecked(D.ReportOn()); try(page.report, 'Paint')
    for key, b in pairs(page.orderButtons) do paintTab(b, D.Order() == key) end
    paintRows(page)
    local plan = D.plan
    if plan then
        local hex = plan.free < plan.target and RED_HEX or GREEN_HEX
        page.free:SetText(('Free slots: |cff%s%d|r / %d'):format(hex, plan.free, plan.target))
    else
        page.free:SetText('Free slots: —')
    end
    local key = D.status
    page.status:SetText(('|cff%s%s|r'):format(STATUS_HEX[key] or 'e0e0e0', D.StatusText()))
    -- every click deletes one stack: while a run is on, its button reads Delete next
    local mode = D.run and D.run.mode
    try(page.clean, 'SetText', mode and mode ~= 'all' and 'Delete next' or 'Clean up')
    try(page.cleanAll, 'SetText', mode == 'all' and 'Delete next' or 'Clean bags now')
    setEnabled(page.clean, true)
    setEnabled(page.cleanAll, true)
    setEnabled(page.stop, D.run ~= nil)
    local last = D.last
    if last then
        page.last:SetText(('Last run (%s): %d stack%s, %d item%s%s'):format(D.MODE_NAMES[last.mode] or last.mode, last.stacks, last.stacks == 1 and '' or 's',
            last.items, last.items == 1 and '' or 's', D.run == last and ' (running)' or ''))
    else
        page.last:SetText('Last run: —')
    end
    try(page.last, 'SetTextColor', T.dim[1], T.dim[2], T.dim[3])
end
UI.Refresh = function() D.Evaluate('show'); UI.Paint(); if UI.UpdatePrompt then UI.UpdatePrompt() end end

local function freeTip()
    local plan = D.plan
    if not plan then return 'Free slots', {} end
    local s = plan.scan
    local lines = {('Ordinary bags: %d of %d free.'):format(s.free, s.slots), ('Target: %d.'):format(plan.target)}
    for _, pool in ipairs(s.special) do
        lines[#lines + 1] = ('%s: %d of %d free (not counted).'):format(D.PoolName(pool), pool.free, pool.slots)
    end
    if plan.next then
        local name = itemData(plan.next.id)
        lines[#lines + 1] = ('Next: %dx %s.'):format(plan.next.count, name or ('item:' .. plan.next.id))
    end
    return 'Free slots', lines
end

---------------------------------------------------------------------------------------------
-- Build (once, when the page is first opened)
---------------------------------------------------------------------------------------------
function UI.Build(page)
    UI.page = page
    local g = gold()
    -- header: icon + title
    page.logo = page:CreateTexture(nil, 'ARTWORK')
    page.logo:SetSize(40, 40); place(page.logo, 'TOPLEFT', 20, -10)
    try(page.logo, 'SetTexture', D.LOGO)
    local title = label(page, 'NGCDESTROYER', 70, -16, 400, 15); try(title, 'SetTextColor', g[1], g[2], g[3])
    dim(label(page, 'Deletes only the items you list.', 70, -36, 500, 12))

    -- settings row
    local y = -72
    local autoLabel = label(page, 'Auto', 22, y - 4, 40, 13)
    if kit().toggle then page.auto = kit().toggle(page, 62, y - 2) else
        page.auto = CreateFrame('CheckButton', nil, page, 'UICheckButtonTemplate'); page.auto:SetPoint('TOPLEFT', 62, y)
    end
    page.auto:SetScript('OnClick', function(self) try(self, 'Paint'); D.SetAuto(self:GetChecked()); UI.Paint() end)
    hover(page.auto, 'Auto', {'When free slots drop below the target, shows a Delete next button.',
        'The game deletes only on a click: one stack per click.', 'This character only.'})
    local slotsLabel = label(page, 'Free slots', 130, y - 4, 80, 13)
    page.slots = edit(page, 206, y, 44, true)
    try(page.slots, 'SetMaxLetters', 2)
    local function commitSlots(self)
        if not D.SetFreeSlots(self:GetText()) then
            self:SetText(tostring(D.FreeSlots()))
            addMessage(('Free slots: %d to %d.'):format(D.SLOTS_MIN, D.SLOTS_MAX), true)
        end
    end
    page.slots:SetScript('OnEnterPressed', function(self) commitSlots(self); try(self, 'ClearFocus') end)
    page.slots:SetScript('OnEditFocusLost', commitSlots)
    page.slots:SetScript('OnEscapePressed', function(self) self:SetText(tostring(D.FreeSlots())); try(self, 'ClearFocus') end)
    hover(page.slots, 'Free slots', {'Free slots to keep in your ordinary bags.', 'Profession, soul and reagent bags do not count.'})
    label(page, 'Order', 290, y - 4, 50, 13)
    page.orderButtons = {}
    local ox = 340
    local ORDER_TIPS = {manual = 'Top of the list first.', ah = 'Cheapest AH price first. No price goes last.',
        vendor = 'Cheapest vendor price first. No price goes last.'}
    for _, key in ipairs(D.ORDERS) do
        local w = key == 'vendor' and 104 or 86
        local b = button(page, D.ORDER_NAMES[key], ox, y, w, function() D.SetOrder(key); UI.Paint() end)
        hover(b, D.ORDER_NAMES[key], {ORDER_TIPS[key]})
        page.orderButtons[key] = b
        ox = ox + w + 6
    end
    page.autoLabel, page.slotsLabel = autoLabel, slotsLabel
    label(page, 'Report deleted items', ox + 16, y - 4, 150, 13)
    if kit().toggle then page.report = kit().toggle(page, ox + 170, y - 2) else
        page.report = CreateFrame('CheckButton', nil, page, 'UICheckButtonTemplate'); page.report:SetPoint('TOPLEFT', ox + 170, y)
    end
    page.report:SetScript('OnClick', function(self) try(self, 'Paint'); D.SetReport(self:GetChecked()); UI.Paint() end)
    hover(page.report, 'Report deleted items', {'A line in your chat for each deleted stack.', 'Only you see it.'})

    -- add an item
    y = -108
    local drop = CreateFrame('Button', nil, page, 'BackdropTemplate')
    drop:SetSize(30, 30); place(drop, 'TOPLEFT', 22, y + 3)
    skin(drop, {.08, .08, .09, 1}, {g[1], g[2], g[3], .7})
    drop.plus = label(drop, '+', 0, 0, 30, 18); place(drop.plus, 'CENTER', drop, 'CENTER', 0, 0); try(drop.plus, 'SetJustifyH', 'CENTER')
    try(drop.plus, 'SetTextColor', g[1], g[2], g[3])
    dropTarget(drop)
    drop:SetScript('OnClick', acceptDrop)
    hover(drop, 'Add item', {'Drop an item from your bags here.'})
    page.drop = drop
    page.addBox = edit(page, 62, y, 250)
    try(page.addBox, 'SetMaxLetters', 255)
    page.addBox:SetScript('OnEnterPressed', function(self)
        if UI.Add(self:GetText()) then self:SetText('') end
        try(self, 'ClearFocus')
    end)
    page.addBox:SetScript('OnEscapePressed', function(self) self:SetText(''); try(self, 'ClearFocus') end)
    hover(page.addBox, 'Item link or ID', {'Shift-click an item while typing here, or enter its ID.'})
    page.addHint = dim(label(page.addBox, 'Item link or ID', 8, -5, 230, 12))
    page.addBox:SetScript('OnTextChanged', function(self) if self:GetText() == '' then page.addHint:Show() else page.addHint:Hide() end end)
    page.addButton = button(page, 'Add', 320, y, 64, function() if UI.Add(page.addBox:GetText()) then page.addBox:SetText('') end end)
    page.addMsg = label(page, '', 396, y - 5, 380, 12)

    -- column heads
    local hy = LIST_Y + 18
    local function head(text, x, w, right)
        local l = label(page, text, LIST_X + x, hy, w, 11); try(l, 'SetTextColor', g[1], g[2], g[3])
        if right then try(l, 'SetJustifyH', 'RIGHT') end
        return l
    end
    head('ITEM', COL.name, 200)
    head('IN BAGS', COL.bags - 20, 60, true)
    head('KEEP', COL.keep + 6, 50)
    page.priceHead = head('AH PRICE', COL.price, 110, true)
    head('PRIORITY', COL.up - 8, 70)
    head('X', COL.x + 6, 20)
    page.list = makeList(page)

    -- bottom: free slots / target, status, Clean up / Stop, the last run
    local by = LIST_Y - ROW * ROWS - 16
    local line = page:CreateTexture(nil, 'ARTWORK'); line:SetSize(LIST_W, 1); place(line, 'TOPLEFT', LIST_X, by + 6)
    local T = theme(); try(line, 'SetColorTexture', T.line[1], T.line[2], T.line[3], 1)
    page.free = label(page, '', 22, by - 6, 170, 13)
    page.freeHit = CreateFrame('Frame', nil, page); page.freeHit:SetSize(170, 20); place(page.freeHit, 'TOPLEFT', 22, by - 2)
    try(page.freeHit, 'EnableMouse', true)
    hover(page.freeHit, freeTip)
    page.status = label(page, '', 200, by - 6, 190, 13)
    try(page.status, 'SetWordWrap', false)
    page.statusHit = CreateFrame('Frame', nil, page); page.statusHit:SetSize(190, 20); place(page.statusHit, 'TOPLEFT', 200, by - 2)
    try(page.statusHit, 'EnableMouse', true)
    hover(page.statusHit, function() return D.StatusText(), {STATUS_TIPS[D.status] or ''} end)
    page.clean = button(page, 'Clean up', 400, by - 2, 100, function() D.CleanUp(); UI.Paint() end)
    hover(page.clean, function()
        if D.run and D.run.mode ~= 'all' then return 'Delete next', {'Deletes the next stack now.', 'One stack per click until Free slots is reached.'} end
        return 'Clean up', {'Deletes listed stacks until Free slots is reached.', 'One stack per click: click again for the next.'}
    end)
    page.cleanAll = button(page, 'Clean bags now', 506, by - 2, 130, function() D.CleanAll(); UI.Paint() end)
    hover(page.cleanAll, function()
        if D.run and D.run.mode == 'all' then return 'Delete next', {'Deletes the next stack now.', 'One stack per click until nothing listed may go.'} end
        return 'Clean bags now', {'Deletes all listed items from your bags, respecting Keep. Ignores the free-slot target.', 'One stack per click.'}
    end)
    page.stop = button(page, 'Stop', 642, by - 2, 102, function() D.Stop(); UI.Paint() end)
    hover(page.stop, 'Stop', {'Ends the clean up now.'})
    page.last = label(page, '', 22, by - 34, 600, 12)

    hookInsertLink()
    -- the Delete next prompt stands in for the page while a run waits and the page is closed
    if page.HookScript then
        page:HookScript('OnShow', function() UI.UpdatePrompt() end)
        page:HookScript('OnHide', function() UI.UpdatePrompt() end)
    end
    UI.Paint()
end

---------------------------------------------------------------------------------------------
-- Delete next prompt: a small button shown while a run waits and the page is not open (Auto
-- mostly). Left-click deletes the next stack (one per click), right-click stops, Shift-drag moves.
---------------------------------------------------------------------------------------------
local prompt
local function promptPos()
    local m = D.ModuleDB()
    if type(m.prompt) ~= 'table' then m.prompt = {} end
    return m.prompt
end
local function makePrompt()
    local g = gold()
    local f = CreateFrame('Button', 'NgcDestroyerPrompt', UIParent, 'BackdropTemplate')
    f:SetSize(260, 44)
    f:SetFrameStrata('HIGH')
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    local pos = promptPos()
    f:SetPoint(pos.point or 'CENTER', UIParent, pos.point or 'CENTER', pos.x or 0, pos.y or 180)
    skin(f, theme().bg, {g[1], g[2], g[3], .9})
    f.icon = f:CreateTexture(nil, 'ARTWORK'); f.icon:SetSize(32, 32); f.icon:SetPoint('LEFT', 6, 0)
    try(f.icon, 'SetTexCoord', .07, .93, .07, .93)
    f.title = label(f, '', 46, -6, 206, 12); try(f.title, 'SetWordWrap', false)
    f.sub = dim(label(f, '', 46, -24, 206, 11)); try(f.sub, 'SetWordWrap', false)
    try(f, 'SetHighlightTexture', WHITE)
    local hl = try(f, 'GetHighlightTexture'); if hl then try(hl, 'SetVertexColor', 1, 1, 1, .06) end
    f:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    f:RegisterForDrag('LeftButton')
    f:SetScript('OnDragStart', function(self) if IsShiftKeyDown and IsShiftKeyDown() then self.moving = true; self:StartMoving() end end)
    f:SetScript('OnDragStop', function(self)
        if not self.moving then return end
        self.moving = nil
        self:StopMovingOrSizing()
        local point, _, _, x, y = self:GetPoint(1)
        local p = promptPos(); p.point, p.x, p.y = point, x, y
        self.movedAt = GetTime and GetTime() or 0
    end)
    -- the click itself is the hardware event the delete needs
    f:SetScript('OnClick', function(self, mouse)
        if self.movedAt and GetTime and GetTime() - self.movedAt < .3 then return end
        if mouse == 'RightButton' then D.Stop() else D.DeleteNext() end
    end)
    hover(f, 'Delete next', {'Click: delete this stack (the game needs one click per stack).',
        'Right-click: stop.', 'Shift-drag: move.'})
    f:Hide()
    return f
end
function UI.UpdatePrompt()
    local pageOpen = UI.page and try(UI.page, 'IsVisible')
    local run, plan = D.run, D.plan
    if not run or pageOpen then
        if prompt then prompt:Hide() end
        return
    end
    prompt = prompt or makePrompt()
    local st = plan and plan.next
    if st then
        local _, _, icon = itemData(st.id)
        try(prompt.icon, 'SetTexture', icon or QUESTION)
        prompt.title:SetText(('Delete next: %s \195\151%d'):format(D.ItemLink(st.id, st.link):gsub('[%[%]]', ''), st.count))
    else
        try(prompt.icon, 'SetTexture', D.ICON)
        prompt.title:SetText('NgcDestroyer')
    end
    local free = plan and ('Free slots %d / %d'):format(plan.free, plan.target) or ''
    prompt.sub:SetText(('%s%s%s'):format(D.StatusText(), free ~= '' and ' \194\183 ' or '', free))
    prompt:Show()
end

D.OnChange(function(what)
    if what == 'items' or what == 'state' or what == 'plan' or what == 'rules' or what == 'settings' then
        UI.Paint()
        UI.UpdatePrompt()
    end
end)

if API and API.RegisterModule then
    API.RegisterModule({id = 'destroyer', name = 'NgcDestroyer', icon = D.ICON,
        description = 'Deletes the items you list to keep free bag slots.',
        Build = UI.Build, OnShow = UI.Refresh,
        -- NgcFarm 3.4: the icon in the session window opens this page only (no Clean up, no deleting).
        shortcut = {label = 'Destroyer', action = 'Open bag cleanup', Open = function() return API.Open('destroyer') end}})
end

-- Only a new key in SlashCmdList: never assign the global SlashCmdList itself (even to the same
-- table). That write taints the variable, and Blizzard's chat/macro code reads it when it runs any
-- non-secure slash command (ChatFrameUtil.ImportAllListsToHash), e.g. /tm from a macro button:
-- the protected SetRaidTarget then got blocked and blamed on this addon.
SLASH_NGCDESTROYER1, SLASH_NGCDESTROYER2 = '/ngcd', '/ngcdestroyer'
if SlashCmdList then
    SlashCmdList.NGCDESTROYER = function()
        if API and API.Open then API.Open('destroyer') end
    end
end
