local addonName, ns = ...
-- NgcDestroyer: an NgcFarm module (sidebar -> Modules -> NgcDestroyer) that deletes the items YOU
-- listed from your bags to keep a number of free bag slots.
--  * rules: item id + Keep (pieces that always stay in your bags); nothing off the list is touched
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
-- Rules, Keep, order and the target are kept for the account (NgcFarmDB.modules.destroyer);
-- Auto per character (NgcFarmDB.modules.destroyer.chars["Name-Realm"].auto). Nothing of a run
-- is saved: every decision is made again from what is in the bags now.
local D = {VERSION = '1.3.0'}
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
    if D.FindRule(id) then D.selected = id; D.Notify('rules'); return true, id, true end
    if not itemKnown(id) then return false, 'Unknown item ID ' .. id .. '.' end
    local rules = D.Rules()
    rules[#rules + 1] = {id = id, keep = 0}
    D.selected = id
    D.Changed('rules')
    return true, id, false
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
        return {itemID = i.itemID, count = i.stackCount or 1, locked = i.isLocked and true or false, link = i.hyperlink}
    end
    if GetContainerItemInfo then
        local icon, count, locked, _, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
        if not (icon or link) then return nil end
        return {itemID = itemID or (link and tonumber(link:match('item:(%d+)'))), count = count or 1, locked = locked and true or false, link = link}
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
                        link = info.link, general = key == nil}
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
function D.OrderedRules(order)
    order = order or D.Order()
    local out = {}
    for i, r in ipairs(D.Rules()) do out[i] = {rule = r, index = i} end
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
    ordered = ordered or D.OrderedRules()
    local target = D.FreeSlots()
    local plan = {scan = scan, target = target, free = scan.free, need = all or scan.free < target, all = all or nil,
        same = {}, candidates = 0, eligible = {}}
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
    local _, rule = D.FindRule(st.id)
    if not rule or (scan.totals[st.id] or 0) - st.count < (rule.keep or 0) then D.SetStatus('waiting'); return end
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
    if D.run then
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
    end
end)
D._events = events
