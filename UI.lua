local _, ns = ...
-- The NgcDestroyer page in the NgcFarm window (sidebar -> Modules -> Destroyer), NgcFarm look
-- (NgcFarmAPI.UI). Top: Auto, Free slots, order, add / protect an item. Middle, in tabs: Your
-- list (the rules), Candidates (what may be deleted now, cheapest first), Never destroy, History.
-- Bottom: free slots / target, status, Clean up / Stop, the last run, then the clean-up offer,
-- Include all gray items, Maximum stack value and Auto-sell. Details live in short tooltips.
-- Deleting happens only in the OnClick handlers of the buttons here and of the Delete next prompt
-- (one stack per click: DeleteCursorItem needs that click); the page has no input hooks.
local D = ns.D
local UI = {}
D.UI = UI

local API = _G.NgcFarmAPI
local MEDIA = 'Interface\\AddOns\\NgcFarm_Destroyer\\Media\\'
D.ICON, D.LOGO = MEDIA .. 'destroyer', MEDIA .. 'destroyer_logo'
local WHITE = 'Interface\\Buttons\\WHITE8X8'
local QUESTION = 'Interface\\Icons\\INV_Misc_QuestionMark'
local ROW, ROWS = 26, 11
local VIEW_COLS, makeView                  -- (the tab lists, below)
local LIST_X, LIST_Y, LIST_W = 16, -186, 744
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
function UI.Protect(input)
    local ok, res, existed = D.Protect(input)
    if not ok then addMessage(res, true); return false end
    local name = itemData(res)
    addMessage((name or ('item ' .. res)) .. (existed and ' is already protected.' or ' is protected: never deleted.'))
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
        if r.protect then return 'Protected', {'Never deleted or offered, also when it is gray.'} end
        local rule, plan = r.rule, D.plan
        if not (rule and plan) then return nil end
        if plan.rule and plan.rule.id == rule.id then return 'Next to delete', {'Smallest stack Keep allows goes first.'} end
        if (plan.eligible[rule.id] or 0) == 0 then return 'Nothing to delete', {'Keep, or no stack in your bags that a clean-up may take.'} end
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
    r.protLabel = label(r, '|cff' .. GREEN_HEX .. 'PROTECTED|r', COL.keep - 4, -7, 110, 11); r.protLabel:Hide()
    r.price = label(r, '', COL.price, -7, 110, 12); try(r.price, 'SetJustifyH', 'RIGHT')
    r.priceHit = CreateFrame('Frame', nil, r); r.priceHit:SetSize(110, ROW); place(r.priceHit, 'TOPLEFT', COL.price, 0)
    try(r.priceHit, 'EnableMouse', true)
    hover(r.priceHit, function()
        local id = r.rule and r.rule.id or r.protect
        if not id then return nil end
        local ah, vendor = D.UnitPrices(id)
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
    r.remove:SetScript('OnClick', function()
        if r.rule then hideTip(); D.RemoveRule(r.rule.id)
        elseif r.protect then hideTip(); D.Unprotect(r.protect) end
    end)
    hover(r.remove, function()
        if r.protect then return 'Remove protection', {'The item can be deleted again (list or gray).'} end
        return 'Remove rule', {'Only the rule. The item stays in your bags.'}
    end)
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
    L.empty = dim(label(L, 'No items yet. Drag an item here from your bags. Gray items count when included.', 8, -10, LIST_W - 20, 12))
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
    done = GREEN_HEX, blocked = RED_HEX, limit = RED_HEX, selling = GOLD_HEX}
local STATUS_TIPS = {
    ready = 'Enough free slots.',
    below = 'Fewer free slots than the target. Click Clean up.',
    waiting = 'Click Delete next: the game deletes one stack per click.',
    cleaning = 'Waiting for the bags to confirm the delete.',
    target = 'Free slots reached the target.',
    none = 'No listed (or gray, if included) item in your bags.',
    keep = 'Keep stops every listed stack. No stacks are split.',
    locked = 'The next stack is locked. Waits until it is free.',
    cursor = 'You hold something on the cursor. Waits until it is empty.',
    failed = 'The game did not delete the stack. Stopped.',
    blocked = 'The game blocked the delete. Nothing is retried; click Clean up to try one stack.',
    stopped = 'Stopped by you.',
    autooff = 'Auto was turned off.',
    unreadable = 'The game does not show bag contents now.',
    done = 'Every listed stack that Keep allows is gone.',
    limit = 'Every stack left is worth more than Maximum stack value (or has no known price).',
    selling = 'Selling at the vendor: deleting waits until it is done.',
}

local function paintRows(page)
    local L, ordered, order = page.list, D.OrderedRules(), D.Order()
    local plan = D.plan
    local totals = plan and plan.scan.totals or {}
    local prot = {}                                  -- 1.5.0: protected items have their own tab
    local total = #ordered + #prot
    L.data = ordered
    L.offset = math.max(0, math.min(L.offset, total - ROWS))
    local manual = order == 'manual'
    for i = 1, ROWS do
        local idx = L.offset + i
        local row, e = L.rows[i], ordered[idx]
        local pid = not e and prot[idx - #ordered] or nil
        row.rule, row.protect = e and e.rule, pid
        if e then
            row.keep:Show(); row.protLabel:Hide(); row.up:Show(); row.down:Show()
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
        elseif pid then
            -- a protected item: never deleted or offered; X removes the protection
            local name, link, icon = itemData(pid)
            try(row.icon, 'SetTexture', icon or QUESTION)
            row.name:SetText(link and link:gsub('[%[%]]', '') or name or ('item:' .. pid))
            local n = totals[pid] or 0
            row.count:SetText(n > 0 and tostring(n) or ('|cff%s0|r'):format(DIM_HEX))
            row.keep:Hide(); row.protLabel:Show(); row.up:Hide(); row.down:Hide()
            row.price:SetText(shortMoney((D.UnitPrices(pid))))
            if D.selected == pid then row.sel:Show() else row.sel:Hide() end
            row.nextBar:Hide()
            try(row.name, 'SetAlpha', 1)
            row:Show()
        else
            row:Hide()
        end
    end
    if total == 0 then L.empty:Show() else L.empty:Hide() end
    if total > ROWS then
        local h = ROW * ROWS
        local th = math.max(16, h * ROWS / total)
        L.thumb:SetHeight(th)
        place(L.thumb, 'TOPRIGHT', 0, -(h - th) * L.offset / (total - ROWS))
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
    page.trash:SetChecked(D.TrashOn()); try(page.trash, 'Paint')
    page.gray:SetChecked(D.TrashIncluded()); try(page.gray, 'Paint')
    page.limit:SetChecked(D.LimitOn()); try(page.limit, 'Paint')
    page.sell:SetChecked(D.AutoSellOn()); try(page.sell, 'Paint')
    if not try(page.promptSlots, 'HasFocus') then page.promptSlots:SetText(tostring(D.PromptSlots())) end
    if not try(page.maxValue, 'HasFocus') then page.maxValue:SetText(UI.MoneyInput(D.MaxValue())) end
    local sale = D.Selling() and D.sell or D.lastSale
    if sale then
        page.sellInfo:SetText(('%s: %d stack%s, %d item%s, %s'):format(D.Selling() and 'Selling' or 'Last sale', sale.stacks,
            sale.stacks == 1 and '' or 's', sale.items, sale.items == 1 and '' or 's', money(sale.money or sale.value)))
    else
        page.sellInfo:SetText('')
    end
    setEnabled(page.trashNow, D.TrashOn())
    for key, b in pairs(page.orderButtons) do paintTab(b, D.Order() == key) end
    UI.PaintView(page)
    local plan = D.plan
    page.special:SetChecked(D.SpecialOn()); try(page.special, 'Paint')
    if page.bagCounter then page.bagCounter:SetChecked(D.BagCounterOn()); try(page.bagCounter, 'Paint') end
    if plan then
        page.free:SetText(D.FreeText(plan))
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

-- Free slots on the page: the counted sum against the target; with a specialty bag counted, the
-- split ordinary + specialty after it, so no free slot looks universal: Free slots: 19 (16+3) / 3.
function D.FreeText(plan)
    local s = plan.scan
    local hex = plan.free < plan.target and RED_HEX or GREEN_HEX
    local split = ''
    if s and s.spec and s.spec.equipped and s.spec.counted then
        split = (' |cff%s(%d+%d)|r'):format(DIM_HEX, s.regular.free, s.spec.free)
    end
    return ('Free slots: |cff%s%d|r%s / %d'):format(hex, plan.free, split, plan.target)
end
-- Free slots split for tooltips: the sum, then ordinary / the specialty bag (one place for every view).
function D.BagLines(s)
    local lines = {('Free bag slots: %d of %d.'):format(s.free, s.slots)}
    if s.regular then lines[#lines + 1] = ('  Ordinary bags: %d of %d.'):format(s.regular.free, s.regular.slots) end
    local spec = s.spec
    if spec and spec.equipped then
        local name = D.SPECIAL_NAMES[spec.kind] or D.SPECIAL_NAMES.unknown
        lines[#lines + 1] = ('  %s: %d of %d%s.'):format(name, spec.free, spec.slots, spec.counted and '' or ' (not counted)')
        lines[#lines + 1] = ('  Its slots take %s: other loot needs an ordinary slot.'):format(D.SPECIAL_TAKES[spec.kind] or D.SPECIAL_TAKES.unknown)
    else
        lines[#lines + 1] = '  Specialty bag: none.'
    end
    return lines
end

local function freeTip()
    local plan = D.plan
    if not plan then return 'Free slots', {} end
    local s = plan.scan
    local lines = D.BagLines(s)
    lines[#lines + 1] = ('Target: %d.'):format(plan.target)
    for _, pool in ipairs(s.special) do
        lines[#lines + 1] = ('%s: %d of %d free (not counted).'):format(D.PoolName(pool), pool.free, pool.slots)
    end
    if plan.next then
        local name = itemData(plan.next.id)
        lines[#lines + 1] = ('Next: %dx %s%s.'):format(plan.next.count, name or ('item:' .. plan.next.id), plan.rule and plan.rule.trash and ' (gray)' or '')
    end
    return 'Free slots', lines
end

---------------------------------------------------------------------------------------------
-- Tabs (1.5.0): Your list | Candidates | Never destroy | History. The other tabs use one plain
-- list: icon, name, three columns, an action button. Selecting a row only marks it.
---------------------------------------------------------------------------------------------
VIEW_COLS = {{x = 34, w = 300}, {x = 354, w = 80, right = true}, {x = 446, w = 110, right = true}, {x = 572, w = 120}, {x = 692, w = 50}}
local VIEW_HEADS = {
    candidates = {'ITEM', 'COUNT', 'VALUE', 'REASON', ''},
    protected = {'ITEM', 'IN BAGS', 'VENDOR', '', 'X'},
    destroyed = {'ITEM (ID)', 'COUNT', 'VALUE', 'WHEN', ''},
    sold = {'ITEM (ID)', 'COUNT', 'VALUE', 'WHEN', ''},
}
UI.view, UI.historyKind = 'rules', 'destroyed'
-- Copper as text for the Maximum stack value box (re-readable by D.ParseMoney).
function UI.MoneyInput(c)
    c = tonumber(c) or 0
    local g, sv, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local t = {}
    if g > 0 then t[#t + 1] = g .. 'g' end
    if sv > 0 then t[#t + 1] = sv .. 's' end
    if cc > 0 or #t == 0 then t[#t + 1] = cc .. 'c' end
    return table.concat(t, ' ')
end
-- The reason a stack qualifies: Your list, Trash or both (an item that is both counts once).
function UI.Reason(e)
    if e.list and e.trash then return 'Your list, Trash' end
    return e.list and 'Your list' or 'Trash'
end

function makeView(parent)
    local V = CreateFrame('Frame', nil, parent)
    place(V, 'TOPLEFT', LIST_X, LIST_Y)
    V:SetSize(LIST_W, ROW * ROWS)
    V.rows, V.offset = {}, 0
    try(V, 'EnableMouseWheel', true)
    V:SetScript('OnMouseWheel', function(self, delta) self.offset = self.offset - (delta or 0) * 3; UI.Paint() end)
    local g = gold()
    for i = 1, ROWS do
        local r = CreateFrame('Button', nil, V)
        r:SetSize(LIST_W - 10, ROW); place(r, 'TOPLEFT', 0, -(i - 1) * ROW)
        local bg = r:CreateTexture(nil, 'BACKGROUND'); try(bg, 'SetAllPoints'); try(bg, 'SetColorTexture', 1, 1, 1, i % 2 == 0 and .03 or 0)
        r.sel = r:CreateTexture(nil, 'BORDER'); try(r.sel, 'SetAllPoints'); try(r.sel, 'SetColorTexture', g[1], g[2], g[3], .16); r.sel:Hide()
        r.iconButton = CreateFrame('Button', nil, r); r.iconButton:SetSize(22, 22); place(r.iconButton, 'LEFT', 6, 0)
        r.icon = r.iconButton:CreateTexture(nil, 'ARTWORK'); try(r.icon, 'SetAllPoints'); try(r.icon, 'SetTexCoord', .07, .93, .07, .93)
        r.iconButton:SetScript('OnEnter', function(self)
            local d = r.data
            if not (d and GameTooltip) then return end
            GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
            if d.bag and GameTooltip.SetBagItem then GameTooltip:SetBagItem(d.bag, d.slot)
            elseif GameTooltip.SetItemByID then GameTooltip:SetItemByID(d.id) else GameTooltip:SetHyperlink('item:' .. d.id) end
            GameTooltip:Show()
        end)
        r.iconButton:SetScript('OnLeave', hideTip)
        r.cols = {}
        for c = 1, 4 do
            local col = VIEW_COLS[c]
            r.cols[c] = label(r, '', col.x, -7, col.w, c == 1 and 13 or 12)
            try(r.cols[c], 'SetWordWrap', false)
            if col.right then try(r.cols[c], 'SetJustifyH', 'RIGHT') end
        end
        r.action = button(r, '', VIEW_COLS[5].x - 20, -1, 74, function() if r.data and r.data.Action then r.data.Action() end end)
        try(r.action, 'SetHeight', 22)
        hover(r.action, function() local d = r.data; if d and d.actionTip then return d.actionTip[1], {d.actionTip[2]} end end)
        -- selecting a row only marks it: nothing is deleted
        r:SetScript('OnClick', function() if r.data then UI.viewSelected = r.data.key; UI.Paint() end end)
        r:Hide()
        V.rows[i] = r
    end
    V.empty = dim(label(V, '', 8, -10, LIST_W - 20, 12))
    V:Hide()
    return V
end

local function tabButton(page, key, text, x, w, tipLines)
    local b = button(page, text, x, -140, w, function() UI.view = key; UI.viewSelected = nil; page.view.offset = 0; UI.Paint() end)
    hover(b, text, tipLines)
    page.tabs[key] = b
    return b
end
function UI.BuildTabs(page)
    page.tabs = {}
    tabButton(page, 'rules', 'Your list', 16, 96, {'The items you listed, with Keep and the order.'})
    tabButton(page, 'candidates', 'Candidates', 116, 100, {'What may be deleted now, cheapest stack first.', 'Selecting a row deletes nothing.'})
    tabButton(page, 'protected', 'Never destroy', 220, 112, {'Item IDs never deleted, offered or sold.'})
    tabButton(page, 'history', 'History', 336, 84, {'The last 100 confirmed deletes, and sales apart.'})
    page.histDestroyed = button(page, 'Destroyed', 470, -140, 92, function() UI.historyKind = 'destroyed'; page.view.offset = 0; UI.Paint() end)
    page.histSold = button(page, 'Sold', 566, -140, 70, function() UI.historyKind = 'sold'; page.view.offset = 0; UI.Paint() end)
    page.histClear = button(page, 'Clear history', 640, -140, 110, function() D.ClearHistory(UI.historyKind); UI.Paint() end)
    hover(page.histClear, 'Clear history', {'Clears the list shown (Destroyed or Sold).', 'It is only a record: it cannot bring items back.'})
    page.histNote = dim(label(page, 'A record only: deleted items cannot be restored.', 760, -145, 260, 11))
end

-- The data of the other tabs: {key, id, bag, slot, icon, cols = {4 texts}, alpha, actionText, Action, actionTip}
local function viewData()
    local out = {}
    if UI.view == 'candidates' then
        local plan = D.trash.plan
        for _, e in ipairs(plan and plan.list or {}) do
            local name, link = itemData(e.id)
            local reason = UI.Reason(e)
            if e.total == nil then reason = reason .. ' (no price)' elseif e.skipped then reason = reason .. ' (Next)' end
            out[#out + 1] = {key = e.key, id = e.id, bag = e.bag, slot = e.slot, alpha = (e.total == nil or e.skipped) and .5 or 1,
                cols = {link and link:gsub('[%[%]]', '') or name or ('item:' .. e.id), '\195\151' .. e.count, shortMoney(e.total), reason},
                actionText = 'Protect', Action = function() D.ProtectStack(e.id) end,
                actionTip = {'Protect', 'Adds the item to Never destroy: never deleted, offered or sold.'}}
        end
    elseif UI.view == 'protected' then
        local totals = D.plan and D.plan.scan.totals or {}
        for _, id in ipairs(D.Protected()) do
            local name, link = itemData(id)
            local _, unit = D.ItemQualityPrice(id)
            out[#out + 1] = {key = 'p' .. id, id = id, cols = {link and link:gsub('[%[%]]', '') or name or ('item:' .. id),
                tostring(totals[id] or 0), shortMoney(unit), ''}, actionText = 'x', Action = function() D.Unprotect(id) end,
                actionTip = {'Remove from Never destroy', 'The item may be deleted or sold again (list or gray).'}}
        end
    elseif UI.view == 'history' then
        for i, h in ipairs(D.History(UI.historyKind) or {}) do
            local when = date and date('%Y-%m-%d %H:%M', h.t) or tostring(h.t)
            out[#out + 1] = {key = 'h' .. i, id = h.id, cols = {('%s (%d)'):format(h.name or ('item:' .. h.id), h.id), '\195\151' .. h.count,
                shortMoney(h.value), when}}
        end
    end
    return out
end
UI.ViewData = viewData

function UI.PaintView(page)
    local rules = UI.view == 'rules'
    for _, h in ipairs(page.ruleHeads) do if rules then h:Show() else h:Hide() end end
    for key, b in pairs(page.tabs) do paintTab(b, UI.view == key) end
    local hist = UI.view == 'history'
    for _, b in ipairs({page.histDestroyed, page.histSold, page.histClear, page.histNote}) do if hist then b:Show() else b:Hide() end end
    if hist then paintTab(page.histDestroyed, UI.historyKind == 'destroyed'); paintTab(page.histSold, UI.historyKind == 'sold') end
    if rules then
        page.list:Show(); page.view:Hide()
        for _, h in ipairs(page.viewHeads) do h:Hide() end
        paintRows(page)
        return
    end
    page.list:Hide(); page.view:Show()
    local heads = VIEW_HEADS[hist and UI.historyKind or UI.view]
    for i, h in ipairs(page.viewHeads) do h:SetText(heads[i]); h:Show() end
    local V, data = page.view, viewData()
    V.offset = math.max(0, math.min(V.offset, #data - ROWS))
    for i = 1, ROWS do
        local r, d = V.rows[i], data[V.offset + i]
        r.data = d
        if d then
            local _, _, icon = itemData(d.id)
            try(r.icon, 'SetTexture', icon or QUESTION)
            for c = 1, 4 do r.cols[c]:SetText(d.cols[c] or '') end
            try(r.cols[1], 'SetAlpha', d.alpha or 1)
            if d.actionText then r.action:SetText(d.actionText); r.action:Show() else r.action:Hide() end
            if UI.viewSelected == d.key then r.sel:Show() else r.sel:Hide() end
            r:Show()
        else
            r:Hide()
        end
    end
    local EMPTY = {candidates = 'Nothing may be deleted now (Never destroy, Keep, value limit and locks apply).',
        protected = 'No protected items. Use Protect next to Add, in the offer or on Candidates.',
        history = UI.historyKind == 'sold' and 'No sales yet.' or 'No deletes yet.'}
    V.empty:SetText(#data == 0 and EMPTY[UI.view] or '')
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
    dim(label(page, 'Deletes the items you list, and gray items when included.', 70, -36, 500, 12))

    -- settings row
    local y = -72
    local autoLabel = label(page, 'Auto', 22, y - 4, 40, 13)
    if kit().toggle then page.auto = kit().toggle(page, 62, y - 2) else
        page.auto = CreateFrame('CheckButton', nil, page, 'UICheckButtonTemplate'); page.auto:SetPoint('TOPLEFT', 62, y)
    end
    page.auto:SetScript('OnClick', function(self) try(self, 'Paint'); D.SetAuto(self:GetChecked()); UI.Paint() end)
    hover(page.auto, 'Auto', {'Below the target: a Delete next button, one stack per click.', 'This character only.'})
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
    hover(page.slots, 'Free slots', {'Free slots to keep in your bags: backpack and ordinary bags,', 'plus the specialty bag when included. Never the bank.'})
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
    hover(page.addButton, 'Add', {'Adds the item to the list (deleted, respecting Keep).'})
    page.protectButton = button(page, 'Protect', 390, y, 80, function()
        local kind, id = GetCursorInfo()
        if kind == 'item' and id then ClearCursor(); UI.Protect(id); return end   -- an item held on the cursor
        if UI.Protect(page.addBox:GetText()) then page.addBox:SetText('') end
    end)
    hover(page.protectButton, 'Protect (Never destroy)', {'Never delete, offer or sell this item ID, also when it is gray or listed.',
        'Wins over the list and Auto-sell. Click with an item on the cursor, or use the box.', 'See and remove them on the Never destroy tab.'})
    page.addMsg = label(page, '', 478, y - 5, 300, 12)

    -- column heads
    local hy = LIST_Y + 18
    local function head(text, x, w, right)
        local l = label(page, text, LIST_X + x, hy, w, 11); try(l, 'SetTextColor', g[1], g[2], g[3])
        if right then try(l, 'SetJustifyH', 'RIGHT') end
        return l
    end
    page.priceHead = head('AH PRICE', COL.price, 110, true)
    page.ruleHeads = {head('ITEM', COL.name, 200), head('IN BAGS', COL.bags - 20, 60, true), head('KEEP', COL.keep + 6, 50),
        page.priceHead, head('PRIORITY', COL.up - 8, 70), head('X', COL.x + 6, 20)}
    page.list = makeList(page)
    page.viewHeads = {}
    for i, c in ipairs(VIEW_COLS) do page.viewHeads[i] = head('', c.x, c.w, c.right) end
    page.view = makeView(page)
    UI.BuildTabs(page)

    -- bottom: free slots / target, status, Clean up / Stop, the last run
    local by = LIST_Y - ROW * ROWS - 16
    local line = page:CreateTexture(nil, 'ARTWORK'); line:SetSize(LIST_W, 1); place(line, 'TOPLEFT', LIST_X, by + 6)
    local T = theme(); try(line, 'SetColorTexture', T.line[1], T.line[2], T.line[3], 1)
    page.free = label(page, '', 22, by - 6, 176, 13)
    page.freeHit = CreateFrame('Frame', nil, page); page.freeHit:SetSize(176, 20); place(page.freeHit, 'TOPLEFT', 22, by - 2)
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
    page.last = label(page, '', 22, by - 34, 380, 12)
    -- Include specialty bag (1.6.0): Reagent / Soul / Leatherworking Bag in Free slots and the threshold
    label(page, 'Include specialty bag', 420, by - 34, 150, 13)
    if kit().toggle then page.special = kit().toggle(page, 572, by - 32) else
        page.special = CreateFrame('CheckButton', nil, page, 'UICheckButtonTemplate'); page.special:SetPoint('TOPLEFT', 572, by - 30)
    end
    page.special:SetScript('OnClick', function(self) try(self, 'Paint'); D.SetSpecialBag(self:GetChecked()); UI.Paint() end)
    hover(page.special, 'Include specialty bag', {'On: free slots of your Reagent, Soul or Leatherworking Bag count in Free slots',
        'and the prompt threshold. Its slots take only matching items. Off: ordinary bags only.'})
    -- 1.7.0: an extra number above Blizzard's free-slot count on the backpack button (BagCounter.lua)
    label(page, 'Show regular bag slots above Blizzard counter', 636, by - 34, 300, 13)
    if kit().toggle then page.bagCounter = kit().toggle(page, 940, by - 32) else
        page.bagCounter = CreateFrame('CheckButton', nil, page, 'UICheckButtonTemplate'); page.bagCounter:SetPoint('TOPLEFT', 940, by - 30)
    end
    page.bagCounter:SetScript('OnClick', function(self) try(self, 'Paint'); D.SetBagCounter(self:GetChecked()); UI.Paint() end)
    hover(page.bagCounter, 'Show regular bag slots above Blizzard counter', {'A second number in the top right corner of the backpack button (Blizzard\'s is at the bottom):',
        'free slots of your backpack and regular bags only. Never the Reagent Bag or another specialty bag,',
        'whatever Include specialty bag says. Blizzard\'s number stays as it is.'})

    -- clean-up offer, gray items, value limit, selling (1.4.0 / 1.5.0)
    local function toggle(x, y)
        if kit().toggle then return kit().toggle(page, x, y - 2) end
        local c = CreateFrame('CheckButton', nil, page, 'UICheckButtonTemplate'); c:SetPoint('TOPLEFT', x, y); return c
    end
    local ty = by - 70
    local tline = page:CreateTexture(nil, 'ARTWORK'); tline:SetSize(LIST_W, 1); place(tline, 'TOPLEFT', LIST_X, ty + 12)
    try(tline, 'SetColorTexture', T.line[1], T.line[2], T.line[3], 1)
    label(page, 'Offer to delete cheapest trash when bags are full', 22, ty - 4, 340, 13)
    page.trash = toggle(366, ty)
    page.trash:SetScript('OnClick', function(self) try(self, 'Paint'); D.SetTrashOffer(self:GetChecked()); UI.Paint() end)
    hover(page.trash, 'Offer to delete cheapest trash when bags are full', {'When your free bag slots (see Free slots) reach the threshold, a window offers',
        'the stack with the lowest vendor value (price x pieces): listed items, and gray items when included.',
        'Deletes only when you click Delete. Cancel: no new offer until free slots rise above the threshold.'})
    label(page, 'Prompt when free bag slots are at or below', 420, ty - 4, 280, 13)
    page.promptSlots = edit(page, 700, ty, 36, true)
    try(page.promptSlots, 'SetMaxLetters', 2)
    local function commitPrompt(self)
        if not D.SetPromptSlots(self:GetText()) then
            self:SetText(tostring(D.PromptSlots()))
            addMessage(('Prompt threshold: 0 to %d.'):format(D.PROMPT_MAX), true)
        end
    end
    page.promptSlots:SetScript('OnEnterPressed', function(self) commitPrompt(self); try(self, 'ClearFocus') end)
    page.promptSlots:SetScript('OnEditFocusLost', commitPrompt)
    page.promptSlots:SetScript('OnEscapePressed', function(self) self:SetText(tostring(D.PromptSlots())); try(self, 'ClearFocus') end)
    hover(page.promptSlots, 'Prompt when free bag slots are at or below', {'0 = when your bags are full. 2 = already at 2 free slots.',
        'Counts the same free slots as Free slots (specialty bag only when included).'})
    page.trashNow = button(page, 'Offer now', 750, ty, 100, function()
        local ok, why = D.OfferTrash()
        if not ok and why then addMessage(why, false); D.Say(why) end
    end)
    hover(page.trashNow, 'Offer now', {'Starts a clean-up now, at any number of free slots.', 'Forgets Next skips and lifts a Cancel. Chat: /ngcd trash'})
    local gy = ty - 30
    label(page, 'Include all gray items', 22, gy - 4, 340, 13)
    page.gray = toggle(366, gy)
    page.gray:SetScript('OnClick', function(self) try(self, 'Paint'); D.SetIncludeTrash(self:GetChecked()); UI.Paint() end)
    hover(page.gray, 'Include all gray items', {'Besides the items on your list, also includes all gray items (trash), without adding them to the list manually.'})
    label(page, 'Maximum stack value', 420, gy - 4, 150, 13)
    page.limit = toggle(572, gy)
    page.limit:SetScript('OnClick', function(self) try(self, 'Paint'); D.SetLimitOn(self:GetChecked()); UI.Paint() end)
    hover(page.limit, 'Maximum stack value', {'On: stacks worth more than this (vendor price x pieces) are never', 'offered or deleted. A stack without a known price is not deleted either.',
        'Destroying only: selling at vendors ignores it.'})
    page.maxValue = edit(page, 618, gy, 96)
    try(page.maxValue, 'SetMaxLetters', 16)
    local function commitValue(self)
        local c = D.ParseMoney(self:GetText())
        if not (c and D.SetMaxValue(c)) then addMessage('Maximum stack value: e.g. 1g 50s, 75s or 1.5', true) end
        self:SetText(UI.MoneyInput(D.MaxValue()))
    end
    page.maxValue:SetScript('OnEnterPressed', function(self) commitValue(self); try(self, 'ClearFocus') end)
    page.maxValue:SetScript('OnEditFocusLost', commitValue)
    page.maxValue:SetScript('OnEscapePressed', function(self) self:SetText(UI.MoneyInput(D.MaxValue())); try(self, 'ClearFocus') end)
    hover(page.maxValue, 'Maximum stack value', {'Gold, silver, copper: 1g 50s, 75s, 20c or 1.5 (gold).', 'Used only while the switch is on.'})
    local sy = gy - 30
    label(page, 'Auto-sell eligible items at vendors', 22, sy - 4, 340, 13)
    page.sell = toggle(366, sy)
    page.sell:SetScript('OnClick', function(self) try(self, 'Paint'); D.SetAutoSell(self:GetChecked()); UI.Paint() end)
    hover(page.sell, 'Auto-sell eligible items at vendors', {'When a vendor opens, sells your listed items and (when included) gray items.',
        'Never destroy items are never sold. Keep: only the pieces above it are sold.', 'Maximum stack value does not apply. Unsold items stay in your bags.'})
    page.sellInfo = dim(label(page, '', 420, sy - 4, 580, 12)); try(page.sellInfo, 'SetWordWrap', false)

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
        prompt.title:SetText(('Delete next: %s \195\151%d'):format((D.ItemLink(st.id, st.link):gsub('[%[%]]', '')), st.count))
    else
        try(prompt.icon, 'SetTexture', D.ICON)
        prompt.title:SetText('NgcFarm Destroyer')
    end
    local free = plan and ('Free slots %d / %d'):format(plan.free, plan.target) or ''
    prompt.sub:SetText(('%s%s%s'):format(D.StatusText(), free ~= '' and ' \194\183 ' or '', free))
    prompt:Show()
end

---------------------------------------------------------------------------------------------
-- Offer window: one frame, changed in place. Icon, name, pieces, total vendor value, why it
-- qualifies; Delete (the click is the hardware event DeleteCursorItem needs), Next (skip it in this
-- clean-up), Protect (Never destroy) and Cancel. Shift-drag moves.
---------------------------------------------------------------------------------------------
local offerFrame
local function offerPos()
    local m = D.ModuleDB()
    if type(m.trashPos) ~= 'table' then m.trashPos = {} end
    return m.trashPos
end
local function makeOffer()
    local g, T = gold(), theme()
    local f = CreateFrame('Frame', 'NgcDestroyerTrashOffer', UIParent, 'BackdropTemplate')
    f:SetSize(400, 146)
    f:SetFrameStrata('DIALOG')
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    try(f, 'EnableMouse', true)
    local pos = offerPos()
    f:SetPoint(pos.point or 'CENTER', UIParent, pos.point or 'CENTER', pos.x or 0, pos.y or 80)
    skin(f, T.bg, {g[1], g[2], g[3], .9})
    f.head = label(f, 'Free a bag slot: delete this stack?', 12, -10, 376, 13); try(f.head, 'SetTextColor', g[1], g[2], g[3])
    f.iconButton = CreateFrame('Button', nil, f); f.iconButton:SetSize(36, 36); place(f.iconButton, 'TOPLEFT', 12, -32)
    f.icon = f.iconButton:CreateTexture(nil, 'ARTWORK'); try(f.icon, 'SetAllPoints'); try(f.icon, 'SetTexCoord', .07, .93, .07, .93)
    f.iconButton:SetScript('OnEnter', function(self)
        local o = D.trash.offer
        if not (o and GameTooltip) then return end
        GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
        if GameTooltip.SetBagItem then GameTooltip:SetBagItem(o.bag, o.slot) else GameTooltip:SetHyperlink('item:' .. o.id) end
        GameTooltip:Show()
    end)
    f.iconButton:SetScript('OnLeave', hideTip)
    f.name = label(f, '', 56, -32, 332, 13); try(f.name, 'SetWordWrap', false)
    f.value = label(f, '', 56, -52, 332, 12)
    f.reason = dim(label(f, '', 56, -70, 332, 11))
    f.note = dim(label(f, '', 12, -90, 376, 11)); try(f.note, 'SetWordWrap', false)
    f.delete = button(f, 'Delete', 12, -110, 90, function() return D.DeleteTrash() end)
    f.next = button(f, 'Next', 106, -110, 90, function() return D.SkipTrash() end)
    f.protect = button(f, 'Protect', 200, -110, 90, function() local o = D.trash.offer; if o then return D.ProtectStack(o.id) end end)
    f.cancel = button(f, 'Cancel', 294, -110, 94, function() return D.CancelTrash() end)
    hover(f.delete, 'Delete', {'Deletes this whole stack (one free slot).', 'Checks the slot, the rules and your bags again first.'})
    hover(f.next, 'Next', {'Skips this stack in this clean-up and shows the next one.', 'Not saved: a new clean-up offers it again.'})
    hover(f.protect, 'Protect', {'Adds the item to Never destroy: never deleted, offered or sold', '(also when it is gray or on your list). Shows the next stack.'})
    hover(f.cancel, 'Cancel', {'Nothing is deleted. No automatic offer until your free slots rise', 'above the threshold and drop again, or Offer now (/ngcd trash).'})
    f:RegisterForDrag('LeftButton')
    f:SetScript('OnDragStart', function(self) if IsShiftKeyDown and IsShiftKeyDown() then self.moving = true; self:StartMoving() end end)
    f:SetScript('OnDragStop', function(self)
        if not self.moving then return end
        self.moving = nil
        self:StopMovingOrSizing()
        local point, _, _, x, y = self:GetPoint(1)
        local p = offerPos(); p.point, p.x, p.y = point, x, y
    end)
    f:Hide()
    return f
end
function UI.UpdateTrash()
    local t, o = D.trash, D.trash.offer
    if not (o and D.TrashOn()) then
        if offerFrame then offerFrame:Hide() end
        return
    end
    offerFrame = offerFrame or makeOffer()
    local _, _, icon = itemData(o.id)
    try(offerFrame.icon, 'SetTexture', icon or QUESTION)
    offerFrame.name:SetText(('%s \195\151%d'):format((D.ItemLink(o.id, o.link):gsub('[%[%]]', '')), o.count))
    offerFrame.value:SetText(('Value: %s  |cff%s(%s each)|r'):format(money(o.total), DIM_HEX, money(o.unit)))
    local deleting = D.pending ~= nil and D.pending.run == t.run
    offerFrame.reason:SetText('Why: ' .. UI.Reason(o))
    offerFrame.note:SetText(D.TRASH_NOTES[deleting and 'deleting' or D.Selling() and 'selling' or t.note] or 'The stack with the lowest vendor value.')
    setEnabled(offerFrame.delete, not deleting and not D.Selling())
    setEnabled(offerFrame.next, not deleting)
    setEnabled(offerFrame.protect, not deleting)
    offerFrame:Show()
end

D.OnChange(function(what)
    if what == 'items' or what == 'state' or what == 'plan' or what == 'rules' or what == 'settings' then
        UI.Paint()
        UI.UpdatePrompt()
    end
    if what == 'trash' or what == 'items' or what == 'settings' then UI.UpdateTrash() end
    if what == 'trash' or what == 'history' then UI.Paint() end      -- Candidates / History tabs, Auto-sell line
end)

if API and API.RegisterModule then
    API.RegisterModule({id = 'destroyer', name = 'Destroyer', icon = D.ICON,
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
    SlashCmdList.NGCDESTROYER = function(msg)
        if type(msg) == 'string' and msg:lower():match('^%s*trash%s*$') then      -- /ngcd trash: the trash offer now
            local ok, why = D.OfferTrash()
            if not ok and why then D.Say(why) end
            return
        end
        if API and API.Open then API.Open('destroyer') end
    end
end
