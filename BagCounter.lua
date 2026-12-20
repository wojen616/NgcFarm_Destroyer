local addonName, ns = ...
-- NgcDestroyer 1.7.0: "Show regular bag slots above Blizzard counter".
-- An extra number on Blizzard's backpack button, in its top right corner (1.8.1; 1.7.0 put it right
-- above Blizzard's own free-slot count MainMenuBarBackpackButton.FreeSlots "(24)", too faint there). Ours =
-- free slots of the backpack and the regular bags only (D.RegularBagSpace): no Reagent Bag, Soul
-- Bag, Leatherworking Bag or other specialty bag, never the bank.
--  * Blizzard's counter is never touched: no SetText/SetPoint/Hide on it, no hook on its code or
--    its tooltip. Only anchored to.
--  * one small frame of ours on the button (so the button's scale, Edit Mode size and UI scale
--    apply to it as to Blizzard's number); it takes no clicks (a click, a drag or a dropped item
--    goes through to the button), it only reacts to the mouse over the number itself for its own
--    tooltip.
--  * off by default; turned off -> the frame is hidden and updates stop.
--  * a different colour, bigger, thick outline and no brackets: never a copy of Blizzard's number.
local D = ns.D
local C = {}
D.BagCounter = C

C.COLOR = {.25, .95, 1}            -- bright cyan; Blizzard's number is white
C.SIZE_UP = 3                      -- px larger than Blizzard's NumberFontNormal
C.FLAGS = 'THICKOUTLINE'           -- thick black outline + shadow: readable on any bag icon
C.NAME = 'NgcDestroyerBagCounter'

local function try(obj, method, ...)
    local fn = obj and obj[method]
    if type(fn) == 'function' then return pcall(fn, obj, ...) end
end

function C.Button() return _G.MainMenuBarBackpackButton end

-- Where ours sits (1.8.1, after the first look in game): the top right corner of the button,
-- away from Blizzard's number at the bottom, the same place whether Blizzard's number is shown,
-- hidden or missing.
C.INSET = 2                        -- px in from the button's corner
function C.Anchor(f, btn)
    try(f, 'ClearAllPoints')
    f:SetPoint('TOPRIGHT', btn, 'TOPRIGHT', -C.INSET, -C.INSET)
    f.anchoredTo = 'corner'
end

local function showTip(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, 'ANCHOR_LEFT')
    try(GameTooltip, 'SetText', 'Free slots in regular bags', 1, 1, 1)
    local free, slots, unreadable = D.RegularBagSpace()
    if unreadable then
        try(GameTooltip, 'AddLine', 'The game hides some bag data right now.', .8, .8, .8, true)
    else
        try(GameTooltip, 'AddLine', ('%d of %d free: backpack and regular bags.'):format(free, slots), .8, .8, .8, true)
    end
    try(GameTooltip, 'AddLine', 'No Reagent, Soul, Leatherworking or other specialty bag. The number at the bottom is Blizzard\'s.', .6, .6, .6, true)
    GameTooltip:Show()
end
local function hideTip(self)
    if GameTooltip and (not GameTooltip.GetOwner or GameTooltip:GetOwner() == self) then GameTooltip:Hide() end
end

-- Our frame on the button: created once, on the first time the counter is on and the button exists.
function C.Ensure()
    if C.frame then return C.frame end
    local btn = C.Button()
    if not btn then return nil end
    local f = CreateFrame('Frame', C.NAME, btn)
    local lvl = select(2, try(btn, 'GetFrameLevel'))
    if type(lvl) == 'number' then try(f, 'SetFrameLevel', lvl + 3) end
    f.text = f:CreateFontString(nil, 'OVERLAY', 'NumberFontNormal')
    try(f.text, 'SetPoint', 'CENTER', f, 'CENTER', 0, 0)
    try(f.text, 'SetTextColor', C.COLOR[1], C.COLOR[2], C.COLOR[3])
    -- bigger and bolder than Blizzard's number: same typeface, +3 px, thick outline, shadow
    local okFont, path, size = try(f.text, 'GetFont')
    if okFont and type(path) == 'string' and type(size) == 'number' and size > 0 then
        try(f.text, 'SetFont', path, size + C.SIZE_UP, C.FLAGS)
        f.fontSize = size + C.SIZE_UP
    end
    try(f.text, 'SetShadowColor', 0, 0, 0, 1)
    try(f.text, 'SetShadowOffset', 1, -1)
    try(f.text, 'SetJustifyH', 'CENTER')
    try(f, 'SetSize', 20, 12)
    -- never a click: only the pointer over the number itself, for our tooltip. A client without
    -- the split mouse switches gets no tooltip rather than a frame that eats clicks.
    try(f, 'EnableMouse', false)
    if type(f.SetMouseClickEnabled) == 'function' and type(f.SetMouseMotionEnabled) == 'function' then
        try(f, 'SetMouseClickEnabled', false)
        try(f, 'SetMouseMotionEnabled', true)
        f.tooltip = true
        f:SetScript('OnEnter', showTip)
        f:SetScript('OnLeave', hideTip)
    end
    -- the bag bar shown again, a new layout: anchor and number again
    if btn.HookScript then btn:HookScript('OnShow', function() C.Refresh() end) end
    C.frame = f
    return f
end

-- Text, size and place now (hidden while the setting is off).
function C.Update()
    local f = C.frame
    if not D.BagCounterOn() then
        if f then f:Hide() end
        return
    end
    f = C.Ensure()
    if not f then return end
    local btn = C.Button()
    local free, _, unreadable = D.RegularBagSpace()
    f.value = not unreadable and free or nil
    f.text:SetText(unreadable and '?' or tostring(free))
    local ok, w = try(f.text, 'GetStringWidth')
    local ok2, h = try(f.text, 'GetStringHeight')
    w = ok and type(w) == 'number' and w > 0 and w or 14
    h = ok2 and type(h) == 'number' and h > 0 and h or 12
    try(f, 'SetSize', math.ceil(w) + 4, math.ceil(h) + 2)
    C.Anchor(f, btn)
    f:Show()
end

-- One update per frame (Blizzard waits a frame too when bags move around).
local pending
function C.Refresh()
    if pending then return end
    if not (D.BagCounterOn() or (C.frame and C.frame:IsShown())) then return end
    pending = true
    local function go() pending = nil; C.Update() end
    if C_Timer and C_Timer.After then C_Timer.After(0, go) else go() end
end

local events = CreateFrame('Frame')
-- bag contents, a bag put on / swapped / taken off, entering the world and /reload, UI scale,
-- resolution, Edit Mode layout, Blizzard's own counter turned on or off
for _, e in ipairs({'PLAYER_ENTERING_WORLD', 'BAG_UPDATE_DELAYED', 'BAG_CONTAINER_UPDATE',
        'UI_SCALE_CHANGED', 'DISPLAY_SIZE_CHANGED', 'CVAR_UPDATE', 'EDIT_MODE_LAYOUTS_UPDATED'}) do
    pcall(events.RegisterEvent, events, e)
end
events:SetScript('OnEvent', function(_, event, a1)
    if event == 'CVAR_UPDATE' and a1 ~= 'displayFreeBagSlots' then return end
    C.Refresh()
end)
C._events = events

D.OnChange(function(what) if what == 'settings' then C.Update() end end)
