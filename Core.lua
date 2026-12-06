local addonName, ns = ...
-- NgcDestroyer: an NgcFarm module (sidebar -> Modules -> NgcDestroyer) that deletes the items YOU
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
--  * the target counts the free slots of ordinary bags only; a slot in a profession bag, quiver,
--    soul bag or reagent bag is not free space for everything, and deleting a stack there frees
--    no ordinary slot, so stacks are only taken from ordinary bags (Keep still counts all bags)
--  * trash offer (1.4.0): when the ordinary bags are full, a window offers to delete the gray
--    (poor quality) stack with the lowest vendor value (price per piece x pieces). Nothing goes
--    without a click on its Delete button; Cancel waits for the next time the bags fill up.
-- Rules, Keep, order and the target are kept for the account (NgcFarmDB.modules.destroyer);
-- Auto per character (NgcFarmDB.modules.destroyer.chars["Name-Realm"].auto). Nothing of a run
-- is saved: every decision is made again from what is in the bags now.
local D = {VERSION = '1.4.0'}
ns.D = D
_G.NgcDestroyer = D

local API = _G.NgcFarmAPI
D.INPUT_THROTTLE = .3          -- seconds between two deletes (a double click deletes one stack)
D.CONFIRM_TIMEOUT = 3          -- seconds to wait for the bags to show a delete
D.MAX_FAILS = 3                -- failed deletes in a row before a run gives up
D.KEEP_MAX = 99999
D.SLOTS_MIN, D.SLOTS_MAX, D.SLOTS_DEFAULT = 1, 99, 1
D.ORDERS = {'manual', 'ah', 'vendor'}
D.ORDER_NAMES = {manual = 'Manual', ah = 'AH price', vendor = 'Vendor price'}
D.STATUS = {ready = 'Ready', waiting = 'Click Delete next', cleaning = 'Cleaning', target = 'Target reached',
    none = 'No eligible items', keep = 'Keep limit reached', locked = 'Item locked', cursor = 'Cursor busy',
    failed = 'Delete failed', stopped = 'Stopped', below = 'Below target', autooff = 'Auto off', unreadable = 'Bags unreadable',
    done = 'Bags cleaned', blocked = 'Blocked by the game'}
D.MODE_NAMES = {manual = 'Clean up', auto = 'Auto', all = 'Clean bags now'}

local function trim(s) return type(s) == 'string' and (s:gsub('^%s+', ''):gsub('%s+$', '')) or '' end
local function now() return GetTime and GetTime() or 0 end
local function readable(v) return not (type(issecretvalue) == 'function' and issecretvalue(v)) end
local function say(msg)
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage('|cffd9a06bNgcDestroyer|r: ' .. msg) end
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
    local prot, pseen = {}, {}
    for _, v in ipairs(type(m.protected) == 'table' and m.protected or {}) do
        local id = tonumber(v)
        if id and id > 0 and id == math.floor(id) and not pseen[id] then pseen[id] = true; prot[#prot + 1] = id end
    end
    m.protected = prot                              -- protected item ids: never deleted, never offered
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
function D.Protected() return D.ModuleDB().protected end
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
-- Bags: backpack, the bag slots, the reagent bag when the client has one. Never the bank or keyring.
---------------------------------------------------------------------------------------------
local FAMILY_NAMES = {[0x1] = 'Quiver', [0x2] = 'Ammo pouch', [0x4] = 'Soul bag', [0x8] = 'Leatherworking bag',
    [0x20] = 'Herb bag', [0x40] = 'Enchanting bag', [0x80] = 'Engineering bag', [0x400] = 'Mining bag',
    [0x8000] = 'Fishing bag', [0x10000] = 'Cooking bag'}
function D.PoolName(pool)
    if pool.key == 'reagent' then return 'Reagent bag' end
    return FAMILY_NAMES[pool.family] or ('Special bag (type %d)'):format(pool.family or 0)
end
function D.Bags()
    local list, n = {}, NUM_BAG_SLOTS or 4
    for bag = 0, n do list[#list + 1] = {bag = bag} end
    for i = 1, NUM_REAGENTBAG_SLOTS or 0 do list[#list + 1] = {bag = n + i, reagent = true} end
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
local function pickup(bag, slot)
    if C_Container and C_Container.PickupContainerItem then return C_Container.PickupContainerItem(bag, slot) end
    if PickupContainerItem then return PickupContainerItem(bag, slot) end
end

-- scan = {free, slots (ordinary bags), special = {pool...}, stacks = {stack...}, totals[id], bySlot["bag:slot"]}
-- stack = {bag, slot, id, count, locked, link, general (in an ordinary bag)}
function D.Scan()
    local s = {free = 0, slots = 0, special = {}, stacks = {}, totals = {}, bySlot = {}}
    local pools = {}
    for _, b in ipairs(D.Bags()) do
        local n = numSlots(b.bag)
        if readable(n) and n > 0 then
            local free, family = numFree(b.bag)
            if not (readable(free) and readable(family)) then s.unreadable = true; free, family = 0, 0 end
            family = tonumber(family) or 0
            local key = family ~= 0 and ('family:' .. family) or b.reagent and 'reagent' or nil
            if key then
                local pool = pools[key]
                if not pool then
                    pool = {key = key, family = family, free = 0, slots = 0}
                    pools[key] = pool
                    s.special[#s.special + 1] = pool
                end
                pool.free, pool.slots = pool.free + (free or 0), pool.slots + n
            else
                s.free, s.slots = s.free + (free or 0), s.slots + n
            end
            for slot = 1, n do
                local info = slotInfo(b.bag, slot)
                if info and not (readable(info.itemID) and readable(info.count)) then
                    s.unreadable = true
                elseif info and info.itemID then
                    local st = {bag = b.bag, slot = slot, id = info.itemID, count = info.count, locked = info.locked,
                        link = info.link, general = key == nil, quality = readable(info.quality) and info.quality or nil}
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
-- all gray items, the gray items in the ordinary bags that are not listed (cheapest vendor price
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
--   plan.need     free ordinary slots < target (always true for Clean bags now: plan.all)
--   plan.eligible [itemID] = qualifying stacks (the list shows items without any dimmed)
--   plan.next     the stack to delete next (smallest qualifying stack of the first listed item
--                 that has one), plan.same = the other qualifying stacks of that item
--   plan.reason   when there is no next stack: 'locked' (one would qualify but is locked),
--                 'keep' (Keep stops every stack) or 'none' (no listed item in ordinary bags)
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
        if st.general then
            local list = byId[st.id]
            if not list then list = {}; byId[st.id] = list end
            list[#list + 1] = st
        end
    end
    local sawKeep, sawLocked = false, false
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
    if not plan.next then plan.reason = sawLocked and 'locked' or sawKeep and 'keep' or 'none' end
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

local FINISH = {target = 'target', keep = 'keep', none = 'none', failed = 'failed', stopped = 'stopped',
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
    DEFAULT_CHAT_FRAME:AddMessage(('|cffd9a06b[NgcDestroyer]|r Deleted: %s \195\151%d'):format(D.ItemLink(id, link), count))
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
    if not kind or (scan.totals[st.id] or 0) - st.count < keep then D.SetStatus('waiting'); return end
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
-- Offer when bags are full: when the ordinary bags are full, offer to delete the cheapest stack
-- that may go (D.Qualify: listed items, gray items with Include all gray items; never protected).
--   * cheapest = vendor price per piece (item info) x pieces in the stack; the whole stack goes,
--     so one ordinary slot gets free. An item whose info is not loaded yet is skipped (its price
--     is unknown, never 0; its quality unknown, never gray) and asked for; the offer is decided
--     again when the info arrives. Include all gray items off: listed items only.
--   * skipped: locked stacks, stacks in special bags (they free no ordinary slot), and stacks a
--     rule's Keep protects (a listed item goes only while pieces in bags - stack >= Keep)
--   * full = no free slot in the ordinary bags; free slots of profession/soul/reagent bags do not count
--   * one window; it changes in place on events. Cancel holds offers until the bags are not full
--     and fill up again, or until Offer now / /ngcd trash. Off: the window closes, no offers.
--   * delete only from the Delete button's OnClick (D.DeleteTrash): the slot, its count and full
--     bags are checked again first; when anything changed the offer is refreshed, nothing deleted.
-- D.trash = {full, suppressed, offer = {bag, slot, id, count, link, unit, total, trash}, plan, note, run}
---------------------------------------------------------------------------------------------
local trash = {full = false, suppressed = false, run = {mode = 'trash', stacks = 0, items = 0, fails = 0}}
D.trash = trash
D.TRASH_NOTES = {cursor = 'Empty your cursor first.', changed = 'Your bags changed: offer updated.',
    deleting = 'Deleting...', failed = 'The game did not delete it.', loading = 'Loading item prices...'}

local function cheaper(a, b)
    if not b then return true end
    if a.total ~= b.total then return a.total < b.total end
    if a.count ~= b.count then return a.count < b.count end
    if a.bag ~= b.bag then return a.bag < b.bag end
    return a.slot < b.slot
end

-- Pure (apart from asking the client for missing item info): the offer's plan from a scan.
-- plan = {scan, full, best (the stack to offer), unloaded (stacks that may qualify but whose item
-- info is missing), locked, kept (Keep protects a stack), reason ('unreadable' | 'notfull' | 'none' | 'loading')}
function D.TrashPlan(scan)
    scan = scan or D.Scan()
    local plan = {scan = scan, full = scan.slots > 0 and scan.free == 0, unloaded = 0}
    if scan.unreadable then plan.full, plan.reason = false, 'unreadable'; return plan end
    local ctx = D.QualifyContext()
    for _, st in ipairs(scan.stacks) do
        if st.general then
            local kind, r = D.Qualify(st.id, st.quality, ctx)
            local unit
            if kind then unit = select(2, D.ItemQualityPrice(st.id)) end
            if (kind and unit == nil) or r == 'unknown' then
                plan.unloaded = plan.unloaded + 1
                if plan.full then requestItem(st.id) end
            elseif kind then
                if st.locked then
                    plan.locked = true
                elseif kind == 'rule' and (scan.totals[st.id] or 0) - st.count < (r.keep or 0) then
                    plan.kept = true
                else
                    local c = {bag = st.bag, slot = st.slot, id = st.id, count = st.count, link = st.link, unit = unit,
                        total = unit * st.count, trash = kind == 'trash'}
                    if cheaper(c, plan.best) then plan.best = c end
                end
            end
        end
    end
    if not plan.full then plan.reason = 'notfull'
    elseif not plan.best then plan.reason = plan.unloaded > 0 and 'loading' or 'none' end
    return plan
end

local function sameStack(a, b)
    return a and b and a.bag == b.bag and a.slot == b.slot and a.id == b.id and a.count == b.count or false
end
local function closeTrash()
    trash.offer, trash.note = nil, nil
end

-- Decide the offer again (events, settings, Offer now). manual = Offer now / /ngcd trash: lifts a
-- Cancel. Returns the trash plan (nil when the offer is off or bags are unreadable).
function D.EvaluateTrash(scan, manual)
    if not D.TrashOn() then
        closeTrash(); trash.full, trash.suppressed = false, false
        D.Notify('trash')
        return nil
    end
    scan = scan or D.Scan()
    if D.pending and D.pending.run == trash.run then
        if now() - D.pending.at >= D.CONFIRM_TIMEOUT then
            D.CheckPending(scan, true)
        else
            D.CheckPending(scan)
        end
    end
    local plan = D.TrashPlan(scan)
    trash.plan = plan
    if plan.reason == 'unreadable' then D.Notify('trash'); return nil end          -- keep everything as it is
    if not plan.full then
        closeTrash(); trash.full, trash.suppressed = false, false                  -- the next fill-up may offer again
        D.Notify('trash')
        return plan
    end
    trash.full = true
    if manual then trash.suppressed = false end
    if trash.suppressed then trash.offer = nil; D.Notify('trash'); return plan end
    if D.pending and D.pending.run == trash.run then D.Notify('trash'); return plan end  -- the offer stays until the bags answer
    local old, note = trash.offer, trash.note
    trash.offer = plan.best
    if not plan.best then trash.note = nil
    elseif note == 'deleting' then trash.note = sameStack(old, plan.best) and 'failed' or nil   -- the bags answered (or not)
    elseif note == 'failed' and sameStack(old, plan.best) then trash.note = 'failed'
    elseif old and not sameStack(old, plan.best) then trash.note = 'changed'
    elseif not old then trash.note = nil end
    D.Notify('trash')
    return plan
end

-- Offer now / /ngcd trash. Returns ok, text (why there is no offer).
function D.OfferTrash()
    if not D.TrashOn() then return false, 'The trash offer is turned off (NgcDestroyer page).' end
    local plan = D.EvaluateTrash(nil, true)
    if not plan then return false, 'Bags unreadable now.' end
    if trash.offer then return true end
    if plan.reason == 'notfull' then return false, ('Bags are not full (%d free slots).'):format(plan.scan.free) end
    if plan.reason == 'loading' then return false, 'Loading item prices. The offer opens when they arrive.' end
    return false, D.TrashIncluded() and 'No listed or gray item can be deleted.' or 'No listed item can be deleted.'
end

function D.CancelTrash()
    if trash.full then trash.suppressed = true end
    closeTrash()
    D.Notify('trash')
end

function D.SetTrashOffer(on)
    D.ModuleDB().trashOffer = on and true or false
    D.EvaluateTrash()
    D.Notify('settings')
end

-- The Delete button's OnClick (a hardware event) and nothing else. Deletes the offered stack only
-- when the bags are still full and that slot still holds the same item and count, not locked, and
-- it is still the cheapest gray stack; otherwise the offer is refreshed and nothing is deleted.
-- Returns 'deleted' | 'changed' | 'busy' | 'cursor' | 'failed' | 'blocked' | 'none'.
function D.DeleteTrash()
    local offer = trash.offer
    if not offer or not D.TrashOn() then D.EvaluateTrash(); return 'none' end
    local t = now()
    if lastAttempt and t - lastAttempt < D.INPUT_THROTTLE then return 'busy' end
    if D.pending then
        if t - D.pending.at < D.CONFIRM_TIMEOUT then return 'busy' end
        D.CheckPending(D.Scan(), true)
        if D.pending then return 'busy' end
    end
    if cursorBusy() then trash.note = 'cursor'; D.Notify('trash'); return 'cursor' end
    local scan = D.Scan()
    local plan = D.TrashPlan(scan)
    local info = slotInfo(offer.bag, offer.slot)
    local slotSame = info and info.itemID == offer.id and info.count == offer.count and not info.locked
    if not (plan.full and slotSame and sameStack(plan.best, offer)) then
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
    if trash.blocked then                          -- ADDON_ACTION_FORBIDDEN: no retry, wait for the next fill-up
        trash.blocked = false
        if GetCursorInfo() then ClearCursor() end
        trash.suppressed = true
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
for _, e in ipairs({'PLAYER_LOGIN', 'BAG_UPDATE_DELAYED', 'ITEM_LOCK_CHANGED', 'GET_ITEM_INFO_RECEIVED',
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
    elseif event == 'ITEM_LOCK_CHANGED' then
        if D.run or D.pending then soon('lock') end
    elseif event == 'GET_ITEM_INFO_RECEIVED' then
        D.Notify('items')
        -- item info the trash offer waited for (a price is never guessed as 0)
        if (D.trash.full and D.trash.plan and D.trash.plan.unloaded > 0 and not D.trash.offer)
            or (D.plan and (D.plan.unknown or 0) > 0) then soon('items') end
    end
end)
D._events = events
