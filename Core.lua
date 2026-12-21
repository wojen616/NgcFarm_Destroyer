local addonName, ns = ...
-- NgcDestroyer: an NgcFarm module (sidebar -> Modules -> Destroyer) that deletes the items YOU
-- listed from your bags to keep a number of free bag slots.
--  * rules: item id + Keep (pieces that always stay in your bags)
--  * Include all gray items (1.4.0, on unless turned off): gray (poor quality) stacks qualify too,
--    recognised while scanning the bags; they are never written into the list. Unknown item data
--    never counts as gray. Protected item ids (1.4.0) are never deleted or offered, list or not.
--    One check for everything that picks stacks: D.Qualify (Clean up, Auto, Clean bags now, offer)
--  * one engine for Clean up (one run to the target), Clean bags now and Auto (a run whenever free
--    slots drop below the target); a run deletes ONE stack per direct click on one of NgcDestroyer's
--    own buttons (Clean up / Clean bags now / Delete next on the page, the Delete next prompt),
--    at most every 0.3 s. DeleteCursorItem is a restricted function: one item per hardware event,
--    and only from the click handler itself. No global key or world-click hooks, no timers, no
--    simulated input: a run that waits shows the button to click instead.
--  * a delete counts only once the bags show the stack gone (BAG_UPDATE_DELAYED)
--  * free slots = backpack + ordinary bags (+ the specialty bag while "Include specialty bag" is on,
--    1.6.0), one sum (D.Scan: scan.free) for the target, the offer threshold and every view.
--    Specialty bag = the one equipped Reagent Bag, Soul Bag or Leatherworking Bag, known by its type
--    (item class Container + subclass, or the bag family), never by name or slot number. Its slots
--    take only matching items, so the views show it apart. Stacks in the Reagent Bag slot qualify
--    like those in ordinary bags (unchanged); other profession bags and quivers never count and
--    their stacks are not taken; Keep counts all carried bags. Never the bank.
--  * trash offer (1.4.0): when the bags are full, a window offers to delete the gray
--    (poor quality) stack with the lowest vendor value (price per piece x pieces). Nothing goes
--    without a click on its Delete button; Cancel waits for the next time the bags fill up.
-- Rules, Keep, order and the target are kept for the account (NgcFarmDB.modules.destroyer);
-- Auto per character (NgcFarmDB.modules.destroyer.chars["Name-Realm"].auto). Nothing of a run
-- is saved: every decision is made again from what is in the bags now.
local D = {VERSION = '1.8.2'}
ns.D = D
_G.NgcDestroyer = D

local API = _G.NgcFarmAPI
D.INPUT_THROTTLE = .3          -- seconds between two deletes (a double click deletes one stack)
D.CONFIRM_TIMEOUT = 3          -- seconds to wait for the bags to show a delete
D.MAX_FAILS = 3                -- failed deletes in a row before a run gives up
D.KEEP_MAX = 99999
D.VALUE_MAX, D.VALUE_DEFAULT = 99999999, 10000   -- Maximum stack value in copper (default 1g; off by default)
D.PROMPT_MAX = 20                               -- Prompt when free bag slots are at or below: 0..20
D.HISTORY_MAX = 100                             -- entries kept per history (destroyed, sold)
D.SLOTS_MIN, D.SLOTS_MAX, D.SLOTS_DEFAULT = 1, 99, 1
D.ORDERS = {'manual', 'ah', 'vendor'}
D.ORDER_NAMES = {manual = 'Manual', ah = 'AH price', vendor = 'Vendor price'}
D.STATUS = {ready = 'Ready', waiting = 'Click Delete next', cleaning = 'Cleaning', target = 'Target reached',
    none = 'No eligible items', keep = 'Keep limit reached', locked = 'Item locked', cursor = 'Cursor busy',
    failed = 'Delete failed', stopped = 'Stopped', below = 'Below target', autooff = 'Auto off', unreadable = 'Bags unreadable',
    done = 'Bags cleaned', blocked = 'Blocked by the game', limit = 'Over value limit', selling = 'Selling at vendor'}
D.MODE_NAMES = {manual = 'Clean up', auto = 'Auto', all = 'Clean bags now'}

local function trim(s) return type(s) == 'string' and (s:gsub('^%s+', ''):gsub('%s+$', '')) or '' end
local function now() return GetTime and GetTime() or 0 end
local function readable(v) return not (type(issecretvalue) == 'function' and issecretvalue(v)) end
local function say(msg)
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage('|cffd9a06bNgcFarm Destroyer|r: ' .. msg) end
end
D.Say = say

-- Listeners (UI page, Baganator marks): what = 'rules', 'settings', 'state', 'items'.
local listeners = {}
function D.OnChange(fn) listeners[#listeners + 1] = fn end
function D.Notify(what)
    for _, fn in ipairs(listeners) do
        local ok, err = pcall(fn, what)
        if not ok then say('|cffff5555' .. tostring(err) .. '|r') end
    end
end

-- A non-negative whole number from text or a number; nil for anything else ("", "-1", "2.5", "x").
function D.ParseCount(v, max)
    if type(v) == 'string' then
        v = trim(v)
        if v == '' then return 0 end
        if not v:match('^%d+$') then return nil end
        v = tonumber(v)
    end
    if type(v) ~= 'number' or v ~= v or v < 0 or v ~= math.floor(v) then return nil end
    return math.min(v, max or D.KEEP_MAX)
end

-- Item id from an item link, "item:123" or "123".
function D.ParseItem(text)
    if type(text) == 'number' then text = tostring(text) end
    text = trim(text)
    local id = tonumber(text:match('|Hitem:(%d+)') or text:match('^item:(%d+)') or text:match('^(%d+)$'))
    if id and id > 0 and id < 10000000 then return id end
end

---------------------------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------------------------
local function realm()
    local r = (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName and GetRealmName()) or ''
    return (r:gsub('%s+', ''))
end
local cleaned = setmetatable({}, {__mode = 'k'})
local function clean(m)
    local rules, seen = {}, {}
    for _, r in ipairs(type(m.rules) == 'table' and m.rules or {}) do
        local id = type(r) == 'table' and tonumber(r.id)
        if id and id > 0 and id == math.floor(id) and not seen[id] then
            seen[id] = true
            rules[#rules + 1] = {id = id, keep = D.ParseCount(r.keep) or 0}
        end
    end
    m.rules = rules
    local found = false
    for _, o in ipairs(D.ORDERS) do if m.order == o then found = true end end
    if not found then m.order = 'manual' end
    local slots = D.ParseCount(m.freeSlots, D.SLOTS_MAX)
    m.freeSlots = slots and slots >= D.SLOTS_MIN and slots or D.SLOTS_DEFAULT
    m.report = m.report ~= false                    -- Report deleted items: on unless turned off
    m.trashOffer = m.trashOffer ~= false            -- trash offer: true only when nothing is saved; a saved false stays
    m.includeTrash = m.includeTrash ~= false        -- Include all gray items: the same rule
    m.specialBag = m.specialBag ~= false            -- Include specialty bag (1.6.0): on when nothing is saved (as 1.5.x); a saved false stays
    m.bagCounter = m.bagCounter == true             -- 1.7.0 regular-bag counter on the backpack button: off unless turned on; a saved true stays
    local prot, pseen = {}, {}
    for _, v in ipairs(type(m.protected) == 'table' and m.protected or {}) do
        local id = tonumber(v)
        if id and id > 0 and id == math.floor(id) and not pseen[id] then pseen[id] = true; prot[#prot + 1] = id end
    end
    m.protected = prot                              -- Never destroy: item ids never deleted, offered or sold
    -- 1.5.0: Maximum stack value (off unless turned on; the value is kept apart from the switch, so
    -- 0 is a real limit), Prompt when free bag slots are at or below (0 = full bags), Auto-sell
    -- (off unless turned on), the history of confirmed deletes and sales
    m.maxValueOn = m.maxValueOn == true
    local mv = D.ParseCount(m.maxValue, D.VALUE_MAX)
    m.maxValue = mv or D.VALUE_DEFAULT
    m.promptSlots = D.ParseCount(m.promptSlots, D.PROMPT_MAX) or 0
    m.autoSell = m.autoSell == true
    local h = type(m.history) == 'table' and m.history or {}
    local function list(t)
        local out = {}
        for _, e in ipairs(type(t) == 'table' and t or {}) do
            if type(e) == 'table' and tonumber(e.id) and tonumber(e.count) and #out < D.HISTORY_MAX then
                out[#out + 1] = {t = tonumber(e.t) or 0, id = tonumber(e.id), name = type(e.name) == 'string' and e.name or nil,
                    count = tonumber(e.count), value = tonumber(e.value)}
            end
        end
        return out
    end
    m.history = {destroyed = list(h.destroyed), sold = list(h.sold)}
    if type(m.chars) ~= 'table' then m.chars = {} end
    cleaned[m] = true
end
function D.ModuleDB()
    local m = API and API.DB and API.DB('destroyer') or D._db
    if not m then m = {}; D._db = m end
    if not cleaned[m] then clean(m) end
    return m
end
local scratch = {}                      -- before the character name is known: Auto stays off
function D.CharDB()
    local m = D.ModuleDB()
    local name = UnitName and UnitName('player')
    if not name or name == '' or name == UNKNOWNOBJECT then return scratch end
    local key = name .. '-' .. realm()
    if type(m.chars[key]) ~= 'table' then m.chars[key] = {} end
    return m.chars[key]
end

function D.Rules() return D.ModuleDB().rules end
function D.Order() return D.ModuleDB().order end
function D.FreeSlots() return D.ModuleDB().freeSlots end
function D.AutoOn() return D.CharDB().auto == true end
function D.ReportOn() return D.ModuleDB().report ~= false end
function D.TrashOn() return D.ModuleDB().trashOffer ~= false end
function D.TrashIncluded() return D.ModuleDB().includeTrash ~= false end
function D.SpecialOn() return D.ModuleDB().specialBag ~= false end
function D.BagCounterOn() return D.ModuleDB().bagCounter == true end
function D.Protected() return D.ModuleDB().protected end
function D.LimitOn() return D.ModuleDB().maxValueOn == true end
function D.MaxValue() return D.ModuleDB().maxValue end
function D.PromptSlots() return D.ModuleDB().promptSlots end
function D.AutoSellOn() return D.ModuleDB().autoSell == true end
function D.SetLimitOn(on) D.ModuleDB().maxValueOn = on and true or false; D.Changed('settings') end
function D.SetMaxValue(copper)
    local n = D.ParseCount(copper, D.VALUE_MAX)
    if not n then return false end
    D.ModuleDB().maxValue = n
    D.Changed('settings')
    return true
end
function D.SetPromptSlots(v)
    local n = D.ParseCount(v, D.PROMPT_MAX)
    if not n then return false end
    D.ModuleDB().promptSlots = n
    D.Changed('settings')
    return true
end
-- Money text: "1g 50s", "1.5" (gold), "75s", "20c", "1g20s5c" -> copper; nil when unreadable.
function D.ParseMoney(text)
    if type(text) == 'number' then return text >= 0 and math.floor(text) or nil end
    text = trim(text):lower():gsub('%s+', '')
    if text == '' then return nil end
    if text:match('^%d+%.?%d*$') then return math.floor(tonumber(text) * 10000 + .5) end
    local total, rest = 0, text
    for n, unit in text:gmatch('(%d+)([gsc])') do
        total = total + tonumber(n) * (unit == 'g' and 10000 or unit == 's' and 100 or 1)
    end
    rest = text:gsub('%d+[gsc]', '')
    if rest ~= '' then return nil end
    return total
end
function D.IsProtected(id)
    for _, p in ipairs(D.Protected()) do if p == id then return true end end
    return false
end
function D.FindRule(id)
    for i, r in ipairs(D.Rules()) do if r.id == id then return i, r end end
end

local function itemKnown(id)
    if C_Item and C_Item.GetItemInfoInstant then return C_Item.GetItemInfoInstant(id) ~= nil end
    if GetItemInfoInstant then return GetItemInfoInstant(id) ~= nil end
    return true
end

-- Add a rule. Returns ok, id or error text, existed (the item was already listed: it is selected).
function D.AddRule(input)
    local id = D.ParseItem(input)
    if not id then return false, 'Use an item link or item ID.' end
    if D.IsProtected(id) then return false, 'Item ' .. id .. ' is protected. Remove its protection first.' end
    if D.FindRule(id) then D.selected = id; D.Notify('rules'); return true, id, true end
    if not itemKnown(id) then return false, 'Unknown item ID ' .. id .. '.' end
    local rules = D.Rules()
    rules[#rules + 1] = {id = id, keep = 0}
    D.selected = id
    D.Changed('rules')
    return true, id, false
end
-- Protect an item id: never deleted or offered (also gray items). Protection wins over the list:
-- the item's rule is removed. Returns ok, id or error text, existed.
function D.Protect(input)
    local id = D.ParseItem(input)
    if not id then return false, 'Use an item link or item ID.' end
    if D.IsProtected(id) then D.selected = id; D.Notify('rules'); return true, id, true end
    if not itemKnown(id) then return false, 'Unknown item ID ' .. id .. '.' end
    local i = D.FindRule(id)
    if i then table.remove(D.Rules(), i) end
    local prot = D.Protected()
    prot[#prot + 1] = id
    D.selected = id
    D.Changed('rules')
    return true, id, false
end
function D.Unprotect(id)
    local prot = D.Protected()
    for i, p in ipairs(prot) do
        if p == id then
            table.remove(prot, i)
            if D.selected == id then D.selected = nil end
            D.Changed('rules')
            return true
        end
    end
    return false
end
function D.SetIncludeTrash(on)
    D.ModuleDB().includeTrash = on and true or false
    D.Changed('settings')
end
-- Include specialty bag: only what counts as free space (counter, target, offer threshold).
function D.SetSpecialBag(on)
    D.ModuleDB().specialBag = on and true or false
    D.Changed('settings')
end
-- Show regular bag slots above Blizzard counter (1.7.0): only the extra number on the backpack button.
function D.SetBagCounter(on)
    D.ModuleDB().bagCounter = on and true or false
    D.Changed('settings')
end
-- Only the rule: the item stays in your bags.
function D.RemoveRule(id)
    local i = D.FindRule(id)
    if not i then return false end
    table.remove(D.Rules(), i)
    if D.selected == id then D.selected = nil end
    D.Changed('rules')
    return true
end
-- Manual order: delta -1 = up, +1 = down.
function D.MoveRule(id, delta)
    local rules = D.Rules()
    local i = D.FindRule(id)
    local j = i and i + delta
    if not (j and j >= 1 and j <= #rules) then return false end
    rules[i], rules[j] = rules[j], rules[i]
    D.selected = id
    D.Changed('rules')
    return true
end
function D.SetKeep(id, value)
    local _, r = D.FindRule(id)
    local n = D.ParseCount(value)
    if not (r and n) then return false end
    if r.keep ~= n then r.keep = n; D.Changed('rules') end
    return true
end
function D.SetOrder(order)
    if not D.ORDER_NAMES[order] then return false end
    D.ModuleDB().order = order
    D.Changed('settings')
    return true
end
function D.SetFreeSlots(value)
    local n = D.ParseCount(value, D.SLOTS_MAX)
    if not (n and n >= D.SLOTS_MIN) then return false end
    D.ModuleDB().freeSlots = n
    D.Changed('settings')
    return true
end
-- Report deleted items: only the chat lines; deleting works the same either way.
function D.SetReport(on)
    D.ModuleDB().report = on and true or false
    D.Notify('settings')
end
function D.SetAuto(on)
    D.CharDB().auto = on and true or nil
    local cancel = not on and D.run and D.run.mode == 'auto'
    if cancel then D.run = nil end                  -- cancelled at once: no input deletes any more
    D.warned = nil
    D.Changed('settings')
    if cancel then D.Finish('autooff') end
end

---------------------------------------------------------------------------------------------
-- Bags: backpack, the bag slots and the Reagent Bag slot. Never the bank, the keyring or other storage.
-- 1.5.1: bag ids come from the client (Enum.BagIndex, Constants.InventoryConstants), not fixed
-- numbers; no ReagentBag in Enum.BagIndex = no Reagent Bag slot.
-- 1.6.0: the specialty bag (Reagent / Soul / Leatherworking Bag, one at a time) is known by the
-- type of the bag item put on (C_Container.ContainerIDToInventoryID -> GetInventoryItemID ->
-- GetItemInfoInstant: class Container, subclass Enum.ItemContainerSubclass Reagent / Soul /
-- Leatherworking), else by its bag family (GetContainerNumFreeSlots: 0x4 soul, 0x8 leatherworking).
-- A bag in the Reagent Bag slot whose type is not known yet is a specialty bag of unknown kind.
-- Other profession bags (family set, another subclass) stay special pools that never count.
---------------------------------------------------------------------------------------------
D.SPECIAL_NAMES = {reagent = 'Reagent Bag', soul = 'Soul Bag', leatherworking = 'Leatherworking Bag', unknown = 'Specialty bag'}
-- What its slots take (no item is known ahead, so the free slots are never treated as universal).
D.SPECIAL_TAKES = {reagent = 'only crafting reagents', soul = 'only soul shards',
    leatherworking = 'only leatherworking materials', unknown = 'only items of its type'}
local FAMILY_KIND = {[0x4] = 'soul', [0x8] = 'leatherworking'}
local FAMILY_NAMES = {[0x1] = 'Quiver', [0x2] = 'Ammo pouch', [0x4] = 'Soul bag', [0x8] = 'Leatherworking bag',
    [0x20] = 'Herb bag', [0x40] = 'Enchanting bag', [0x80] = 'Engineering bag', [0x400] = 'Mining bag',
    [0x8000] = 'Fishing bag', [0x10000] = 'Cooking bag'}
function D.PoolName(pool)
    return FAMILY_NAMES[pool.family] or ('Special bag (type %d)'):format(pool.family or 0)
end
local function constant(key, global)
    local c = type(Constants) == 'table' and type(Constants.InventoryConstants) == 'table' and Constants.InventoryConstants[key]
    if type(c) == 'number' then return c end
    local g = _G[global]
    return type(g) == 'number' and g or nil
end
local function bagIndex(key)
    local e = type(Enum) == 'table' and type(Enum.BagIndex) == 'table' and Enum.BagIndex[key]
    return type(e) == 'number' and e or nil
end
local function containerSubclasses()
    local e = type(Enum) == 'table' and type(Enum.ItemContainerSubclass) == 'table' and Enum.ItemContainerSubclass or {}
    -- the documented values (ItemConstantsDocumentation) when the enum is missing
    return {[e.Reagent or 11] = 'reagent', [e.Soul or 1] = 'soul', [e.Leatherworking or 7] = 'leatherworking'}, e.Bag or 0
end
local function safe(fn, ...)
    if type(fn) ~= 'function' then return nil end
    local ok, a, b, c, d, e, f, g = pcall(fn, ...)
    if not ok then return nil end
    return a, b, c, d, e, f, g
end
-- The item id of the bag put on in a container slot (nil: none, unknown or secret).
function D.BagItemID(bag)
    local toInv = C_Container and C_Container.ContainerIDToInventoryID or ContainerIDToInventoryID
    local inv = safe(toInv, bag)
    if not (readable(inv) and type(inv) == 'number') then return nil end
    local id = safe(GetInventoryItemID, 'player', inv)
    return readable(id) and type(id) == 'number' and id or nil
end
-- Kind of a bag: nil (ordinary), 'reagent' | 'soul' | 'leatherworking' | 'unknown' (the specialty
-- bag) or 'other' (another profession bag / quiver: a special pool that never counts).
function D.BagKind(bag, family, reagentSlot)
    local id = D.BagItemID(bag)
    if id then
        local instant = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
        local _, _, _, _, _, classID, subID = safe(instant, id)
        local container = type(Enum) == 'table' and type(Enum.ItemClass) == 'table' and Enum.ItemClass.Container or 1
        if readable(classID) and readable(subID) and classID == container and type(subID) == 'number' then
            local kinds, plain = containerSubclasses()
            if kinds[subID] then return kinds[subID] end
            if subID ~= plain then return reagentSlot and 'unknown' or 'other' end
        end
    end
    family = tonumber(family) or 0
    if FAMILY_KIND[family] then return FAMILY_KIND[family] end
    if reagentSlot then return 'unknown' end
    if family ~= 0 then return 'other' end
    return nil
end
-- {regular = {ids}, reagent = {ids}}
function D.BagIds()
    local reagent, isReagent = {}, {}
    local first = bagIndex('ReagentBag')
    if first then
        local n = constant('NumReagentBagSlots', 'NUM_REAGENTBAG_SLOTS') or 1
        for i = 0, n - 1 do reagent[#reagent + 1] = first + i; isReagent[first + i] = true end
    end
    local backpack = bagIndex('Backpack') or (type(BACKPACK_CONTAINER) == 'number' and BACKPACK_CONTAINER) or 0
    local bags = constant('NumBagSlots', 'NUM_BAG_SLOTS') or 4
    local regular = {}
    for id = backpack, backpack + bags do
        if not isReagent[id] then regular[#regular + 1] = id end
    end
    return {regular = regular, reagent = reagent}
end
function D.Bags()
    local ids, list = D.BagIds(), {}
    for _, id in ipairs(ids.regular) do list[#list + 1] = {bag = id} end
    for _, id in ipairs(ids.reagent) do list[#list + 1] = {bag = id, reagent = true} end
    return list
end
local function numSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then return C_Container.GetContainerNumSlots(bag) or 0 end
    return GetContainerNumSlots and GetContainerNumSlots(bag) or 0
end
local function numFree(bag)
    if C_Container and C_Container.GetContainerNumFreeSlots then return C_Container.GetContainerNumFreeSlots(bag) end
    if GetContainerNumFreeSlots then return GetContainerNumFreeSlots(bag) end
    return 0, 0
end
local function slotInfo(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local i = C_Container.GetContainerItemInfo(bag, slot)
        if not i then return nil end
        return {itemID = i.itemID, count = i.stackCount or 1, locked = i.isLocked and true or false, link = i.hyperlink,
            quality = i.quality}
    end
    if GetContainerItemInfo then
        local icon, count, locked, quality, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
        if not (icon or link) then return nil end
        return {itemID = itemID or (link and tonumber(link:match('item:(%d+)'))), count = count or 1, locked = locked and true or false, link = link,
            quality = quality}
    end
end
D.SlotInfo = slotInfo
-- Free slots of the backpack and the regular bags only (1.7.0, the counter on the backpack
-- button): never the Reagent Bag slot, a specialty bag (Reagent / Soul / Leatherworking) or any
-- other profession bag or quiver, whatever "Include specialty bag" says; never the bank. The bag
-- type decides (D.BagKind), not its name or slot number. Counts only free slots, no item scan.
-- Returns free, slots, unreadable (true when the game hid a value: free is then unknown).
function D.RegularBagSpace()
    local free, slots, unreadable = 0, 0, false
    for _, bag in ipairs(D.BagIds().regular) do
        local n = numSlots(bag)
        if not readable(n) then
            unreadable = true
        elseif type(n) == 'number' and n > 0 then
            local f, family = numFree(bag)
            if not (readable(f) and readable(family)) then
                unreadable = true
            elseif D.BagKind(bag, family, false) == nil then
                free, slots = free + (tonumber(f) or 0), slots + n
            end
        end
    end
    return free, slots, unreadable
end
-- A free slot to split a stack into (selling, Keep): an ordinary one first; one in the specialty
-- bag only for a stack that already lies in a bag of that kind (anything else may not fit there).
function D.SplitSlot(scan, st)
    local from = st and st.spec
    if not from and st and scan.bySlot then
        local known = scan.bySlot[st.bag .. ':' .. st.slot]
        from = known and known.spec
    end
    for _, e in ipairs(scan.empty) do if not e.spec then return e end end
    if from then for _, e in ipairs(scan.empty) do if e.spec == from then return e end end end
end
D.Now = now
local function pickup(bag, slot)
    if C_Container and C_Container.PickupContainerItem then return C_Container.PickupContainerItem(bag, slot) end
    if PickupContainerItem then return PickupContainerItem(bag, slot) end
end
D.Pickup = pickup
-- Money as text: NgcFarm's format when there is one.
function D.MoneyText(c)
    if type(c) ~= 'number' then return 'no price' end
    if API and API.Money then return API.Money(c) end
    c = math.floor(c + .5)
    local g, sv, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    if g > 0 then return ('%dg %ds %dc'):format(g, sv, cc) end
    if sv > 0 then return ('%ds %dc'):format(sv, cc) end
    return ('%dc'):format(cc)
end

-- scan = {free, slots (backpack + ordinary bags, + the specialty bag while it is included: THE
--   free-slot count), regular = {free, slots} (backpack + ordinary bags),
--   spec = {free, slots, equipped, kind, counted} (the specialty bag: Reagent / Soul /
--   Leatherworking Bag; counted = "Include specialty bag" is on),
--   special = {pool...} (other profession bags, quivers: never counted), stacks = {stack...}, totals[id],
--   bySlot["bag:slot"], empty = {{bag, slot, spec}...} (free slots of ordinary bags and the specialty bag)}
-- stack = {bag, slot, id, count, locked, link, general (may be taken: ordinary bags and the Reagent
--   Bag slot, as in 1.5.1), counted (in a bag whose free slots count), spec (kind, in the specialty bag)}
function D.Scan()
    local include = D.SpecialOn()
    local s = {free = 0, slots = 0, regular = {free = 0, slots = 0},
        spec = {free = 0, slots = 0, equipped = false, counted = include},
        special = {}, stacks = {}, totals = {}, bySlot = {}, empty = {}}
    local pools = {}
    for _, b in ipairs(D.Bags()) do
        local n = numSlots(b.bag)
        if readable(n) and n > 0 then
            local free, family = numFree(b.bag)
            if not (readable(free) and readable(family)) then s.unreadable = true; free, family = 0, 0 end
            family = tonumber(family) or 0
            local kind = D.BagKind(b.bag, family, b.reagent)
            local spec = kind ~= nil and kind ~= 'other' and kind or nil
            local general = b.reagent or family == 0            -- who may be taken: unchanged (1.5.1)
            local counted = kind == nil or (spec ~= nil and include)
            if kind == 'other' then
                local key = 'family:' .. family
                local pool = pools[key]
                if not pool then
                    pool = {key = key, family = family, free = 0, slots = 0}
                    pools[key] = pool
                    s.special[#s.special + 1] = pool
                end
                pool.free, pool.slots = pool.free + (free or 0), pool.slots + n
            else
                local part = spec and s.spec or s.regular
                part.free, part.slots = part.free + (free or 0), part.slots + n
                if spec then
                    part.equipped = true
                    part.kind = (part.kind == nil or part.kind == spec) and spec or 'unknown'
                end
                if counted then s.free, s.slots = s.free + (free or 0), s.slots + n end
            end
            for slot = 1, n do
                local info = slotInfo(b.bag, slot)
                if not info and kind ~= 'other' then
                    s.empty[#s.empty + 1] = {bag = b.bag, slot = slot, spec = spec}   -- a free slot (selling: Keep split)
                elseif info and not (readable(info.itemID) and readable(info.count)) then
                    s.unreadable = true
                elseif info and info.itemID then
                    local st = {bag = b.bag, slot = slot, id = info.itemID, count = info.count, locked = info.locked,
                        link = info.link, general = general, counted = counted, spec = spec,
                        quality = readable(info.quality) and info.quality or nil}
                    s.stacks[#s.stacks + 1] = st
                    s.totals[st.id] = (s.totals[st.id] or 0) + st.count
                    s.bySlot[b.bag .. ':' .. slot] = st
                end
            end
        end
    end
    return s
end


---------------------------------------------------------------------------------------------
-- Which stacks may go: one check (D.Qualify) for Clean up, Auto, Clean bags now and the offer.
--   protected item id   -> never (wins over the list and over gray)
--   on the list         -> 'rule' (its Keep applies)
--   gray (poor quality) -> 'trash' when Include all gray items is on (Keep 0); an item on the list
--                          and gray counts once, as its rule
--   anything else       -> no; unknown quality (item data not loaded) is never taken as gray
---------------------------------------------------------------------------------------------
D.POOR = (Enum and Enum.ItemQuality and Enum.ItemQuality.Poor) or 0
-- Quality and vendor price per piece from the item info; nil while the info is not loaded.
local function itemInfo(id)
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    if not info then return nil, nil end
    local name, _, quality, _, _, _, _, _, _, _, sellPrice = info(id)
    if name == nil then return nil, nil end
    if not (readable(quality) and type(quality) == 'number') then quality = nil end
    if not (readable(sellPrice) and type(sellPrice) == 'number' and sellPrice >= 0) then sellPrice = nil end
    return quality, sellPrice
end
function D.ItemQualityPrice(id) return itemInfo(id) end
local requested = {}                    -- id -> time asked: at most every 30 s (no request/answer loop)
local function requestItem(id)
    local t = now()
    if requested[id] and t - requested[id] < 30 then return end
    requested[id] = t
    if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
end
-- Quality: the item info, else the bag slot's own quality; nil = unknown.
function D.ItemQuality(id, slotQuality)
    local q = itemInfo(id)
    if q ~= nil then return q end
    if readable(slotQuality) and type(slotQuality) == 'number' and slotQuality >= 0 then return slotQuality end
    return nil
end
function D.QualifyContext()
    local rules, prot = {}, {}
    for _, r in ipairs(D.Rules()) do rules[r.id] = r end
    for _, id in ipairs(D.Protected()) do prot[id] = true end
    return {rules = rules, protected = prot, trash = D.TrashIncluded()}
end
-- Returns 'rule', rule | 'trash' | nil, why ('protected' | 'unknown' | 'unlisted').
-- Maximum stack value (destroying only, never selling): when on, a stack goes only when its value
-- (vendor price per piece x pieces) is known and not above the limit. No price = not known, never 0.
function D.ValueBlocked(id, count)
    if not D.LimitOn() then return false end
    local _, unit = itemInfo(id)
    if unit == nil then return true, 'noprice' end
    if unit * count > D.MaxValue() then return true, 'limit' end
    return false
end
-- Value of a stack at a vendor: price per piece x pieces; nil when the price is not loaded.
function D.StackValue(id, count)
    local _, unit = itemInfo(id)
    return unit and unit * count or nil, unit
end
function D.ItemName(id, link)
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    local name = info and info(id)
    if type(name) == 'string' and readable(name) then return name end
    if type(link) == 'string' then local n = link:match('|h%[(.-)%]|h'); if n then return n end end
    return 'item:' .. id
end
D.RequestItem = requestItem
function D.Qualify(id, slotQuality, ctx)
    ctx = ctx or D.QualifyContext()
    if ctx.protected[id] then return nil, 'protected' end
    local r = ctx.rules[id]
    if r then return 'rule', r end
    if not ctx.trash then return nil, 'unlisted' end
    local q = D.ItemQuality(id, slotQuality)
    if q == nil then return nil, 'unknown' end
    if q == D.POOR then return 'trash' end
    return nil, 'unlisted'
end

---------------------------------------------------------------------------------------------
-- Prices: the NgcFarm price system (the source chosen in NgcFarm Settings, with its fallback).
-- AH = market price per piece; Vendor = what a vendor pays per piece. nil = no price (never 0).
---------------------------------------------------------------------------------------------
function D.UnitPrices(id)
    local P = type(_G.NgcFarm) == 'table' and _G.NgcFarm.Prices
    if not (P and type(P.Quote) == 'function') then return nil, nil end
    local ok, q = pcall(P.Quote, id, 1, nil, 0)
    if not ok or type(q) ~= 'table' then return nil, nil end
    local ah = type(q.marketUnit) == 'number' and q.marketUnit > 0 and q.marketUnit or nil
    local vendor = type(q.vendorUnit) == 'number' and q.vendorUnit > 0 and q.vendorUnit or nil   -- 0 = no vendor price
    return ah, vendor
end
function D.PricesAvailable()
    local P = type(_G.NgcFarm) == 'table' and _G.NgcFarm.Prices
    return P and type(P.Quote) == 'function' or false
end

-- The rules in deleting order: {rule, index (manual position), price}. Price orders: items without a
-- price first, then from the cheapest up; between items without a price and at equal prices the
-- manual order stays (stable).
local function sortByPrice(out, order)
    if order == 'ah' or order == 'vendor' then
        for _, e in ipairs(out) do
            local ah, vendor = D.UnitPrices(e.rule.id)
            if order == 'ah' then e.price = ah else e.price = vendor end     -- (no "and/or": nil stays nil)
        end
        table.sort(out, function(a, b)
            if (a.price == nil) ~= (b.price == nil) then return a.price == nil end
            if a.price and a.price ~= b.price then return a.price < b.price end
            return a.index < b.index
        end)
    end
    return out
end
-- The list in deleting order (the page shows it).
function D.OrderedRules(order)
    local out = {}
    for i, r in ipairs(D.Rules()) do out[i] = {rule = r, index = i} end
    return sortByPrice(out, order or D.Order())
end
-- Everything that may go, in deleting order: the listed items (not protected), then, with Include
-- all gray items, the gray items in the counted bags (ordinary + Reagent Bag) that are not listed (cheapest vendor price
-- first; entry.trash, a rule-like {id, keep = 0} that is never saved). AH / Vendor order sorts them
-- all together like the list. Returns the entries and how many items had unknown quality.
function D.CandidateOrder(scan, order)
    order = order or D.Order()
    local ctx = D.QualifyContext()
    local out, n = {}, #D.Rules()
    for i, r in ipairs(D.Rules()) do if not ctx.protected[r.id] then out[#out + 1] = {rule = r, index = i} end end
    local unknown = 0
    if ctx.trash then
        local seen, extra = {}, {}
        for _, st in ipairs(scan.stacks) do
            if st.general and not seen[st.id] and not ctx.rules[st.id] then
                seen[st.id] = true
                local kind, why = D.Qualify(st.id, st.quality, ctx)
                if kind == 'trash' then
                    local _, sell = itemInfo(st.id)
                    extra[#extra + 1] = {rule = {id = st.id, keep = 0, trash = true}, trash = true, sell = sell}
                elseif why == 'unknown' then
                    unknown = unknown + 1
                    requestItem(st.id)
                end
            end
        end
        table.sort(extra, function(a, b)
            local pa, pb = a.sell or math.huge, b.sell or math.huge
            if pa ~= pb then return pa < pb end
            return a.rule.id < b.rule.id
        end)
        for k, e in ipairs(extra) do e.index = n + k; out[#out + 1] = e end
    end
    return sortByPrice(out, order), unknown
end

---------------------------------------------------------------------------------------------
-- The plan: what the engine deletes next. Pure: decided from a scan and the rules.
--   plan.need     free slots (scan.free) < target (always true for Clean bags now: plan.all)
--   plan.eligible [itemID] = qualifying stacks (the list shows items without any dimmed)
--   plan.next     the stack to delete next (smallest qualifying stack of the first listed item
--                 that has one), plan.same = the other qualifying stacks of that item
--   plan.reason   when there is no next stack: 'locked' (one would qualify but is locked),
--                 'keep' (Keep stops every stack) or 'none' (no listed item in the counted bags)
-- A stack qualifies when pieces in bags - its size >= Keep, counted again after each stack the
-- engine would take before it (smallest first), so the stacks marked never break Keep together.
---------------------------------------------------------------------------------------------
local function smaller(a, b)
    if a.count ~= b.count then return a.count < b.count end
    if a.bag ~= b.bag then return a.bag < b.bag end
    return a.slot < b.slot
end
function D.Plan(scan, ordered, all)
    scan = scan or D.Scan()
    local unknown = 0
    if not ordered then ordered, unknown = D.CandidateOrder(scan) end
    local target = D.FreeSlots()
    local plan = {scan = scan, target = target, free = scan.free, need = all or scan.free < target, all = all or nil,
        same = {}, candidates = 0, eligible = {}, unknown = unknown}
    local byId = {}
    for _, st in ipairs(scan.stacks) do
        -- a run to the target takes only stacks whose slot counts (specialty bag left out: deleting
        -- there cannot raise Free slots); Clean bags now takes every candidate as before
        if st.general and (all or st.counted) then
            local list = byId[st.id]
            if not list then list = {}; byId[st.id] = list end
            list[#list + 1] = st
        end
    end
    local sawKeep, sawLocked, sawLimit = false, false, false
    for _, e in ipairs(ordered) do
        local list = byId[e.rule.id]
        if list then
            table.sort(list, smaller)
            local remaining, keep, ok = scan.totals[e.rule.id] or 0, e.rule.keep or 0, {}
            for _, st in ipairs(list) do
                if remaining - st.count < keep then
                    sawKeep = true
                elseif st.locked then
                    sawLocked = true
                elseif D.ValueBlocked(st.id, st.count) then
                    sawLimit = true
                else
                    ok[#ok + 1] = st
                    remaining = remaining - st.count
                end
            end
            plan.candidates = plan.candidates + #ok
            plan.eligible[e.rule.id] = #ok
            if #ok > 0 and not plan.next then
                plan.next, plan.rule = ok[1], e.rule
                for i = 2, #ok do plan.same[#plan.same + 1] = ok[i] end
            end
        end
    end
    if not plan.next then plan.reason = sawLocked and 'locked' or sawKeep and 'keep' or sawLimit and 'limit' or 'none' end
    if scan.unreadable then plan.need, plan.next, plan.reason = false, nil, 'unreadable' end
    return plan
end

---------------------------------------------------------------------------------------------
-- The engine. D.run = the one run (Clean up, Auto or Clean bags now: run.mode manual, auto, all),
-- D.pending = a delete waiting for the bags.
---------------------------------------------------------------------------------------------
D.status = 'ready'
function D.SetStatus(key)
    if D.status ~= key then D.status = key; D.Notify('state') end
end
function D.StatusText() return D.STATUS[D.status] or D.status end

local function cursorBusy()
    if GetCursorInfo and GetCursorInfo() then return true end
    if CursorHasItem and CursorHasItem() then return true end
    if SpellIsTargeting and SpellIsTargeting() then return true end      -- a pickup would cast on the item
    if InRepairMode and InRepairMode() then return true end
    return false
end
D.CursorBusy = cursorBusy

function D.Start(mode)
    if D.run then
        if mode == 'manual' then D.run.mode = 'manual' end
        return D.run
    end
    D.run = {mode = mode, stacks = 0, items = 0, fails = 0}
    D.last = D.run
    D.warned = nil
    return D.run
end

local FINISH = {target = 'target', keep = 'keep', none = 'none', failed = 'failed', stopped = 'stopped', limit = 'limit',
    autooff = 'autooff', unreadable = 'unreadable', done = 'done', blocked = 'blocked'}
-- The plan the current run works by: Clean bags now ignores the Free slots target.
local function planFor(scan) return D.Plan(scan, nil, D.run ~= nil and D.run.mode == 'all') end
-- No stack left: Clean bags now is done; the others say why.
local function finishEmpty(plan) D.Finish(D.run and D.run.mode == 'all' and 'done' or plan.reason) end
function D.Finish(reason)
    local run = D.run
    D.run = nil
    if run then run.reason = reason end
    if D.plan and D.plan.all then D.plan = D.Plan(D.plan.scan) end     -- back to the target's plan (marks, list)
    D.resultFree = D.plan and D.plan.free
    D.status = FINISH[reason] or 'ready'
    D.Notify('state')
end
function D.Stop()
    if not D.run then return false end
    D.Finish('stopped')
    return true
end

local function fail()
    local run = D.run
    if not run then return end
    run.fails = run.fails + 1
    if run.fails >= D.MAX_FAILS then
        say('could not delete items (' .. run.fails .. ' tries). Stopped.')
        D.Finish('failed')
    end
end

-- A delete is a success only when the bags show it: the item's pieces dropped by the stack, or the
-- slot no longer holds that stack and there are fewer pieces than before.
function D.CheckPending(scan, timedOut)
    local p = D.pending
    if not p then return end
    local st = scan.bySlot[p.bag .. ':' .. p.slot]
    local total = scan.totals[p.id] or 0
    local same = st and st.id == p.id and st.count == p.count
    if total <= p.before - p.count or (not same and total < p.before) then
        D.pending = nil
        local run = p.run
        run.stacks, run.items = run.stacks + 1, run.items + p.count
        if D.run == run then run.fails = 0 end
        D.session = (D.session or 0) + 1
        D.Report(p.id, p.count, p.link)
        D.AddHistory('destroyed', p.id, p.count, p.link)        -- once: the pending delete is gone now
        return 'deleted'
    end
    if timedOut or (same and not st.locked and now() - p.at >= 1) then
        D.pending = nil
        if D.run == p.run then fail() end
        return 'failed'
    end
    return 'waiting'
end

-- After a failed or stopped run, Auto starts again only once the bags changed.
local HOLD = {failed = true, stopped = true, blocked = true}
-- The item's link with its quality colour (clickable): the bag slot's link, else the item info's.
function D.ItemLink(id, link)
    if type(link) == 'string' and link:find('|Hitem:', 1, true) and link:find('^|c') then return link end
    local info = C_Item and C_Item.GetItemInfo or GetItemInfo
    local _, l = nil, nil
    if info then _, l = info(id) end
    if type(l) == 'string' and l:find('|Hitem:', 1, true) then return l end
    if type(link) == 'string' and link:find('|Hitem:', 1, true) then return link end
    return 'item:' .. id
end
-- One local chat line per confirmed delete (Clean up and Auto), only into your own chat frame.
function D.Report(id, count, link)
    if not D.ReportOn() or not DEFAULT_CHAT_FRAME then return false end
    DEFAULT_CHAT_FRAME:AddMessage(('|cffd9a06b[NgcFarm Destroyer]|r Deleted: %s \195\151%d'):format(D.ItemLink(id, link), count))
    return true
end

local function runStatus(plan)
    if D.pending then return 'cleaning' end
    if plan.reason == 'locked' then return 'locked' end
    return 'waiting'
end

-- Bags or rules changed (events, never every frame): confirm a pending delete, end a run that is
-- done, start an Auto run when free slots dropped below the target.
function D.Evaluate(why)
    local scan = D.Scan()
    if D.pending then D.CheckPending(scan) end
    if D.SellOnBags then D.SellOnBags(scan) end                    -- a sale waiting for the bags (Sell.lua)
    local plan = planFor(scan)
    D.plan = plan
    if D.run then
        if plan.reason == 'unreadable' then
            D.SetStatus('unreadable')
        elseif not plan.need then
            if not D.pending then D.Finish('target') end
        elseif not plan.next and not D.pending and plan.reason ~= 'locked' then
            finishEmpty(plan)
        else
            D.SetStatus(runStatus(plan))
        end
    elseif D.AutoOn() and plan.need and (plan.next or plan.reason == 'locked') and not (HOLD[D.status] and D.resultFree == plan.free) then
        D.Start('auto')
        D.SetStatus(runStatus(plan))
        -- Auto cannot delete by itself (the game wants a click per stack): say once what to click
        say(('%d of %d free slots. Click |cffd9a06bDelete next|r (one stack per click), right-click it to stop.'):format(plan.free, plan.target))
    else
        local result = FINISH[D.status] and D.status ~= 'unreadable'
        if result and why ~= 'rules' and why ~= 'settings' and D.resultFree == plan.free then
            -- the last run's result stays until the bags or the settings change
        elseif plan.need and D.AutoOn() and plan.reason then
            D.SetStatus(plan.reason)
            local key = plan.reason .. ':' .. plan.free
            if D.warned ~= key and plan.reason ~= 'locked' then
                D.warned = key
                say(('%d of %d free slots, %s.'):format(plan.free, plan.target, D.STATUS[plan.reason]:lower()))
            end
        else
            D.SetStatus(plan.need and 'below' or 'ready')
        end
    end
    D.EvaluateTrash(scan)
    D.Notify('plan')
    return D.plan
end

-- One step of a run: deletes at most one stack. Called ONLY from the OnClick handler of one of
-- NgcDestroyer's own buttons (Clean up, Clean bags now, Delete next, the Delete next prompt), so the
-- pickup and DeleteCursorItem run inside that click's hardware event. Never from events, timers,
-- hooks or global key/mouse handlers. Re-checks everything, takes the stack on the cursor, checks it
-- is that item, deletes it; the delete counts once the bags confirm it (D.CheckPending).
local lastAttempt
function D.DeleteNext()
    local run = D.run
    if not run then return end
    if D.Selling() then D.SetStatus('selling'); return end   -- never selling and destroying at once
    local t = now()
    if lastAttempt and t - lastAttempt < D.INPUT_THROTTLE then return end
    if D.pending then
        if t - D.pending.at < D.CONFIRM_TIMEOUT then return end
        D.CheckPending(D.Scan(), true)
        if D.pending or D.run ~= run then return end
    end
    lastAttempt = t
    if cursorBusy() then D.SetStatus('cursor'); return end
    local scan = D.Scan()
    local plan = planFor(scan)
    D.plan = plan
    if plan.reason == 'unreadable' then D.SetStatus('unreadable'); return end
    if not plan.need then D.Finish('target'); return end
    local st = plan.next
    if not st then
        if plan.reason == 'locked' then D.SetStatus('locked') else finishEmpty(plan) end
        return
    end
    -- the slot again, right before the pickup: same item, same count, not locked
    local info = slotInfo(st.bag, st.slot)
    if not (info and info.itemID == st.id and info.count == st.count and not info.locked) then D.SetStatus('waiting'); return end
    local kind, rule = D.Qualify(st.id, info.quality)               -- protected, still listed / gray?
    local keep = kind == 'rule' and (rule.keep or 0) or 0
    if not kind or (scan.totals[st.id] or 0) - st.count < keep or D.ValueBlocked(st.id, st.count) then D.SetStatus('waiting'); return end
    pickup(st.bag, st.slot)
    local kind, id = GetCursorInfo()
    if kind ~= 'item' or id ~= st.id then
        if kind then ClearCursor() end
        fail()
        return
    end
    DeleteCursorItem()
    if D.run ~= run then                       -- the game blocked it (ADDON_ACTION_FORBIDDEN ended the run)
        if GetCursorInfo() then ClearCursor() end
        return
    end
    if GetCursorInfo() then                    -- not deleted: the stack goes back to its slot
        ClearCursor()
        fail()
        return
    end
    D.pending = {bag = st.bag, slot = st.slot, id = st.id, count = st.count, before = scan.totals[st.id] or 0,
        at = t, link = st.link, run = run}
    D.SetStatus('cleaning')
    return st
end

-- The game refused an action of this addon: stop at once and say what to do, never try it again
-- by itself. The game's own message stays as it is.
function D.Blocked(func)
    func = type(func) == 'string' and func ~= '' and func or 'an action'
    if D.Selling() and D.StopSelling then          -- selling at a vendor: stop, never retried
        D.StopSelling('blocked', func)
        return
    end
    if D.trash.deleting then                       -- the trash offer's Delete click (D.DeleteTrash ends the offer)
        D.trash.blocked = true
        say(('the game blocked %s. Nothing is retried.'):format(func))
    elseif D.run then
        D.Finish('blocked')
        say(('the game blocked %s. Nothing is retried: click |cffd9a06bDelete next|r or Clean up to delete one stack per click.'):format(func))
    elseif not D.blockedSaid then                  -- outside a run: name it once, nothing to stop
        D.blockedSaid = true
        say(('the game blocked %s.'):format(func))
    end
end

-- Clean up: one run to the target. Each click of the button deletes one stack (the click is the
-- hardware event); the button stays a "Delete next" button until the run ends.
function D.CleanUp()
    local plan = D.Evaluate('cleanup')
    if D.run then
        D.run.mode = 'manual'
    elseif plan.reason == 'unreadable' then
        return false
    elseif not plan.need then
        D.resultFree = plan.free
        D.SetStatus('target'); return false
    elseif not plan.next then
        D.resultFree = plan.free
        D.SetStatus(plan.reason); return false
    else
        D.Start('manual')
    end
    D.DeleteNext()
    return true
end

-- Clean bags now: every qualifying listed stack, whatever Free slots says; Keep always holds. The
-- same run and checks as Clean up (one stack per click); it ends when no stack qualifies or on Stop.
-- Free slots and Auto stay as they are.
function D.CleanAll()
    local scan = D.Scan()
    if D.pending then D.CheckPending(scan) end
    local plan = D.Plan(scan, nil, true)
    if plan.reason == 'unreadable' then D.SetStatus('unreadable'); return false end
    if not D.run and not plan.next and plan.reason ~= 'locked' then
        D.plan = D.Plan(scan)
        D.resultFree = plan.free
        D.SetStatus(plan.reason)
        return false
    end
    if D.run then D.run.mode = 'all' else D.Start('all') end
    D.plan = plan
    D.SetStatus(runStatus(plan))
    D.DeleteNext()
    return true
end

-- Red = next stack, orange = the other qualifying stacks of that item; while a run is on or Auto
-- is on (the stacks Auto would take). ["bag:slot"] = {mark = 'next' | 'same', id}.
function D.Marks()
    local marks, plan = {}, D.plan
    if not plan or not (D.run or D.AutoOn()) or not plan.next then return marks end
    marks[plan.next.bag .. ':' .. plan.next.slot] = {mark = 'next', id = plan.next.id}
    for _, st in ipairs(plan.same) do marks[st.bag .. ':' .. st.slot] = {mark = 'same', id = st.id} end
    return marks
end

---------------------------------------------------------------------------------------------
-- History (1.5.0): the last 100 confirmed deletes and, apart, the last 100 confirmed sales.
-- Written only when the bags confirmed the stack gone (once per delete / sale). It is a record:
-- deleted items cannot be brought back from it.
---------------------------------------------------------------------------------------------
function D.History(kind) return D.ModuleDB().history[kind] end
function D.AddHistory(kind, id, count, link, value)
    local list = D.History(kind)
    if not list then return end
    if value == nil then value = D.StackValue(id, count) end
    table.insert(list, 1, {t = time and time() or 0, id = id, name = D.ItemName(id, link), count = count, value = value})
    while #list > D.HISTORY_MAX do table.remove(list) end
    D.Notify('history')
end
function D.ClearHistory(kind)
    local h = D.ModuleDB().history
    if kind then h[kind] = {} else h.destroyed, h.sold = {}, {} end
    D.Notify('history')
end
-- Selling at a vendor runs apart (Sell.lua); while it runs nothing is destroyed.
function D.Selling() return D.sell ~= nil and D.sell.active == true end

---------------------------------------------------------------------------------------------
-- Offer (clean-up prompt): when the free slots (scan.free: ordinary bags + the specialty bag when included) are at or below "Prompt when
-- free bag slots are at or below" (0 = full bags), offer to delete the cheapest stack that may go.
--   * candidates = D.Qualify (listed items, gray items with Include all gray items; never Never
--     destroy items), Keep (whole stacks only: pieces in bags - stack >= Keep), Maximum stack value
--     when on, not locked, counted bags only (ordinary + the Reagent Bag slot while the specialty bag is included)
--   * cheapest = vendor price per piece (item info) x pieces; an unloaded price is not 0: such a
--     stack is listed (no price) but never offered, and the info is asked for
--   * free slots of other profession bags never count; the specialty bag only while included (1.6.0)
--   * a session: automatic when the free slots drop to the threshold (ends when they rise above
--     it), or manual (Offer now, /ngcd trash: also above the threshold). Next skips the offered
--     stack for this session only (never saved); once every candidate was skipped the offer
--     closes, no loop. A new session (a new drop, or a manual start) forgets the skips.
--   * Cancel ends the session; no automatic prompt until the free slots rose above the threshold
--     and dropped to it again. Offer now always works.
--   * one window; it changes in place on events. Off: the window closes, no automatic prompts
--   * delete only from the Delete button's OnClick (D.DeleteTrash): the slot, its count, the
--     rules and the threshold are checked again first; when anything changed the offer is
--     refreshed and nothing is deleted.
-- D.trash = {low, suppressed, session = {manual}, skipped, offer, plan, note, run}
---------------------------------------------------------------------------------------------
local trash = {low = false, suppressed = false, skipped = {}, run = {mode = 'trash', stacks = 0, items = 0, fails = 0}}
D.trash = trash
D.TRASH_NOTES = {cursor = 'Empty your cursor first.', changed = 'Your bags changed: offer updated.',
    deleting = 'Deleting...', failed = 'The game did not delete it.', loading = 'Loading item prices...',
    selling = 'Selling at the vendor: wait until it is done.', protected = 'Protected: offer updated.'}

local function stackKey(st) return st.bag .. ':' .. st.slot .. ':' .. st.id end
D.StackKey = stackKey
local function cheaper(a, b)
    if (a.total == nil) ~= (b.total == nil) then return b.total == nil end      -- no price: last
    if a.total ~= b.total then return a.total < b.total end
    if a.count ~= b.count then return a.count < b.count end
    if a.bag ~= b.bag then return a.bag < b.bag end
    return a.slot < b.slot
end

-- The candidates from a scan (pure, apart from asking for missing item info). Also the preview.
-- plan = {scan, low, threshold, list = {entry...} (cheapest first, no price last), best (first
-- priced and not skipped), unloaded, locked, kept, limited, allSkipped,
-- reason ('unreadable' | 'none' | 'loading' | 'skipped')}
-- entry = {bag, slot, id, count, link, unit, total (nil: no price), list (Your list), trash (gray),
-- key, skipped}
function D.TrashPlan(scan)
    scan = scan or D.Scan()
    local threshold = D.PromptSlots()
    local plan = {scan = scan, threshold = threshold, low = scan.slots > 0 and scan.free <= threshold, unloaded = 0, list = {}}
    if scan.unreadable then plan.low, plan.reason = false, 'unreadable'; return plan end
    local ctx = D.QualifyContext()
    for _, st in ipairs(scan.stacks) do
        if st.general and st.counted then                                -- the offer frees a slot that counts
            local kind, r = D.Qualify(st.id, st.quality, ctx)
            if kind then
                local total, unit = D.StackValue(st.id, st.count)
                local blocked = D.ValueBlocked(st.id, st.count)
                if st.locked then
                    plan.locked = true
                elseif kind == 'rule' and (scan.totals[st.id] or 0) - st.count < (r.keep or 0) then
                    plan.kept = true
                elseif blocked then
                    plan.limited = true
                    if unit == nil then plan.unloaded = plan.unloaded + 1; requestItem(st.id) end
                else
                    local gray = ctx.trash and D.ItemQuality(st.id, st.quality) == D.POOR
                    local e = {bag = st.bag, slot = st.slot, id = st.id, count = st.count, link = st.link, unit = unit,
                        total = total, list = kind == 'rule', trash = gray or false}
                    e.key = stackKey(e)
                    e.skipped = trash.skipped[e.key] or nil
                    if unit == nil then plan.unloaded = plan.unloaded + 1; requestItem(st.id) end
                    plan.list[#plan.list + 1] = e
                end
            elseif r == 'unknown' then
                plan.unloaded = plan.unloaded + 1
                requestItem(st.id)
            end
        end
    end
    table.sort(plan.list, cheaper)
    local priced = 0
    for _, e in ipairs(plan.list) do
        if e.total ~= nil then
            priced = priced + 1
            if not e.skipped and not plan.best then plan.best = e end
        end
    end
    if not plan.best then
        plan.allSkipped = priced > 0
        plan.reason = priced > 0 and 'skipped' or plan.unloaded > 0 and 'loading' or 'none'
    end
    return plan
end

local function sameStack(a, b)
    return a and b and a.bag == b.bag and a.slot == b.slot and a.id == b.id and a.count == b.count or false
end
local function closeTrash()
    trash.offer, trash.note = nil, nil
end
local function trashPending() return D.pending ~= nil and D.pending.run == trash.run end

-- Decide the offer again (events, settings, Offer now). manual = Offer now / /ngcd trash: a new
-- manual session (skips forgotten, Cancel lifted). Returns the plan (nil: bags unreadable).
function D.EvaluateTrash(scan, manual)
    scan = scan or D.Scan()
    if trashPending() then
        D.CheckPending(scan, now() - D.pending.at >= D.CONFIRM_TIMEOUT)
    end
    local plan = D.TrashPlan(scan)
    trash.plan = plan                                                    -- the preview shows it, offer on or off
    if plan.reason == 'unreadable' then D.Notify('trash'); return nil end
    if not D.TrashOn() then
        closeTrash(); trash.low, trash.suppressed, trash.session = false, false, nil
        D.Notify('trash')
        return plan
    end
    local wasLow = trash.low
    trash.low = plan.low
    if not plan.low then trash.suppressed = false end                    -- above the threshold: the next drop may prompt
    if manual then
        trash.session, trash.skipped, trash.suppressed = {manual = true}, {}, false
        plan = D.TrashPlan(scan); trash.plan = plan                      -- without the old skips
    elseif plan.low and not wasLow and not trash.suppressed then
        trash.session, trash.skipped = {manual = false}, {}              -- a new automatic session
        plan = D.TrashPlan(scan); trash.plan = plan
    elseif trash.session and not trash.session.manual and not plan.low then
        trash.session = nil                                              -- the automatic session ends above the threshold
    end
    if not trash.session then closeTrash(); D.Notify('trash'); return plan end
    if trashPending() then D.Notify('trash'); return plan end           -- the offer stays until the bags answer
    local old, note = trash.offer, trash.note
    trash.offer = plan.best
    if not plan.best then
        trash.note = nil
        if old and plan.allSkipped then say('no more stacks to offer in this clean-up. Offer now starts again.') end
    elseif note == 'deleting' then trash.note = sameStack(old, plan.best) and 'failed' or nil
    elseif note == 'failed' and sameStack(old, plan.best) then trash.note = 'failed'
    elseif note == 'protected' and not sameStack(old, plan.best) then trash.note = 'protected'
    elseif old and not sameStack(old, plan.best) then trash.note = 'changed'
    elseif not old then trash.note = nil end
    D.Notify('trash')
    return plan
end

-- Offer now / /ngcd trash (any number of free slots). Returns ok, text (why there is no offer).
function D.OfferTrash()
    if not D.TrashOn() then return false, 'The clean-up offer is turned off (Destroyer page).' end
    local plan = D.EvaluateTrash(nil, true)
    if not plan then return false, 'Bags unreadable now.' end
    if trash.offer then return true end
    trash.session = nil
    if plan.reason == 'loading' then return false, 'Loading item prices. Click Offer now again in a moment.' end
    return false, D.TrashIncluded() and 'No listed or gray item can be deleted.' or 'No listed item can be deleted.'
end

-- Cancel: ends the session; automatic prompts wait until the free slots rose above the threshold.
function D.CancelTrash()
    if trash.low then trash.suppressed = true end
    trash.session = nil
    closeTrash()
    D.Notify('trash')
end

-- Next: skip the offered stack in this session only (nothing saved), show the next one.
function D.SkipTrash()
    local o = trash.offer
    if not o or trashPending() then return false end
    trash.skipped[o.key or stackKey(o)] = true
    D.EvaluateTrash()
    return true
end

-- Protect from the offer or the preview: Never destroy, then the offer is decided again.
function D.ProtectStack(id)
    local offered = trash.offer and trash.offer.id == id
    local ok, res = D.Protect(id)
    if ok and offered and trash.offer then trash.note = 'protected'; D.Notify('trash') end
    return ok, res
end

function D.SetTrashOffer(on)
    D.ModuleDB().trashOffer = on and true or false
    D.EvaluateTrash()
    D.Notify('settings')
end

-- The Delete button's OnClick (a hardware event) and nothing else. Deletes the offered stack only
-- when the session is on (automatic: free slots still at or below the threshold), that slot still
-- holds the same item and count, not locked, every rule still lets it go (Never destroy, list /
-- gray, Keep, Maximum stack value) and it is still the cheapest; otherwise the offer is refreshed.
-- Returns 'deleted' | 'changed' | 'busy' | 'cursor' | 'failed' | 'blocked' | 'none'.
function D.DeleteTrash()
    local offer = trash.offer
    if not offer or not D.TrashOn() or not trash.session then D.EvaluateTrash(); return 'none' end
    if D.Selling() then trash.note = 'selling'; D.Notify('trash'); return 'busy' end
    local t = now()
    if lastAttempt and t - lastAttempt < D.INPUT_THROTTLE then return 'busy' end
    if D.pending then
        if t - D.pending.at < D.CONFIRM_TIMEOUT then return 'busy' end
        D.CheckPending(D.Scan(), true)
        if D.pending then return 'busy' end
    end
    if cursorBusy() then trash.note = 'cursor'; D.Notify('trash'); return 'cursor' end   -- never touch what you hold
    local scan = D.Scan()
    local plan = D.TrashPlan(scan)
    local info = slotInfo(offer.bag, offer.slot)
    local slotSame = info and info.itemID == offer.id and info.count == offer.count and not info.locked
    if not ((trash.session.manual or plan.low) and slotSame and sameStack(plan.best, offer)) then
        D.EvaluateTrash(scan)
        if trash.offer then trash.note = 'changed'; D.Notify('trash') end
        return 'changed'
    end
    lastAttempt = t
    pickup(offer.bag, offer.slot)
    local kind, id = GetCursorInfo()
    if kind ~= 'item' or id ~= offer.id then
        if kind then ClearCursor() end
        trash.note = 'failed'; D.Notify('trash')
        return 'failed'
    end
    trash.deleting, trash.blocked = true, false
    DeleteCursorItem()
    trash.deleting = false
    if trash.blocked then                          -- ADDON_ACTION_FORBIDDEN: no retry, wait for the next drop
        trash.blocked = false
        if GetCursorInfo() then ClearCursor() end
        trash.suppressed, trash.session = true, nil
        closeTrash(); D.Notify('trash')
        return 'blocked'
    end
    if GetCursorInfo() then                        -- not deleted: the stack goes back to its slot
        ClearCursor()
        trash.note = 'failed'; D.Notify('trash')
        return 'failed'
    end
    D.pending = {bag = offer.bag, slot = offer.slot, id = offer.id, count = offer.count, before = scan.totals[offer.id] or 0,
        at = t, link = offer.link, run = trash.run}
    trash.note = 'deleting'
    D.Notify('trash')
    -- no answer from the bags: decide again after the timeout (a timer only re-checks, never deletes)
    if C_Timer and C_Timer.After then C_Timer.After(D.CONFIRM_TIMEOUT + .1, function() if D.loaded then D.Evaluate('trash') end end) end
    return 'deleted'
end

function D.Changed(what)
    if D.loaded then D.Evaluate(what) end
    D.Notify(what)
end

---------------------------------------------------------------------------------------------
-- Events. Bags are scanned on events; nothing here deletes (events are no hardware input).
-- No keyboard frame, no WorldFrame or other hooks on input: deleting happens only in the click
-- handlers of NgcDestroyer's own buttons.
---------------------------------------------------------------------------------------------
local soonPending
local function soon(why)
    if soonPending then return end
    soonPending = true
    local function go() soonPending = nil; D.Evaluate(why) end
    if C_Timer and C_Timer.After then C_Timer.After(.1, go) else go() end
end
local events = CreateFrame('Frame')
for _, e in ipairs({'PLAYER_LOGIN', 'BAG_UPDATE_DELAYED', 'BAG_CONTAINER_UPDATE', 'ITEM_LOCK_CHANGED', 'GET_ITEM_INFO_RECEIVED',
        'ADDON_ACTION_FORBIDDEN', 'ADDON_ACTION_BLOCKED'}) do
    pcall(events.RegisterEvent, events, e)
end
events:SetScript('OnEvent', function(_, event, a1, a2)
    if event == 'ADDON_ACTION_FORBIDDEN' or event == 'ADDON_ACTION_BLOCKED' then
        if a1 == addonName then D.Blocked(a2) end
        return
    end
    if event == 'PLAYER_LOGIN' then
        D.loaded = true
        D.Evaluate('login')
    elseif not D.loaded then
        return
    elseif event == 'BAG_UPDATE_DELAYED' then
        D.Evaluate('bags')
    elseif event == 'BAG_CONTAINER_UPDATE' then
        soon('bags')                -- a bag (also the specialty bag) put on, swapped or taken off
    elseif event == 'ITEM_LOCK_CHANGED' then
        if D.run or D.pending then soon('lock') end
    elseif event == 'GET_ITEM_INFO_RECEIVED' then
        D.Notify('items')
        -- item info the trash offer waited for (a price is never guessed as 0)
        if (D.trash.plan and D.trash.plan.unloaded > 0) or (D.plan and (D.plan.unknown or 0) > 0) then soon('items') end
    end
end)
D._events = events
