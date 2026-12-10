local _, ns = ...
-- Auto-sell eligible items at vendors (1.5.0, off unless turned on; account setting).
--  * when a vendor opens, sells what qualifies by the same rules as destroying (D.Qualify: your
--    list, gray items with Include all gray items, never Never destroy items) and Keep: only the
--    pieces above Keep (all carried bags) are sold. Maximum stack value does not apply to selling.
--  * one sale at a time (UseContainerItem on the stack), each counted only when the bags show the
--    stack gone; the next sale follows a short pause. Right before each sale the slot is read again
--    (same item and count, not locked) and the rules are applied again from a fresh scan.
--  * Keep inside a stack: the surplus is split off (SplitContainerItem) into a free slot (D.SplitSlot)
--    and that new stack is sold; with no free slot the stack is skipped with a reason.
--  * never while a delete waits for the bags, never while you hold something on the cursor, and
--    nothing is destroyed while selling runs (D.Selling). Items that did not sell stay in your bags.
--  * the vendor closing, three failed sales in a row or a blocked action stop it; failed stacks are
--    skipped for this visit (no loop). The chat gets one summary: stacks, pieces, money received.
local D = ns.D
D.SELL_STEP = .25          -- seconds between two sales
D.SELL_TIMEOUT = 2         -- seconds to wait for the bags to show a sale (or a split)
D.SELL_MAX_FAILS = 3       -- failed sales in a row before selling stops
D.merchantOpen = false
D.SELL_REASONS = {
    nosplit = 'Keep needs a split and no fitting bag slot is free',
    splitfail = 'the split did not work',
    noprice = 'price not loaded yet',
    novalue = 'vendors do not buy it',
    locked = 'locked',
    failed = 'the vendor did not take it',
}

local function after(delay, fn)
    if C_Timer and C_Timer.After then C_Timer.After(delay, fn) else fn() end
end
local function money() return GetMoney and GetMoney() or 0 end
local function useItem(bag, slot)
    if C_Container and C_Container.UseContainerItem then return C_Container.UseContainerItem(bag, slot) end
    if UseContainerItem then return UseContainerItem(bag, slot) end
end
local function split(bag, slot, n)
    if C_Container and C_Container.SplitContainerItem then return C_Container.SplitContainerItem(bag, slot, n) end
    if SplitContainerItem then return SplitContainerItem(bag, slot, n) end
end
local function shown(f) return f and type(f.IsShown) == 'function' and f:IsShown() end
-- A vendor window and nothing that would take the item instead (bank, mail): UseContainerItem
-- outside a vendor uses or equips the item, so this is checked right before every sale.
local function merchantReady()
    if not D.merchantOpen then return false end
    if MerchantFrame and type(MerchantFrame.IsShown) == 'function' and not MerchantFrame:IsShown() then return false end
    if shown(BankFrame) or shown(SendMailFrame) or shown(MailFrame) then return false end
    return true
end
D.MerchantReady = merchantReady

-- Largest stack first: whole stacks that fit the surplus go as they are, so fewer splits.
local function larger(a, b)
    if a.count ~= b.count then return a.count > b.count end
    if a.bag ~= b.bag then return a.bag < b.bag end
    return a.slot < b.slot
end

-- What may be sold now (pure, apart from asking for missing item info).
-- Returns {list = {entry...}, reasons = {[reason] = stacks}}; entry = {bag, slot, id, count, link,
-- unit, key, split (pieces to split off and sell; nil = the whole stack)}.
function D.SellPlan(scan, skip)
    skip = skip or {}
    local ctx = D.QualifyContext()
    local out = {list = {}, reasons = {}}
    local function why(r) out.reasons[r] = (out.reasons[r] or 0) + 1 end
    local byId, ids = {}, {}
    for _, st in ipairs(scan.stacks) do
        if not byId[st.id] then byId[st.id] = {}; ids[#ids + 1] = st.id end
        local l = byId[st.id]
        l[#l + 1] = st
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local list = byId[id]
        local kind, r = D.Qualify(id, list[1].quality, ctx)
        if kind then
            local _, unit = D.ItemQualityPrice(id)
            if unit == nil then
                why('noprice'); D.RequestItem(id)
            elseif unit <= 0 then
                why('novalue')
            else
                local keep = kind == 'rule' and (r.keep or 0) or 0
                local surplus = (scan.totals[id] or 0) - keep           -- Keep: only these pieces may go
                table.sort(list, larger)
                for _, st in ipairs(list) do
                    if surplus <= 0 then break end
                    local key = D.StackKey(st)
                    if skip[key] then
                        -- failed or skipped earlier in this visit
                    elseif st.locked then
                        why('locked')
                    else
                        local e = {bag = st.bag, slot = st.slot, id = id, count = st.count, link = st.link, unit = unit, key = key}
                        if st.count > surplus then e.split = surplus end
                        out.list[#out.list + 1] = e
                        surplus = surplus - math.min(st.count, surplus)
                    end
                end
            end
        end
    end
    return out
end

local step
local function schedule(delay) after(delay or D.SELL_STEP, function() step() end) end

function D.StartSelling()
    if not D.AutoSellOn() or D.Selling() or not merchantReady() then return false end
    if D.pending then D.sellWaiting = true; return false end            -- a delete waits for the bags first
    D.sellWaiting = nil
    D.sell = {active = true, stacks = 0, items = 0, value = 0, fails = 0, skip = {}, reasons = {}, startMoney = money()}
    D.Notify('trash'); D.Notify('state')
    schedule(0)
    return true
end

local function note(s, r) s.reasons[r] = (s.reasons[r] or 0) + 1 end
local function failed(s, key, reason)
    s.skip[key] = true
    note(s, reason)
    s.fails = s.fails + 1
    if s.fails >= D.SELL_MAX_FAILS then D.StopSelling('failed') else schedule() end
end

-- One sale (or split). Runs from the vendor event and the pause after each confirmed sale.
function step()
    local s = D.sell
    if not (s and s.active) or s.current then return end
    if not merchantReady() then return D.StopSelling('closed') end
    if D.CursorBusy() then return D.StopSelling('cursor') end           -- never drop what you hold
    if D.pending then return schedule(.5) end
    local scan = D.Scan()
    if scan.unreadable then return D.StopSelling('unreadable') end
    local plan = D.SellPlan(scan, s.skip)
    for r, n in pairs(plan.reasons) do if r ~= 'locked' then s.reasons[r] = math.max(s.reasons[r] or 0, n) end end
    local e = plan.list[1]
    if not e then return D.StopSelling('done') end
    -- the slot again, right before: same item, same count, not locked
    local info = D.SlotInfo(e.bag, e.slot)
    if not (info and info.itemID == e.id and info.count == e.count and not info.locked) then return schedule() end
    if e.split then
        local free = D.SplitSlot(scan, e)
        if not free then s.skip[e.key] = true; note(s, 'nosplit'); return schedule(0) end
        split(e.bag, e.slot, e.split)
        local kind, id = GetCursorInfo()
        if kind ~= 'item' or id ~= e.id then
            if kind then ClearCursor() end
            return failed(s, e.key, 'splitfail')
        end
        D.Pickup(free.bag, free.slot)
        if GetCursorInfo() then ClearCursor(); return failed(s, e.key, 'splitfail') end
        local c = {split = true, bag = free.bag, slot = free.slot, id = e.id, count = e.split, src = e.key}
        s.current = c
        after(D.SELL_TIMEOUT, function() if D.sell == s and s.current == c then D.SellOnBags(D.Scan(), true) end end)
        return
    end
    local c = {bag = e.bag, slot = e.slot, id = e.id, count = e.count, before = scan.totals[e.id] or 0, unit = e.unit,
        link = e.link, key = e.key}
    s.current = c
    useItem(e.bag, e.slot)
    if not s.active then return end                                       -- blocked by the game (D.StopSelling ran)
    after(D.SELL_TIMEOUT, function() if D.sell == s and s.current == c then D.SellOnBags(D.Scan(), true) end end)
end
D.SellStep = function() return step() end

-- Bags changed (BAG_UPDATE_DELAYED through D.Evaluate) or the wait ran out: confirm the sale or
-- the split. A sale counts only when the bags show the stack gone.
function D.SellOnBags(scan, timedOut)
    if D.sellWaiting and not D.pending and not D.Selling() then D.sellWaiting = nil; D.StartSelling(); return end
    local s = D.sell
    local c = s and s.active and s.current
    if not c then return end
    local st = scan.bySlot[c.bag .. ':' .. c.slot]
    if c.split then
        if st and st.id == c.id and st.count == c.count then s.current = nil; schedule(); return 'split' end
        if timedOut then s.current = nil; failed(s, c.src, 'splitfail'); return 'failed' end
        return 'waiting'
    end
    local total = scan.totals[c.id] or 0
    local same = st and st.id == c.id and st.count == c.count
    if total <= c.before - c.count or (not same and total < c.before) then
        s.current = nil
        s.stacks, s.items, s.value, s.fails = s.stacks + 1, s.items + c.count, s.value + c.unit * c.count, 0
        D.AddHistory('sold', c.id, c.count, c.link, c.unit * c.count)
        schedule()
        return 'sold'
    end
    if timedOut then s.current = nil; failed(s, c.key, 'failed'); return 'failed' end
    return 'waiting'
end

-- End of selling: one summary line with what was really sold and the money received.
D.SELL_STOPS = {closed = 'The vendor closed: selling stopped.', failed = 'Stopped: items the vendor did not take stay in your bags.',
    cursor = 'Stopped: you hold something on the cursor.', unreadable = 'Stopped: bags unreadable.',
    blocked = 'The game blocked selling. Nothing is retried.', off = 'Auto-sell turned off.'}
function D.StopSelling(reason, func)
    local s = D.sell
    if not (s and s.active) then return end
    s.active, s.current, s.reason = false, nil, reason
    local got = money() - s.startMoney
    s.money = got >= 0 and got or s.value
    D.lastSale = s
    local parts = {}
    if s.stacks > 0 then
        parts[#parts + 1] = ('sold %d stack%s (%d item%s) for %s.'):format(s.stacks, s.stacks == 1 and '' or 's', s.items,
            s.items == 1 and '' or 's', D.MoneyText(s.money))
    end
    if reason ~= 'done' and D.SELL_STOPS[reason] then
        parts[#parts + 1] = reason == 'blocked' and func and ('The game blocked %s. Nothing is retried.'):format(func) or D.SELL_STOPS[reason]
    end
    local skipped = {}
    for r, n in pairs(s.reasons) do
        if D.SELL_REASONS[r] and r ~= 'locked' then skipped[#skipped + 1] = ('%d %s'):format(n, D.SELL_REASONS[r]) end
    end
    table.sort(skipped)
    if #skipped > 0 then parts[#parts + 1] = 'Not sold: ' .. table.concat(skipped, '; ') .. '.' end
    if #parts > 0 then D.Say(table.concat(parts, ' ')) end
    D.Notify('history'); D.Notify('trash'); D.Notify('state')
    if D.loaded then D.Evaluate('sold') end
end

function D.SetAutoSell(on)
    D.ModuleDB().autoSell = on and true or false
    if not on and D.Selling() then D.StopSelling('off') end
    if on then D.StartSelling() end
    D.Notify('settings')
end

local events = CreateFrame('Frame')
for _, e in ipairs({'MERCHANT_SHOW', 'MERCHANT_CLOSED'}) do pcall(events.RegisterEvent, events, e) end
events:SetScript('OnEvent', function(_, event)
    if event == 'MERCHANT_SHOW' then
        D.merchantOpen = true
        if D.AutoSellOn() then D.StartSelling() end
    elseif event == 'MERCHANT_CLOSED' then
        D.merchantOpen, D.sellWaiting = false, nil
        if D.Selling() then D.StopSelling('closed') end
    end
end)
D._sellEvents = events
