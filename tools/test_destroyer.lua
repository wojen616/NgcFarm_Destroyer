-- Tests for NgcDestroyer with a mocked WoW API (bags, cursor, server confirmations, events).
-- Run: python3 tools/test_destroyer.py   (Lua through lupa, from the repository root)
local noop = function() end
local F = {}
local FM = {__index = function(_, k) return F[k] or (type(k) == 'string' and k:match('^%u') and noop) or nil end}
local frames = {}
function F:SetScript(k, v) self.scripts[k] = v end
function F:GetScript(k) return self.scripts[k] end
function F:HookScript(k, v)
    local old = self.scripts[k]
    self.scripts[k] = function(...) if old then old(...) end v(...) end
end
function F:RegisterEvent(e) self.events[e] = true end
function F:UnregisterAllEvents() self.events = {} end
function F:SetText(t) self.text = t end
function F:GetText() return self.text end
function F:SetChecked(v) self.checked = v end
function F:GetChecked() return self.checked end
function F:SetEnabled(v) self.enabledFlag = v end
function F:IsVisible() return self.visible ~= false end
function F:IsShown() return self.shown end
function F:Show() self.shown = true end
function F:Hide() self.shown = false end
function F:SetShown(v) self.shown = v and true or false end
function F:HasFocus() return self.focus == true end
function F:CreateTexture() return CreateFrame('Texture', nil, self) end
function F:CreateFontString() return CreateFrame('FontString', nil, self) end
function F:SetTexture(t) self.texture = t end
function F:AddLine(t) self.lines = self.lines or {}; self.lines[#self.lines + 1] = t end
function F:SetColorTexture(...) self.color = {...} end
function CreateFrame(kind, name, parent)
    local f = setmetatable({kind = kind, parent = parent, scripts = {}, events = {}, shown = true}, FM)
    if name then _G[name] = f end
    frames[#frames + 1] = f
    return f
end
UIParent = CreateFrame('Frame', 'UIParent')
WorldFrame = CreateFrame('Frame', 'WorldFrame')
GameTooltip = CreateFrame('GameTooltip', 'GameTooltip')
local chat = {}
DEFAULT_CHAT_FRAME = {AddMessage = function(_, m) chat[#chat + 1] = m end}
NUM_BAG_SLOTS = 4
NUM_REAGENTBAG_SLOTS = 0
local clock = 100
function GetTime() return clock end
local function advance(s) clock = clock + s end
function GetRealmName() return 'Forever' end
local player = 'Farmer'
function UnitName() return player end
function InCombatLockdown() return false end
SlashCmdList = {}
function hooksecurefunc(a, b, c)
    if type(a) == 'string' then local old = _G[a]; _G[a] = function(...) local r = old(...); b(...); return r end
    else local old = a[b]; a[b] = function(...) local r = old(...); c(...); return r end end
end
function ChatEdit_InsertLink() return false end

-- Items: names, known ids, prices (AH unit, vendor unit)
local names = {[2589] = 'Linen Cloth', [2592] = 'Wool Cloth', [4306] = 'Silk Cloth', [765] = 'Silverleaf',
    [2447] = 'Peacebloom', [118] = 'Minor Healing Potion', [6948] = 'Hearthstone', [3371] = 'Empty Vial', [1205] = 'Melon Juice'}
local ah = {[2589] = 50, [2592] = 120, [4306] = 300, [765] = 40, [2447] = 30, [118] = 80}
local vendor = {[2589] = 13, [2592] = 33, [4306] = 37, [765] = 10, [2447] = 10, [118] = 5, [3371] = 1, [1205] = 25}
-- 1.4.0 trash offer: gray items (quality 0), vendor price per piece, item info not loaded yet
names[9001], names[9002], names[9003], names[9004] = 'Torn Pelt', 'Cracked Fang', 'Broken Tooth', 'Dull Shard'
vendor[9001], vendor[9002], vendor[9003], vendor[9004] = 5, 30, 2, 1
local quality = {[9001] = 0, [9002] = 0, [9003] = 0, [9004] = 0}
local unloaded = {}
-- 1.6.0: bag items put on (class Container = 1, subclass = Enum.ItemContainerSubclass); the names
-- are on purpose misleading: only the type may decide
local bagTypes = {[50001] = 11, [50002] = 1, [50003] = 7, [50004] = 2, [50005] = 0}
names[50001], names[50002], names[50003], names[50004], names[50005] = 'Big Pouch', 'Felcloth Bag', 'Kodo Satchel', 'Herb Sack', 'Reagent Bag'
local bagInfoKnown = true
C_Item = {
    GetItemInfoInstant = function(id)
        if bagTypes[id] then
            if not bagInfoKnown then return nil end
            return id, 'Container', 'Bag', 'INVTYPE_BAG', 'icon' .. id, 1, bagTypes[id]
        end
        return names[id] and id or nil
    end,
    GetItemInfo = function(id)
        if names[id] and not unloaded[id] then
            local q = quality[id] or 1
            return names[id], (q == 0 and '|cff9d9d9d' or '|cffffffff') .. '|Hitem:' .. id .. '|h[' .. names[id] .. ']|h|r', q,
                1, 1, 'Misc', 'Junk', 20, '', 'icon' .. id, vendor[id] or 0
        end
    end,
    GetItemNameByID = function(id) return names[id] end,
    GetItemIconByID = function(id) return 'icon' .. id end,
    RequestLoadItemDataByID = noop,
}
NgcFarm = {Prices = {Quote = function(id, count) return {marketUnit = ah[id], vendorUnit = vendor[id]} end}}

-- Bags: bag -> {slots = n, family = 0, items = {[slot] = {id, n, locked}}}
local bags
local function setBags(t)
    bags = {}
    for bag = 0, 4 do bags[bag] = {slots = 0, family = 0, items = {}} end
    for bag, b in pairs(t) do bags[bag] = {slots = b.slots, family = b.family or 0, items = b.items or {}, item = b.item} end
end
-- the bag item put on in a container slot (inventory slot = 100 + container id in the mock)
function GetInventoryItemID(unit, inv)
    local b = unit == 'player' and bags[inv - 100]
    return b and b.slots > 0 and b.item or nil
end
local cursor, deleted, server, deleteBlocked, others = nil, {}, {}, false, nil
local deleteHook
local secret = false
C_Container = {
    ContainerIDToInventoryID = function(bag) return bag + 100 end,
    GetContainerNumSlots = function(bag) return bags[bag] and bags[bag].slots or 0 end,
    GetContainerNumFreeSlots = function(bag)
        local b = bags[bag]
        if not b then return 0, 0 end
        local free = 0
        for s = 1, b.slots do if not b.items[s] then free = free + 1 end end
        return free, b.family
    end,
    GetContainerItemInfo = function(bag, slot)
        local it = bags[bag] and bags[bag].items[slot]
        if not it then return nil end
        return {itemID = it.id, stackCount = it.n, isLocked = it.locked or false, hyperlink = '|Hitem:' .. it.id .. '|h[' .. (names[it.id] or '?') .. ']|h',
            quality = not unloaded[it.id] and (quality[it.id] or 1) or nil}
    end,
    PickupContainerItem = function(bag, slot)
        local it = bags[bag].items[slot]
        if cursor and cursor.split and not it then             -- place a split-off stack in an empty slot
            local src = bags[cursor.bag].items[cursor.slot]
            src.n, src.locked = src.n - cursor.split, false
            bags[bag].items[slot] = {id = cursor.id, n = cursor.split}
            cursor = nil
            return
        end
        if cursor or not it or it.locked then return end
        it.locked = true
        cursor = {bag = bag, slot = slot, id = it.id}
    end,
    -- 1.5.0 selling: at an open vendor the stack is sold once the server answers (confirmSales);
    -- anywhere else the item would be USED (recorded in used: must never happen)
    UseContainerItem = function(bag, slot)
        local it = bags[bag].items[slot]
        if not it or it.locked then return end
        if not vendorOpen then used[#used + 1] = it.id; return end
        it.locked = true
        sales[#sales + 1] = {bag = bag, slot = slot}
    end,
    SplitContainerItem = function(bag, slot, n)
        local it = bags[bag].items[slot]
        if cursor or not it or it.locked or n >= it.n then return end
        it.locked = true
        cursor = {bag = bag, slot = slot, id = it.id, split = n}
    end,
}
vendorOpen, used, sales, refuse, coins = false, {}, {}, {}, 0
function GetMoney() return coins end
MerchantFrame = CreateFrame('Frame', 'MerchantFrame')
MerchantFrame.shown = false
-- fake timers for the selling tests only (other tests run without C_Timer: everything at once)
local timers = {}
local fakeTimer = {After = function(d, fn) timers[#timers + 1] = {at = clock + d, fn = fn} end}
local function runTimers(seconds)
    local stop = clock + (seconds or 0)
    while true do
        table.sort(timers, function(a, b) return a.at < b.at end)
        local t = timers[1]
        if not t or t.at > stop then break end
        table.remove(timers, 1)
        if t.at > clock then clock = t.at end
        t.fn()
    end
    if stop > clock then clock = stop end
end
local function confirmSales()
    for _, c in ipairs(sales) do
        local it = bags[c.bag].items[c.slot]
        if refuse[it.id] then it.locked = false else
            coins = coins + (vendor[it.id] or 0) * it.n
            bags[c.bag].items[c.slot] = nil
        end
    end
    sales = {}
end
function GetCursorInfo() if cursor then return 'item', cursor.id end if others then return others end end
function ClearCursor()
    if cursor then local it = bags[cursor.bag].items[cursor.slot]; if it then it.locked = false end end
    cursor, others = nil, nil
end
function DeleteCursorItem()
    if deleteHook then deleteHook() end
    if not cursor or deleteBlocked then return end
    server[#server + 1] = cursor
    cursor = nil
end
-- The server answers: the deleted stacks leave the bags, then BAG_UPDATE_DELAYED.
local fire
local function confirm(lose)
    for _, c in ipairs(server) do
        local it = bags[c.bag].items[c.slot]
        if lose then it.locked = false else
            deleted[#deleted + 1] = {id = it.id, n = it.n}
            bags[c.bag].items[c.slot] = nil
        end
    end
    server = {}
    fire('BAG_UPDATE_DELAYED')
end

-- NgcFarm API stub (no UI kit: the module's own fallbacks build the page)
local registered
local saved = {}
NgcFarmAPI = {
    DB = function(id) saved[id] = saved[id] or {}; return saved[id] end,
    RegisterModule = function(info) registered = info end,
    Open = function() return true end,
    Money = function(c) return tostring(c) .. 'c' end,
}

-- Load the addon files (as the TOC does)
local ns = {}
local function load(file)
    local chunk = assert(loadfile(file))
    chunk('NgcFarm_Destroyer', ns)
end
load('Core.lua'); load('Sell.lua'); load('BagCounter.lua'); load('UI.lua'); load('Baganator.lua')
local D = ns.D
local eventFrame = D._events
function fire(e, ...)
    eventFrame.scripts.OnEvent(eventFrame, e, ...)
    local sf = D._sellEvents                         -- 1.5.0: Sell.lua's vendor events
    if sf and sf.events[e] then sf.scripts.OnEvent(sf, e, ...) end
end
-- 1.3.0: no key/world hooks any more; a click on Delete next (D.DeleteNext) is the input
local function key() D.DeleteNext() end
local function click() D.DeleteNext() end

local function reset(bagSetup)
    saved = {}
    D._db = nil
    D.run, D.pending, D.last, D.plan, D.selected, D.warned, D.resultFree = nil, nil, nil, nil, nil, nil, nil
    D.status = 'ready'
    cursor, others, deleted, server, deleteBlocked, deleteHook = nil, nil, {}, {}, false, nil
    D.trash.low, D.trash.suppressed, D.trash.offer, D.trash.note, D.trash.plan, D.trash.session = false, false, nil, nil, nil, nil
    D.trash.skipped = {}
    D.sell, D.lastSale, D.sellWaiting, D.merchantOpen = nil, nil, nil, false
    vendorOpen, used, sales, refuse, coins, timers, C_Timer = false, {}, {}, {}, 0, {}, nil
    MerchantFrame.shown = false
    unloaded = {}
    player = 'Farmer'
    advance(10)
    setBags(bagSetup or {})
    if not D.loaded then fire('PLAYER_LOGIN') else D.Evaluate('test') end
end
local function rule(id, keep) D.AddRule(id); if keep then D.SetKeep(id, keep) end end
local function step() advance(.31); key() end
local function eq(a, b, msg) if a ~= b then error((msg or '') .. ': expected ' .. tostring(b) .. ', got ' .. tostring(a), 2) end end
local function ok(v, msg) if not v then error(msg or 'expected true', 2) end end
local function deletedIDs() local t = {} for _, d in ipairs(deleted) do t[#t + 1] = d.id .. 'x' .. d.n end return table.concat(t, ',') end
-- bag 0: 4 slots, all full
local function full(items) return {[0] = {slots = #items, items = items}} end

local tests = {}
local function test(name, fn) tests[#tests + 1] = {name, fn} end

test('registers as an NgcFarm module with its icon', function()
    ok(registered and registered.id == 'destroyer' and registered.name == 'Destroyer', 'registered')
    ok(registered.icon:find('NgcFarm_Destroyer\\Media\\destroyer'), 'icon path')
    ok(type(registered.Build) == 'function' and type(registered.OnShow) == 'function', 'callbacks')
end)

test('NgcFarm 3.4 shortcut: Destroyer / Open bag cleanup opens the page only', function()
    local sc = registered.shortcut
    ok(sc and sc.label == 'Destroyer' and sc.action == 'Open bag cleanup' and type(sc.Open) == 'function', 'shortcut')
    local toc = assert(io.open('NgcFarm_Destroyer.toc', 'rb')):read('*a')
    ok(toc:find('## X-NgcFarm-Module: destroyer', 1, true) and toc:find('## X-NgcFarm-Name: Destroyer', 1, true), 'TOC fields')
    local openedId
    local open = NgcFarmAPI.Open
    NgcFarmAPI.Open = function(id) openedId = id; return true end
    local deleted = 0
    local pick = _G.C_Container and C_Container.PickupContainerItem
    local del = _G.DeleteCursorItem
    _G.DeleteCursorItem = function() deleted = deleted + 1 end
    ok(sc.Open() == true and openedId == 'destroyer' and deleted == 0, 'opens, deletes nothing')
    _G.DeleteCursorItem = del
    NgcFarmAPI.Open = open
end)

test('Keep = 0: smallest stack first, stops at the target', function()
    reset(full({{id = 2589, n = 20}, {id = 2589, n = 5}, {id = 2589, n = 12}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetFreeSlots(2)
    eq(D.CleanUp(), true, 'started')
    eq(D.status, 'cleaning')
    confirm()
    eq(deletedIDs(), '2589x5')
    eq(D.status, 'waiting', 'needs a second slot: waits for input')
    step(); confirm()
    eq(deletedIDs(), '2589x5,2589x12')
    eq(D.status, 'target')
    eq(D.run, nil, 'run ended')
    step()
    eq(#deleted, 2, 'nothing after the target')
    eq(D.last.stacks, 2); eq(D.last.items, 17)
end)

test('Keep > 0: several stacks of one item, Keep never broken', function()
    reset(full({{id = 2589, n = 20}, {id = 2589, n = 5}, {id = 2589, n = 12}, {id = 4306, n = 3}}))
    rule(2589, 20)                                   -- 37 pieces, keep 20: 5 and 12 may go (37-17=20)
    D.SetFreeSlots(3)
    D.CleanUp(); confirm()
    step(); confirm()
    step()
    eq(deletedIDs(), '2589x5,2589x12')
    local left = 0
    for _, it in pairs(bags[0].items) do if it.id == 2589 then left = left + it.n end end
    ok(left >= 20, 'kept ' .. left)
    eq(D.status, 'keep', 'reason shown')
    eq(D.run, nil)
end)

test('no stack can go without breaking Keep', function()
    reset(full({{id = 2589, n = 20}, {id = 2589, n = 20}, {id = 4306, n = 3}}))
    rule(2589, 25)                                   -- 40 - 20 = 20 < 25
    eq(D.CleanUp(), false, 'not started')
    eq(#deleted, 0); eq(cursor, nil)
    eq(D.status, 'keep')
end)

test('target already reached: nothing deleted', function()
    reset({[0] = {slots = 4, items = {{id = 2589, n = 20}}}})
    rule(2589)
    eq(D.CleanUp(), false)
    eq(D.status, 'target')
    eq(#server, 0)
end)

test('never deletes items that are not listed', function()
    reset(full({{id = 4306, n = 1}, {id = 765, n = 1}, {id = 6948, n = 1}}))
    rule(2589)
    eq(D.CleanUp(), false)
    eq(D.status, 'none')
    eq(#server, 0)
end)

test('cursor busy: the held item is never touched, then it goes on', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589)
    others = 'money'
    D.CleanUp()
    eq(#server, 0); eq(D.status, 'cursor')
    others = nil
    step(); confirm()
    eq(deletedIDs(), '2589x5')
end)

test('locked stack: skipped, waits, never retried in a loop', function()
    reset(full({{id = 2589, n = 5, locked = true}, {id = 4306, n = 3}}))
    rule(2589)
    eq(D.CleanUp(), false)
    eq(D.status, 'locked')
    reset(full({{id = 2589, n = 5, locked = true}, {id = 2589, n = 9}, {id = 4306, n = 3}}))
    rule(2589)
    D.CleanUp(); confirm()
    eq(deletedIDs(), '2589x9', 'took the free stack')
end)

test('locked during a run: waits for the lock to clear', function()
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 9}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetFreeSlots(2)
    D.CleanUp(); confirm()
    bags[0].items[2].locked = true
    D.Evaluate('bags')
    eq(D.status, 'locked'); ok(D.run, 'run still on')
    step(); step()
    eq(#server, 0, 'no attempt on a locked stack')
    bags[0].items[2].locked = false
    D.Evaluate('lock')
    step(); confirm()
    eq(deletedIDs(), '2589x5,2589x9')
end)

test('bags sorted while waiting: the stack is found where it is now', function()
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 9}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetFreeSlots(2)
    D.CleanUp(); confirm()                           -- slot 1 freed
    -- the player sorts: 9 moves to slot 1, silk to slot 2, slot 3 empty -> 1 free
    bags[0].items = {{id = 2589, n = 9}, {id = 4306, n = 3}}
    fire('BAG_UPDATE_DELAYED')
    step()
    eq(cursor, nil)
    eq(server[1] and server[1].slot, 1, 'took slot 1 (new place)')
    confirm()
    eq(deletedIDs(), '2589x5,2589x9')
end)

test('rule removed or Keep raised while waiting', function()
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 9}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetFreeSlots(2)
    D.CleanUp(); confirm()
    D.SetKeep(2589, 9)                               -- 9 left, keep 9: nothing may go
    step()
    eq(#server, 0)
    eq(D.status, 'keep'); eq(D.run, nil)
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 9}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetFreeSlots(2)
    D.CleanUp(); confirm()
    D.RemoveRule(2589)
    step()
    eq(#server, 0)
    ok(bags[0].items[2] and bags[0].items[3], 'stacks still in bags')
end)

test('AH price order: no price first, then cheapest, ties keep the manual order', function()
    reset({})
    for _, id in ipairs({3371, 4306, 765, 2447, 1205}) do rule(id) end
    ah[1205] = 30                                    -- same as Peacebloom (2447)
    D.SetOrder('ah')
    local order = {}
    for _, e in ipairs(D.OrderedRules()) do order[#order + 1] = e.rule.id end
    eq(table.concat(order, ','), '3371,2447,1205,765,4306', 'ah order')
    ah[1205] = nil
    D.SetOrder('vendor')
    order = {}
    for _, e in ipairs(D.OrderedRules()) do order[#order + 1] = e.rule.id end
    eq(table.concat(order, ','), '3371,765,2447,1205,4306', 'vendor order (ties: manual)')
    D.SetOrder('manual')
    order = {}
    for _, e in ipairs(D.OrderedRules()) do order[#order + 1] = e.rule.id end
    eq(table.concat(order, ','), '3371,4306,765,2447,1205', 'manual order kept')
end)

test('AH order decides what goes first in a run', function()
    reset(full({{id = 4306, n = 2}, {id = 2589, n = 10}, {id = 3371, n = 1}}))
    rule(4306); rule(3371); rule(2589)
    D.SetOrder('ah')                                 -- vial (no price) first, then linen 50 < silk 300
    D.SetFreeSlots(3)
    D.CleanUp(); confirm(); step(); confirm(); step(); confirm()
    eq(deletedIDs(), '3371x1,2589x10,4306x2', 'no price first, then cheapest')
end)

test('manual order: up and down', function()
    reset({})
    rule(2589); rule(4306); rule(765)
    D.MoveRule(765, -1)
    D.MoveRule(2589, 1)
    local order = {}
    for _, r in ipairs(D.Rules()) do order[#order + 1] = r.id end
    eq(table.concat(order, ','), '765,2589,4306')
    eq(D.MoveRule(765, -1), false, 'top stays')
end)

test('special bags: their free slots and stacks do not count for the target', function()
    reset({[0] = {slots = 2, items = {{id = 2589, n = 4}, {id = 4306, n = 3}}},
        [1] = {slots = 4, family = 0x20, items = {{id = 765, n = 2}}}})      -- herb bag, 3 free
    rule(765)
    local plan = D.Evaluate('test')
    eq(plan.free, 0, 'herb bag slots are not free space')
    eq(plan.need, true)
    eq(plan.next, nil, 'a herb in the herb bag frees no ordinary slot')
    eq(D.CleanUp(), false)
    eq(#server, 0)
    -- Keep counts pieces in every bag: 2 in the herb bag + 3 in the backpack, keep 2 -> the 3 may go
    reset({[0] = {slots = 2, items = {{id = 765, n = 3}, {id = 4306, n = 3}}},
        [1] = {slots = 4, family = 0x20, items = {{id = 765, n = 2}}}})
    rule(765, 2)
    D.CleanUp(); confirm()
    eq(deletedIDs(), '765x3')
    reset({[0] = {slots = 2, items = {{id = 765, n = 3}, {id = 4306, n = 3}}},
        [1] = {slots = 4, family = 0x20, items = {{id = 765, n = 2}}}})
    rule(765, 3)                                     -- 5 - 3 = 2 < 3
    eq(D.CleanUp(), false); eq(D.status, 'keep')
end)

test('Stop ends the run: no more deletes on input', function()
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 9}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetFreeSlots(3)
    D.CleanUp(); confirm()
    eq(D.Stop(), true)
    step(); click()
    eq(#deleted, 1)
    eq(D.status, 'stopped')
end)

test('a delete counts only when the bags show it', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589)
    D.CleanUp()
    eq(D.last.stacks, 0, 'not counted before the bags change')
    step()
    eq(#server, 1, 'no second delete while one is waiting')
    confirm(true)                                    -- server refused: stack still there, unlocked
    advance(1.1); D.Evaluate('bags')
    eq(D.last.stacks, 0)
    eq(D.run.fails, 1)
    step(); confirm()
    eq(D.last.stacks, 1); eq(D.last.items, 5)
end)

test('delete blocked by the game: stack back, three failures stop the run', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589)
    deleteBlocked = true
    D.CleanUp()
    eq(cursor, nil, 'cursor cleared')
    eq(bags[0].items[1].locked, false, 'stack back in its slot')
    step(); step()
    eq(D.status, 'failed'); eq(D.run, nil)
    eq(#deleted, 0)
end)

test('no confirmation: times out once, not counted', function()
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 6}, {id = 4306, n = 3}}))
    rule(2589)
    D.CleanUp()
    advance(D.CONFIRM_TIMEOUT + .1); key()
    eq(D.last.stacks, 0)
    eq(D.run.fails, 1)
end)

test('input throttle: at most one delete per 0.3 s', function()
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 9}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetFreeSlots(2)
    D.CleanUp(); confirm()
    advance(.1); key()
    eq(#server, 0, 'too soon')
    advance(.25); key()
    eq(#server, 1)
end)

test('Auto: off by default, waits for input, cleans to the target, per character', function()
    reset({[0] = {slots = 3, items = {{id = 2589, n = 5}, {id = 4306, n = 3}}}})
    rule(2589)
    eq(D.AutoOn(), false, 'off by default')
    bags[0].items[3] = {id = 765, n = 1}
    fire('BAG_UPDATE_DELAYED')
    eq(D.run, nil, 'no run without Auto')
    eq(D.status, 'below')
    D.SetAuto(true)
    ok(D.run and D.run.mode == 'auto', 'auto run prepared')
    eq(#server, 0, 'nothing deleted without input')
    eq(D.status, 'waiting')
    click(); confirm()
    eq(deletedIDs(), '2589x5')
    eq(D.run, nil); eq(D.status, 'target')
    -- bags fill again: ready for the next time
    bags[0].items[1] = {id = 2589, n = 7}
    fire('BAG_UPDATE_DELAYED')
    ok(D.run, 'auto again')
    -- another character: Auto is off there
    player = 'Alt'
    eq(D.AutoOn(), false, 'alt not affected')
    player = 'Farmer'
    eq(D.AutoOn(), true)
end)

test('turning Auto off cancels the waiting automatic run', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetAuto(true)
    ok(D.run, 'prepared')
    D.SetAuto(false)
    eq(D.run, nil)
    step()
    eq(#server, 0)
    eq(D.status, 'autooff')
end)

test('Auto: stuck on Keep tells once and does not loop', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589, 5)
    local before = #chat
    D.SetAuto(true)
    eq(D.run, nil)
    eq(D.status, 'keep')
    fire('BAG_UPDATE_DELAYED'); fire('BAG_UPDATE_DELAYED')
    eq(#chat - before, 1, 'one message')
end)

test('Auto after a failed run does not restart until the bags change', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589)
    deleteBlocked = true
    D.SetAuto(true)
    step(); step(); step()
    eq(D.status, 'failed')
    fire('BAG_UPDATE_DELAYED')
    eq(D.run, nil, 'no new run with the same bags')
end)

test('Clean up and Auto share one run', function()
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 6}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetFreeSlots(2)
    D.SetAuto(true)
    local run = D.run
    D.CleanUp()
    eq(D.run, run, 'same run'); eq(run.mode, 'manual')
    eq(#server, 1)
end)

test('adding: link, id, duplicates select, bad input', function()
    reset({})
    local okAdd, id, existed = D.AddRule('|cffffffff|Hitem:2589::::::::1:::::|h[Linen Cloth]|h|r')
    ok(okAdd and id == 2589 and not existed, 'link')
    okAdd, id, existed = D.AddRule('2589')
    ok(okAdd and existed, 'duplicate'); eq(#D.Rules(), 1); eq(D.selected, 2589)
    eq((D.AddRule('abc')), false); eq((D.AddRule('999999')), false, 'unknown id')
    eq(D.SetKeep(2589, '-1'), false); eq(D.SetKeep(2589, '2.5'), false); eq(D.SetKeep(2589, 'x'), false)
    eq(D.SetKeep(2589, '20'), true); eq(D.Rules()[1].keep, 20)
    eq(D.SetKeep(2589, ''), true); eq(D.Rules()[1].keep, 0)
    eq(D.SetFreeSlots('0'), false); eq(D.SetFreeSlots('3'), true); eq(D.FreeSlots(), 3)
    D.RemoveRule(2589); eq(#D.Rules(), 0)
end)

test('saved data: rules, order, target and Auto only; no run state', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589, 2); D.SetOrder('vendor'); D.SetAuto(true)
    local db = saved.destroyer
    local keys = {}
    for k in pairs(db) do keys[#keys + 1] = k end
    table.sort(keys)
    eq(table.concat(keys, ','), 'autoSell,bagCounter,chars,freeSlots,history,includeTrash,maxValue,maxValueOn,order,promptSlots,protected,report,rules,specialBag,trashOffer')
    eq(db.chars['Farmer-Forever'].auto, true)
    for _, r in ipairs(db.rules) do
        local rk = {}
        for k in pairs(r) do rk[#rk + 1] = k end
        table.sort(rk)
        eq(table.concat(rk, ','), 'id,keep')
    end
    -- broken saved data is cleaned once
    saved = {destroyer = {rules = {{id = 2589, keep = -3}, {id = 2589}, {id = 'x'}, {id = 765, keep = 2}}, order = 'bogus', freeSlots = 0}}
    D._db = nil
    local m = D.ModuleDB()
    eq(#m.rules, 2); eq(m.rules[1].keep, 0); eq(m.order, 'manual'); eq(m.freeSlots, 1)
end)

test('Baganator marks: next red, same item orange, respect Keep, refresh on change only', function()
    local refreshes, widget = 0, nil
    Baganator = {API = {RegisterCornerWidget = function(label, id, update, create) widget = {id = id, update = update, create = create} end,
        RequestItemButtonsRefresh = function() refreshes = refreshes + 1 end},
        Constants = {RefreshReason = {ItemWidgets = 'w'}}}
    eq(D.Baganator.registered, nil, 'not loaded before')
    ok(D.Baganator.Register(), 'late registration')
    eq(widget.id, 'ngc_destroyer')
    reset(full({{id = 2589, n = 20}, {id = 2589, n = 5}, {id = 2589, n = 12}, {id = 4306, n = 3}}))
    rule(2589, 20)
    eq(next(D.Marks()), nil, 'no marks while Auto is off and no run')
    D.SetAuto(true)
    local marks = D.Marks()
    eq(marks['0:2'].mark, 'next'); eq(marks['0:3'].mark, 'same'); eq(marks['0:1'], nil, 'Keep protects the 20')
    local function det(bag, slot, id) return {itemID = id, itemLocation = {bagID = bag, slotIndex = slot}} end
    eq(D.Baganator.MarkFor(det(0, 2, 2589)), 'next')
    eq(D.Baganator.MarkFor(det(0, 2, 4306)), nil, 'item id must match')
    local holder = widget.create(CreateFrame('Button'))
    widget.update(holder, det(0, 3, 2589)); eq(holder.shown, true)
    widget.update(holder, det(0, 4, 4306)); eq(holder.shown, false)
    local n = refreshes
    D.Evaluate('bags'); D.Evaluate('bags')
    eq(refreshes, n, 'same marks: no refresh')
    D.SetKeep(2589, 0)
    ok(refreshes > n, 'marks changed: refresh')
    Baganator = nil
end)

test('works without Baganator', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589)
    D.CleanUp(); confirm()
    eq(deletedIDs(), '2589x5')
end)

test('page builds and paints with the fallback widgets', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589); rule(4306)
    local page = CreateFrame('Frame')
    registered.Build(page, NgcFarmAPI)
    registered.OnShow(page)
    ok(page.list and page.clean and page.stop and page.auto and page.slots and page.report, 'controls')
    eq(page.report.checked, true, 'report on')
    page.report:SetChecked(false); page.report.scripts.OnClick(page.report)
    eq(D.ReportOn(), false); D.SetReport(true)
    ok(page.free.text:find('Free slots'), 'free line: ' .. tostring(page.free.text))
    ok(page.status.text:find('Below target'), 'status: ' .. tostring(page.status.text))
    eq(page.list.rows[1].name.text, '|cffffffff|Hitem:2589|hLinen Cloth|h|r')
    eq(page.list.rows[1].count.text, '5')
    -- Clean up button (a click), then the status line and the last run
    page.clean.scripts.OnClick()
    confirm()
    ok(page.status.text:find('Target reached'), 'status after: ' .. tostring(page.status.text))
    ok(page.last.text:find('1 stack, 5 items'), page.last.text)
    -- add through the box: duplicate selects
    page.addBox:SetText('2589'); page.addBox.scripts.OnEnterPressed(page.addBox)
    ok(page.addMsg.text:find('already listed'), page.addMsg.text)
    -- drop an item from the bags on the slot
    cursor = {bag = 0, slot = 2, id = 4306}
    D.RemoveRule(4306)
    page.drop.scripts.OnReceiveDrag()
    eq(cursor, nil); ok(D.FindRule(4306), 'added by drop')
    -- Keep box rejects a bad value
    local row = page.list.rows[1]
    row.keep:SetText('-'); row.keep.scripts.OnEnterPressed(row.keep)
    eq(row.keep.text, tostring(row.rule.keep))
    eq(D.CursorBusy(), false)
end)

test('unreadable bag data: no action', function()
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589)
    issecretvalue = function(v) return v == 5 end
    eq(D.CleanUp(), false)
    eq(#server, 0)
    issecretvalue = nil
end)


test('Auto with only a locked stack: waits, then deletes when the lock clears', function()
    reset(full({{id = 2589, n = 5, locked = true}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetAuto(true)
    ok(D.run, 'run waits'); eq(D.status, 'locked')
    step(); eq(#server, 0)
    bags[0].items[1].locked = false
    D.Evaluate('lock')
    eq(D.status, 'waiting')
    step(); confirm()
    eq(deletedIDs(), '2589x5')
end)

test('Auto held after Stop: a rule change does not break the status', function()
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 6}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetAuto(true)
    D.Stop()
    eq(D.status, 'stopped')
    fire('BAG_UPDATE_DELAYED')
    eq(D.run, nil, 'held with the same bags')
    D.SetKeep(2589, 1)
    ok(type(D.status) == 'string' and D.StatusText(), 'status set')
end)

test('Report deleted items: one local line per confirmed stack, with the coloured link and count', function()
    reset(full({{id = 2589, n = 20}, {id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589)
    eq(D.ReportOn(), true, 'on by default')
    local before = #chat
    D.CleanUp()
    eq(#chat, before, 'nothing before the bags confirm')
    confirm()
    eq(#chat, before + 1)
    eq(chat[#chat], '|cffd9a06b[NgcFarm Destroyer]|r Deleted: |cffffffff|Hitem:2589|h[Linen Cloth]|h|r \195\1515')
    fire('BAG_UPDATE_DELAYED'); fire('BAG_UPDATE_DELAYED'); D.Evaluate('bags')
    eq(#chat, before + 1, 'no duplicates on later bag updates')
    -- Auto reports too
    bags[0].items[2] = {id = 2589, n = 7}
    D.SetAuto(true); advance(.31); click(); confirm()
    eq(chat[#chat], '|cffd9a06b[NgcFarm Destroyer]|r Deleted: |cffffffff|Hitem:2589|h[Linen Cloth]|h|r \195\1517')
    -- off: silent, deleting unchanged
    D.SetReport(false)
    eq(saved.destroyer.report, false, 'saved')
    bags[0].items[2] = {id = 2589, n = 4}
    fire("BAG_UPDATE_DELAYED")
    local n = #chat                                 -- (1.3.0: Auto's "Click Delete next" line is not a report)
    advance(.31); click(); confirm()
    eq(deletedIDs(), '2589x5,2589x7,2589x4', 'still deletes')
    eq(#chat, n, 'no report when off')
    -- a refused delete is never reported
    D.SetReport(true); D.SetAuto(false)
    reset(full({{id = 2589, n = 5}, {id = 4306, n = 3}}))
    rule(2589)
    n = #chat
    D.CleanUp(); confirm(true); advance(1.1); D.Evaluate('bags')
    eq(#chat, n, 'refused: no report')
end)

test('Report: a link that already has its colour is used as it is', function()
    eq(D.ItemLink(4306, '|cff1eff00|Hitem:4306::|h[Silk Cloth]|h|r'), '|cff1eff00|Hitem:4306::|h[Silk Cloth]|h|r')
    eq(D.ItemLink(4306, '|Hitem:4306|h[Silk Cloth]|h'), '|cffffffff|Hitem:4306|h[Silk Cloth]|h|r')
    eq(D.ItemLink(1, nil), 'item:1')
end)

test('no price first: several unpriced items keep their manual order; vendor 0 is no price', function()
    reset({})
    for _, id in ipairs({4306, 1205, 3371, 765}) do rule(id) end
    vendor[3371] = 0
    D.SetOrder('vendor')                              -- 1205 has 25, 4306 37, 765 10; 3371 = 0 -> no price
    local order = {}
    for _, e in ipairs(D.OrderedRules()) do order[#order + 1] = e.rule.id .. '=' .. tostring(e.price) end
    eq(table.concat(order, ','), '3371=nil,765=10,1205=25,4306=37')
    ah[1205] = nil
    D.SetOrder('ah')
    order = {}
    for _, e in ipairs(D.OrderedRules()) do order[#order + 1] = e.rule.id end
    eq(table.concat(order, ','), '1205,3371,765,4306', 'unpriced in manual order, then cheapest')
    eq(D.UI.ShortMoney(nil), '|cff8f8f94—|r', 'no price shown as a dash')
    vendor[3371] = 1
end)

test('list order = deleting order: next item marked, items Keep blocks dimmed, Baganator marks follow', function()
    reset(full({{id = 3371, n = 1}, {id = 2589, n = 10}, {id = 4306, n = 2}}))
    rule(4306); rule(3371, 1); rule(2589)
    D.SetOrder('ah')                                  -- 3371 first (no price) but Keep 1 blocks it
    D.SetAuto(true)
    local plan = D.plan
    eq(plan.rule.id, 2589, 'next after the blocked unpriced item')
    eq(plan.eligible[3371], 0)
    local marks = D.Marks()
    eq(marks['0:2'].mark, 'next')
    local page = CreateFrame('Frame')
    registered.Build(page, NgcFarmAPI)
    D.UI.Paint()
    eq(page.list.rows[1].rule.id, 3371); eq(page.list.rows[2].rule.id, 2589)
    eq(page.list.rows[2].nextBar.shown, true); eq(page.list.rows[1].nextBar.shown, false)
    D.SetAuto(false)
end)

test('Clean bags now: works with the target reached, deletes every qualifying stack, Keep holds', function()
    reset({[0] = {slots = 8, items = {{id = 2589, n = 20}, {id = 2589, n = 5}, {id = 2589, n = 12}, {id = 4306, n = 3}, {id = 765, n = 4}}}})
    rule(2589, 20); rule(765); rule(118)
    D.SetFreeSlots(1)                                 -- 3 free already: Clean up does nothing
    eq(D.CleanUp(), false); eq(D.status, 'target')
    local autoBefore, slotsBefore = D.AutoOn(), D.FreeSlots()
    eq(D.CleanAll(), true)
    eq(D.run.mode, 'all')
    confirm(); eq(D.status, 'waiting', 'waits for input, not done at the target')
    for _ = 1, 4 do step(); confirm() end
    eq(deletedIDs(), '2589x5,2589x12,765x4')
    eq(D.run, nil); eq(D.status, 'done')
    local left = 0
    for _, it in pairs(bags[0].items) do if it.id == 2589 then left = left + it.n end end
    eq(left, 20, 'Keep kept')
    ok(bags[0].items[4] and bags[0].items[4].id == 4306, 'unlisted silk untouched')
    eq(D.AutoOn(), autoBefore); eq(D.FreeSlots(), slotsBefore, 'settings unchanged')
    eq(D.last.mode, 'all'); eq(D.last.stacks, 3); eq(D.last.items, 21)
end)

test('Clean bags now: Keep = 0 takes all stacks, reports each, Stop cancels', function()
    reset({[0] = {slots = 8, items = {{id = 2589, n = 20}, {id = 2589, n = 5}, {id = 2589, n = 12}}}})
    rule(2589)
    local n = #chat
    D.CleanAll(); confirm()
    step(); confirm()
    eq(#chat, n + 2, 'confirmed deletes reported')
    eq(chat[#chat], '|cffd9a06b[NgcFarm Destroyer]|r Deleted: |cffffffff|Hitem:2589|h[Linen Cloth]|h|r \195\15112')
    D.Stop()
    step(); click()
    eq(deletedIDs(), '2589x5,2589x12', 'nothing after Stop')
    eq(D.status, 'stopped')
    D.CleanAll(); confirm()
    eq(deletedIDs(), '2589x5,2589x12,2589x20', 'Keep 0: all stacks')
    eq(D.status, 'done')
end)

test('Clean bags now: nothing qualifies -> reason, no run; Clean up and Auto still stop at the target', function()
    reset({[0] = {slots = 4, items = {{id = 2589, n = 5}}}})
    rule(2589, 5)
    eq(D.CleanAll(), false); eq(D.status, 'keep'); eq(D.run, nil)
    -- Auto running: Clean bags now takes over the same run, and Auto later stops at the target again
    reset(full({{id = 2589, n = 5}, {id = 2589, n = 6}, {id = 2589, n = 7}, {id = 4306, n = 3}}))
    rule(2589)
    D.SetAuto(true)
    local run = D.run
    D.CleanAll()
    eq(D.run, run, 'one run, not two'); eq(run.mode, 'all')
    confirm(); step(); confirm(); step(); confirm()
    eq(deletedIDs(), '2589x5,2589x6,2589x7'); eq(D.status, 'done')
    bags[0].items[1] = {id = 2589, n = 1}; bags[0].items[2] = {id = 2589, n = 2}; bags[0].items[3] = {id = 2589, n = 3}
    bags[0].items[5] = nil
    bags[0].items[4] = {id = 4306, n = 3}
    fire('BAG_UPDATE_DELAYED')
    ok(D.run and D.run.mode == 'auto', 'auto run')
    step(); confirm()
    eq(D.status, 'target', 'Auto stops at the target'); eq(deletedIDs(), '2589x5,2589x6,2589x7,2589x1')
    D.SetAuto(false)
end)

---------------------------------------------------------------------------------------------
-- 1.4.0 trash offer
---------------------------------------------------------------------------------------------
local function offerFrame() return _G.NgcDestroyerTrashOffer end
local function offerShown() local f = offerFrame(); return f ~= nil and f.shown == true end
local function offerAt() local o = D.trash.offer; return o and (o.bag .. ':' .. o.slot .. '=' .. o.id .. 'x' .. o.count) or 'none' end
local function deleteClick() advance(.31); return offerFrame().delete.scripts.OnClick() end

test('trash: the option is on by default; a saved false stays false', function()
    reset()
    eq(D.TrashOn(), true, 'default on'); eq(saved.destroyer.trashOffer, true, 'written as true')
    D.SetTrashOffer(false)
    eq(saved.destroyer.trashOffer, false)
    -- the next login (a fresh table from the saved variables): false stays false, nil becomes true
    D._db = {trashOffer = false}; saved = {}
    NgcFarmAPI.DB = function() return D._db end
    local m = {trashOffer = false}
    saved.destroyer = m
    NgcFarmAPI.DB = function(id) saved[id] = saved[id] or {}; return saved[id] end
    eq(D.ModuleDB().trashOffer, false, 'saved false kept')
    saved.destroyer = {rules = {}}
    eq(D.ModuleDB().trashOffer, true, 'missing value -> true')
end)

test('trash: full bags offer the gray stack with the lowest unit x count, nothing deleted by itself', function()
    -- Torn Pelt 5c x10 = 50c, Cracked Fang 30c x1 = 30c, Broken Tooth 2c x20 = 40c: the Fang (lowest total, not unit)
    reset(full({{id = 9001, n = 10}, {id = 9002, n = 1}, {id = 9003, n = 20}, {id = 2589, n = 1}}))
    eq(offerAt(), '0:2=9002x1')
    ok(offerShown(), 'window shown')
    ok(offerFrame().name.text:find('Cracked Fang', 1, true) and offerFrame().name.text:find('\195\1511', 1, true), offerFrame().name.text)
    ok(offerFrame().value.text:find('30c', 1, true), offerFrame().value.text)
    eq(offerFrame().icon.texture, 'icon9002')
    fire('BAG_UPDATE_DELAYED'); fire('ITEM_LOCK_CHANGED'); D.Evaluate('bags')
    eq(deletedIDs(), '', 'nothing without a click'); eq(#server, 0)
end)

test('trash: not full, no gray items, white items: no offer', function()
    reset({[0] = {slots = 4, items = {{id = 9002, n = 1}, {id = 2589, n = 1}}}})
    eq(offerAt(), 'none'); ok(not offerShown())
    reset(full({{id = 2589, n = 1}, {id = 4306, n = 1}, {id = 118, n = 3}}))
    eq(offerAt(), 'none', 'never a better item'); ok(not offerShown())
    eq(select(2, D.OfferTrash()), 'No listed or gray item can be deleted.')
end)

test('trash: free slots of a special bag do not hide full ordinary bags; its stacks are not offered', function()
    reset({[0] = {slots = 2, items = {{id = 9001, n = 3}, {id = 2589, n = 1}}},
        [1] = {slots = 4, family = 0x20, items = {{id = 9003, n = 1}}}})
    eq(D.trash.plan.low, true, 'ordinary bags full')
    eq(offerAt(), '0:1=9001x3', 'the gray stack in the herb bag (2c) frees no ordinary slot')
end)

test('trash: an unloaded price is not 0; the offer comes when the info arrives', function()
    reset(full({{id = 9001, n = 10}, {id = 9004, n = 1}}))
    eq(offerAt(), '0:2=9004x1', 'Dull Shard (1c) loaded: cheapest'); D.CancelTrash()
    unloaded[9004] = true
    reset(full({{id = 9001, n = 10}, {id = 9004, n = 1}}))
    unloaded[9004] = true; D.Evaluate('bags')
    eq(offerAt(), '0:1=9001x10', 'unloaded Dull Shard skipped, not taken as 0')
    reset(full({{id = 9004, n = 1}, {id = 2589, n = 1}}))
    unloaded[9004] = true; D.trash.full = false; D.Evaluate('bags')
    eq(offerAt(), 'none'); eq(D.trash.plan.reason, 'loading')
    unloaded[9004] = nil; fire('GET_ITEM_INFO_RECEIVED', 9004)
    eq(offerAt(), '0:1=9004x1', 'offered once loaded')
end)

test('trash: locked stacks and stacks protected by Keep are skipped', function()
    reset(full({{id = 9002, n = 1}, {id = 9003, n = 5, locked = true}, {id = 9001, n = 10}}))
    eq(offerAt(), '0:1=9002x1', 'locked Broken Tooth (10c) skipped')
    rule(9002, 1)                                  -- Keep 1: the only Fang stays
    eq(offerAt(), '0:3=9001x10', 'Keep protects the Fang')
    D.SetKeep(9002, 0)
    eq(offerAt(), '0:1=9002x1')
end)

test('trash: Delete deletes the whole offered stack after the bags confirm; window closes', function()
    reset(full({{id = 9001, n = 10}, {id = 9003, n = 20}, {id = 2589, n = 1}}))
    eq(offerAt(), '0:2=9003x20')
    eq(deleteClick(), 'deleted')
    eq(#server, 1); eq(server[1].id, 9003)
    ok(offerShown(), 'stays until the bags answer'); eq(offerFrame().note.text, 'Deleting...')
    eq(deleteClick(), 'busy', 'a second click deletes nothing')
    confirm()
    eq(deletedIDs(), '9003x20')
    ok(not offerShown(), 'closed: bags not full any more'); eq(D.trash.offer, nil)
    ok(chat[#chat]:find('Deleted: .*Broken Tooth.*\195\15120'), chat[#chat])
end)

test('trash: state changed before Delete -> offer refreshed, nothing else deleted', function()
    reset(full({{id = 9001, n = 10}, {id = 9002, n = 1}, {id = 2589, n = 1}}))
    eq(offerAt(), '0:2=9002x1')
    -- bags sorted: the Fang moved to slot 3 (no event yet)
    bags[0].items[2], bags[0].items[3] = bags[0].items[3], bags[0].items[2]
    eq(deleteClick(), 'changed'); eq(#server, 0)
    eq(offerAt(), '0:3=9002x1'); eq(offerFrame().note.text, 'Your bags changed: offer updated.')
    -- the stack grew (and is no longer the cheapest)
    bags[0].items[3].n = 11
    eq(deleteClick(), 'changed'); eq(#server, 0)
    eq(offerAt(), '0:1=9001x10')
    -- a slot got free: bags not full -> the offer closes, nothing deleted
    bags[0].items[2] = nil
    eq(deleteClick(), 'changed'); eq(#server, 0); eq(deletedIDs(), '')
    ok(not offerShown(), 'closed')
end)

test('trash: Cancel holds offers until the bags fill up again or Offer now', function()
    reset(full({{id = 9001, n = 10}, {id = 2589, n = 1}}))
    local f = offerFrame()
    f.cancel.scripts.OnClick()
    ok(not offerShown()); eq(D.trash.suppressed, true)
    fire('BAG_UPDATE_DELAYED'); bags[0].items[1].n = 11; fire('BAG_UPDATE_DELAYED')
    ok(not offerShown(), 'no new window after events')
    eq(D.OfferTrash(), true, 'Offer now lifts Cancel'); ok(offerShown())
    f.cancel.scripts.OnClick()
    bags[0].items[2] = nil; fire('BAG_UPDATE_DELAYED')            -- a free slot
    eq(D.trash.suppressed, false)
    bags[0].items[2] = {id = 2589, n = 1}; fire('BAG_UPDATE_DELAYED') -- full again
    ok(offerShown(), 'offered again on the next fill-up')
    eq(offerFrame(), f, 'one window, reused')
    local n = 0
    for _, fr in ipairs(frames) do if fr == f then n = n + 1 end end
    eq(n, 1)
end)

test('trash: turning the option off closes the window and stops offers', function()
    reset(full({{id = 9001, n = 10}, {id = 2589, n = 1}}))
    ok(offerShown())
    D.SetTrashOffer(false)
    ok(not offerShown(), 'closed'); eq(D.trash.offer, nil)
    fire('BAG_UPDATE_DELAYED')
    ok(not offerShown(), 'no offer while off')
    eq(D.OfferTrash(), false)
    eq(offerFrame().delete.scripts.OnClick(), 'none'); eq(#server, 0)
    D.SetTrashOffer(true)
    ok(offerShown(), 'on again: offered (bags still full)')
end)

test('trash: cursor busy, delete refused, blocked by the game', function()
    reset(full({{id = 9001, n = 10}, {id = 2589, n = 1}}))
    others = 'money'
    eq(deleteClick(), 'cursor'); eq(offerFrame().note.text, 'Empty your cursor first.'); others = nil
    deleteBlocked = true
    eq(deleteClick(), 'failed'); eq(cursor, nil, 'stack back'); eq(bags[0].items[1].locked, false)
    deleteHook = function() fire('ADDON_ACTION_FORBIDDEN', 'NgcFarm_Destroyer', 'DeleteCursorItem()') end
    eq(deleteClick(), 'blocked'); eq(cursor, nil)
    ok(not offerShown(), 'closed after a block'); eq(D.trash.suppressed, true, 'not retried')
    deleteHook, deleteBlocked = nil, false
    fire('BAG_UPDATE_DELAYED'); ok(not offerShown())
    eq(deletedIDs(), '')
end)

test('trash: no answer from the bags -> failed, offer stays, no second delete by itself', function()
    reset(full({{id = 9001, n = 10}, {id = 2589, n = 1}}))
    eq(deleteClick(), 'deleted')
    confirm(true)                                  -- the server refuses: the stack stays
    advance(D.CONFIRM_TIMEOUT + .2); D.Evaluate('trash')
    eq(D.pending, nil); eq(offerAt(), '0:1=9001x10'); eq(offerFrame().note.text, 'The game did not delete it.')
    eq(#server, 0); eq(deletedIDs(), '')
end)

test('trash: page toggle and Offer now; /ngcd trash', function()
    reset(full({{id = 9001, n = 10}, {id = 2589, n = 1}}))
    local page = CreateFrame('Frame')
    registered.Build(page, NgcFarmAPI)
    eq(page.trash.checked, true)
    page.trash:SetChecked(false); page.trash.scripts.OnClick(page.trash)
    eq(saved.destroyer.trashOffer, false); ok(not offerShown())
    page.trash:SetChecked(true); page.trash.scripts.OnClick(page.trash)
    ok(offerShown()); D.CancelTrash()
    page.trashNow.scripts.OnClick(); ok(offerShown(), 'Offer now'); D.CancelTrash()
    SlashCmdList.NGCDESTROYER('trash'); ok(offerShown(), '/ngcd trash')
    D.CancelTrash()
    bags[0].items[2] = nil; fire('BAG_UPDATE_DELAYED')
    ok(not offerShown(), 'above the threshold: no automatic offer')
    SlashCmdList.NGCDESTROYER(' TRASH ')
    ok(offerShown(), '1.5.0: a manual clean-up works at any number of free slots')
end)

test('trash and a Clean up run share the delete guard', function()
    reset(full({{id = 9001, n = 10}, {id = 2589, n = 5}, {id = 4306, n = 1}}))
    rule(2589)
    D.CleanUp()                                    -- deletes Linen (pending)
    eq(#server, 1)
    eq(deleteClick(), 'busy', 'waits for the pending delete'); eq(#server, 1)
    confirm()
    ok(not offerShown(), 'a free slot now')
end)


---------------------------------------------------------------------------------------------
-- 1.4.0 Include all gray items + protected item ids: one qualification for every path
---------------------------------------------------------------------------------------------
local function planNext() local pl = D.plan; return pl and pl.next and (pl.next.id .. 'x' .. pl.next.count) or 'none' end

test('gray: option on by default, saved false kept, never written into the list', function()
    reset()
    eq(D.TrashIncluded(), true); eq(saved.destroyer.includeTrash, true)
    saved.destroyer = {includeTrash = false}
    eq(D.ModuleDB().includeTrash, false, 'saved false kept')
    saved.destroyer = {}
    eq(D.ModuleDB().includeTrash, true)
    -- gray outside the list: Clean up deletes it, the list stays empty
    reset(full({{id = 9001, n = 3}, {id = 2589, n = 2}, {id = 4306, n = 1}}))
    eq(planNext(), '9001x3', 'gray outside the list qualifies')
    D.CleanUp(); confirm()
    eq(deletedIDs(), '9001x3'); eq(#D.Rules(), 0, 'nothing added to the list'); eq(#saved.destroyer.rules, 0)
end)

test('gray: listed-only item, gray on the list counted once with its Keep', function()
    -- a white listed item qualifies whatever the gray option says
    reset(full({{id = 2589, n = 2}, {id = 4306, n = 1}}))
    eq(planNext(), 'none')
    rule(2589)
    eq(planNext(), '2589x2', 'listed item')
    D.SetIncludeTrash(false); eq(planNext(), '2589x2', 'listed item with the option off')
    D.SetIncludeTrash(true)
    -- gray and listed: once (its rule, its Keep)
    reset(full({{id = 9001, n = 3}, {id = 9001, n = 4}, {id = 2589, n = 1}}))
    rule(9001)
    local seen = 0
    for _, e in ipairs((D.CandidateOrder(D.plan.scan))) do if e.rule.id == 9001 then seen = seen + 1 end end
    eq(seen, 1, 'one entry'); eq(D.plan.eligible[9001], 2); eq(D.plan.candidates, 2)
    D.SetKeep(9001, 4)
    eq(planNext(), '9001x3', 'Keep 4 of 7: only the 3-stack'); eq(D.plan.eligible[9001], 1)
    D.SetKeep(9001, 7)
    eq(planNext(), 'none', 'the rule Keep holds although it is gray'); eq(D.plan.reason, 'keep')
    eq(offerAt(), 'none', 'offer too')
end)

test('gray: order - listed items first in manual order, then grays cheapest first', function()
    reset(full({{id = 9002, n = 1}, {id = 9003, n = 9}, {id = 2589, n = 1}, {id = 4306, n = 1}}))
    rule(2589)
    local ids = {}
    for _, e in ipairs((D.CandidateOrder(D.plan.scan, 'manual'))) do ids[#ids + 1] = e.rule.id end
    eq(table.concat(ids, ','), '2589,9003,9002')
    D.CleanAll(); confirm(); advance(.31); D.DeleteNext(); confirm(); advance(.31); D.DeleteNext(); confirm()
    eq(deletedIDs(), '2589x1,9003x9,9002x1'); eq(D.status, 'done')
    ok(bags[0].items[4] and bags[0].items[4].id == 4306, 'the white unlisted Silk stays')
end)

test('gray: option off - only the list; Clean up, Auto and the offer ignore grays', function()
    reset(full({{id = 9001, n = 3}, {id = 2589, n = 2}}))
    D.SetIncludeTrash(false)
    eq(saved.destroyer.includeTrash, false)
    eq(planNext(), 'none'); eq(D.CleanUp(), false); eq(#server, 0)
    eq(offerAt(), 'none', 'no offer without listed items')
    D.SetAuto(true); fire('BAG_UPDATE_DELAYED'); eq(D.run, nil, 'Auto does not start for grays'); D.SetAuto(false)
    rule(2589)
    eq(offerAt(), '0:2=2589x2', 'offer: listed Linen (13c x2) only, gray Torn Pelt (15c) ignored')
    D.SetIncludeTrash(true)
    eq(offerAt(), '0:1=9001x3', 'on: gray Torn Pelt 15c is cheaper than Linen 26c')
end)

test('gray: unknown item data is never gray', function()
    reset(full({{id = 9001, n = 3}, {id = 2589, n = 2}}))
    unloaded[9001] = true; D.Evaluate('bags')
    eq(planNext(), 'none', 'unloaded gray: not a candidate'); eq(D.plan.unknown, 1)
    unloaded[9001] = nil; fire('GET_ITEM_INFO_RECEIVED', 9001)
    eq(planNext(), '9001x3', 'qualifies once loaded')
end)

test('protected: never deleted or offered, wins over the list and over gray', function()
    reset(full({{id = 9001, n = 3}, {id = 9002, n = 1}, {id = 2589, n = 2}}))
    rule(9001)
    local okP = D.Protect(9001)
    eq(okP, true); eq(D.FindRule(9001), nil, 'its rule is removed')
    eq(D.IsProtected(9001), true); eq(saved.destroyer.protected[1], 9001)
    local okA, why = D.AddRule(9001)
    eq(okA, false); ok(why:find('protected'), why)
    eq(planNext(), '9002x1', 'protected gray skipped')
    D.Protect(9002); D.Protect(2589)
    eq(planNext(), 'none'); eq(D.CleanAll(), false)
    eq(offerAt(), 'none', 'nothing offered'); eq(#server, 0)
    D.Unprotect(9002)
    eq(planNext(), '9002x1'); eq(offerAt(), '0:2=9002x1')
    -- protected between the plan and the click: nothing deleted
    D.CleanUp(); confirm(true); advance(D.CONFIRM_TIMEOUT + 1)
    D.run = nil; D.pending = nil
    bags[0].items[2].locked = false
    D.Start('manual'); D.plan = D.Plan()
    D.Protect(9002)
    advance(.31); D.DeleteNext()
    eq(#server, 0, 'refused after the re-check'); eq(deletedIDs(), '')
end)

test('protected: page Protect button, protected row, X removes the protection', function()
    reset(full({{id = 9001, n = 3}, {id = 2589, n = 2}}))
    rule(2589)
    local page = CreateFrame('Frame')
    registered.Build(page, NgcFarmAPI)
    eq(page.gray.checked, true)
    page.addBox:SetText('9001'); page.protectButton.scripts.OnClick()
    eq(D.IsProtected(9001), true); ok(page.addMsg.text:find('protected'), page.addMsg.text)
    page.tabs.protected.scripts.OnClick()
    local row = page.view.rows[1]
    eq(row.data.id, 9001); eq(page.list.shown, false); eq(page.view.shown, true)
    row.action.scripts.OnClick()
    eq(D.IsProtected(9001), false)
    page.tabs.rules.scripts.OnClick()
    -- cursor: protect the held item
    cursor = {bag = 0, slot = 2, id = 2589}
    page.protectButton.scripts.OnClick()
    eq(cursor, nil); eq(D.IsProtected(2589), true); eq(D.FindRule(2589), nil)
    page.gray:SetChecked(false); page.gray.scripts.OnClick(page.gray)
    eq(D.TrashIncluded(), false)
    page.gray:SetChecked(true); page.gray.scripts.OnClick(page.gray)
end)

---------------------------------------------------------------------------------------------
-- 1.5.0: Never destroy, Next, Candidates, Maximum stack value, threshold, Keep, selling, history
---------------------------------------------------------------------------------------------
local function chatHas(pat) for i = #chat, math.max(1, #chat - 5), -1 do if chat[i]:find(pat) then return true end end return false end
local function candidates()
    local t = {}
    for _, e in ipairs(D.trash.plan.list) do t[#t + 1] = e.id .. 'x' .. e.count .. '=' .. (e.total or 'nil') .. ':' .. D.UI.Reason(e) end
    return table.concat(t, ',')
end
local function openVendor() vendorOpen = true; MerchantFrame.shown = true; fire('MERCHANT_SHOW') end
local function closeVendor() vendorOpen = false; MerchantFrame.shown = false; fire('MERCHANT_CLOSED') end
local function sellRound() runTimers(.3); confirmSales(); fire('BAG_UPDATE_DELAYED'); runTimers(.3) end

test('1.5 settings: defaults off/0, saved values kept, money input', function()
    reset()
    local m = saved.destroyer
    eq(m.maxValueOn, false); eq(m.maxValue, 10000); eq(m.promptSlots, 0); eq(m.autoSell, false)
    eq(#m.history.destroyed, 0); eq(#m.history.sold, 0)
    saved.destroyer = {maxValueOn = true, maxValue = 0, promptSlots = 3, autoSell = true, trashOffer = false, includeTrash = false}
    local n = D.ModuleDB()
    eq(n.maxValueOn, true); eq(n.maxValue, 0, '0 is a real limit'); eq(n.promptSlots, 3); eq(n.autoSell, true)
    eq(n.trashOffer, false); eq(n.includeTrash, false)
    eq(D.ParseMoney('1g 50s'), 15000); eq(D.ParseMoney('75s'), 7500); eq(D.ParseMoney('1.5'), 15000); eq(D.ParseMoney('20c'), 20)
    eq(D.ParseMoney('1g20s5c'), 12005); eq(D.ParseMoney('abc'), nil); eq(D.UI.MoneyInput(15020), '1g 50s 20c'); eq(D.UI.MoneyInput(0), '0c')
end)

test('Never destroy wins over the list and gray everywhere: plan, offer, candidates', function()
    reset(full({{id = 9001, n = 3}, {id = 2589, n = 2}, {id = 9003, n = 1}}))
    rule(2589)
    D.Protect(9003)
    eq(D.FindRule(9003), nil)
    ok(not candidates():find('9003'), candidates())
    D.Protect(2589)
    eq(D.FindRule(2589), nil, 'protecting a listed item removes its rule')
    eq(candidates(), '9001x3=15:Trash')
    eq(planNext(), '9001x3')
    D.Protect(9001)
    eq(candidates(), ''); eq(planNext(), 'none'); eq(offerAt(), 'none')
end)

test('Candidates: cheapest whole stack first, reasons, an item that is both counted once, refresh', function()
    reset(full({{id = 9001, n = 10}, {id = 9002, n = 1}, {id = 2589, n = 1}, {id = 4306, n = 1}}))
    rule(9002); rule(2589)
    -- Linen 13c (list), Fang 30c (list+gray), Torn Pelt 50c (gray); Silk unlisted white: no
    eq(candidates(), '2589x1=13:Your list,9002x1=30:Your list, Trash,9001x10=50:Trash')
    local page = CreateFrame('Frame'); registered.Build(page, NgcFarmAPI)
    page.tabs.candidates.scripts.OnClick()
    eq(page.view.rows[1].data.id, 2589); eq(page.view.rows[2].cols[4].text, 'Your list, Trash')
    eq(page.view.rows[3].cols[3].text, '50|cffeda55fc|r')
    page.view.rows[1].scripts.OnClick()                 -- selecting deletes nothing
    eq(page.view.rows[1].sel.shown, true); eq(#server, 0); eq(cursor, nil)
    bags[0].items[1] = {id = 9001, n = 2}; fire('BAG_UPDATE_DELAYED')
    eq(page.view.rows[1].data.id, 9001, 'refreshed after the bags changed (10c now cheapest)')
    page.view.rows[1].action.scripts.OnClick()          -- Protect from the preview
    eq(D.IsProtected(9001), true); ok(not candidates():find('9001'))
    page.tabs.rules.scripts.OnClick()
end)

test('offer: Protect refreshes the offer; Next skips for this clean-up only, no loop', function()
    reset(full({{id = 9001, n = 10}, {id = 9002, n = 1}, {id = 9003, n = 4}, {id = 2589, n = 1}}))
    -- Broken Tooth 8c, Linen? (unlisted white: no), Fang 30c, Torn Pelt 50c
    eq(offerAt(), '0:3=9003x4')
    offerFrame().protect.scripts.OnClick()
    eq(D.IsProtected(9003), true); eq(offerAt(), '0:2=9002x1'); eq(offerFrame().note.text, 'Protected: offer updated.')
    offerFrame().next.scripts.OnClick()
    eq(offerAt(), '0:1=9001x10', 'Next: the following stack')
    eq(D.IsProtected(9002), false, 'Next saves nothing')
    local before = #chat
    offerFrame().next.scripts.OnClick()
    eq(offerAt(), 'none', 'all skipped: closed'); ok(not offerShown())
    ok(chatHas('no more stacks to offer'), chat[#chat]); eq(#chat, before + 1)
    fire('BAG_UPDATE_DELAYED'); fire('BAG_UPDATE_DELAYED')
    eq(offerAt(), 'none', 'no loop on events'); eq(#chat, before + 1)
    eq(#server, 0)
    eq(D.OfferTrash(), true, 'a manual clean-up forgets the skips'); eq(offerAt(), '0:2=9002x1')
end)

test('Maximum stack value: destroying only, 0 is a limit, an unknown price is not 0', function()
    reset(full({{id = 9001, n = 10}, {id = 9003, n = 4}, {id = 2589, n = 1}, {id = 6948, n = 1}}))
    rule(2589); rule(6948)                           -- Hearthstone: vendor price 0
    D.SetLimitOn(true); D.SetMaxValue(10)
    eq(candidates(), '6948x1=0:Your list,9003x4=8:Trash', 'Torn Pelt 50c and Linen 13c above 10c')
    eq(offerAt(), '0:4=6948x1')
    D.SetMaxValue(0)
    eq(candidates(), '6948x1=0:Your list', 'limit 0: only stacks worth nothing')
    -- unknown price: never taken as 0 while the limit is on
    D.SetMaxValue(10000); unloaded[2589] = true; D.Evaluate('bags')
    ok(not candidates():find('2589'), candidates())
    D.SetOrder('manual')
    eq(D.plan.next and D.plan.next.id ~= 2589, true, 'Clean up skips it too')
    unloaded[2589] = nil
    D.SetLimitOn(false); D.Evaluate('bags')
    ok(candidates():find('9001x10=50'), 'off: no limit')
end)

test('Maximum stack value: Clean up and the delete re-check respect it', function()
    reset(full({{id = 2589, n = 20}, {id = 2589, n = 1}, {id = 4306, n = 1}}))
    rule(2589)
    D.SetLimitOn(true); D.SetMaxValue(50)            -- 20 x 13c = 260c above, 1 x 13c below
    eq(planNext(), '2589x1')
    D.CleanUp(); confirm()
    eq(deletedIDs(), '2589x1')
    reset(full({{id = 2589, n = 20}, {id = 4306, n = 1}}))
    rule(2589); D.SetLimitOn(true); D.SetMaxValue(50)
    eq(planNext(), 'none'); eq(D.plan.reason, 'limit')
    eq(D.CleanUp(), false); eq(#server, 0)
end)

test('threshold: prompt at or below N free ordinary slots; Cancel waits for a rise above it', function()
    reset({[0] = {slots = 4, items = {{id = 9001, n = 3}, {id = 2589, n = 1}}},
        [1] = {slots = 6, family = 0x20, items = {}}})
    eq(offerAt(), 'none', 'default 0: 2 free slots, no prompt')
    D.SetPromptSlots(2)
    eq(offerAt(), '0:1=9001x3', '2 free <= 2 (the herb bag free slots do not count)')
    offerFrame().cancel.scripts.OnClick()
    bags[0].items[3] = {id = 2589, n = 1}; fire('BAG_UPDATE_DELAYED')       -- 1 free
    ok(not offerShown(), 'no prompt again after Cancel while still low')
    bags[0].items[3] = nil; bags[0].items[4] = nil; fire('BAG_UPDATE_DELAYED') -- wait: 2 free, still low
    ok(not offerShown())
    bags[0].items[2] = nil; fire('BAG_UPDATE_DELAYED')                          -- 3 free: above
    ok(not offerShown())
    bags[0].items[2] = {id = 2589, n = 1}; fire('BAG_UPDATE_DELAYED')           -- 2 free: down again
    ok(offerShown(), 'prompt again after rising above and dropping to it')
    -- the threshold is checked again on Delete
    bags[0].items[2] = nil
    eq(deleteClick(), 'changed'); eq(#server, 0)
    ok(not offerShown())
    eq(select(2, D.OfferTrash()), nil); ok(offerShown(), 'Offer now still works above the threshold')
    eq(deleteClick(), 'deleted'); confirm(); eq(deletedIDs(), '9001x3')
end)

test('Keep: only whole stacks that leave the minimum; also for a gray item on the list', function()
    reset(full({{id = 9002, n = 10}, {id = 9002, n = 5}, {id = 2589, n = 1}}))
    rule(9002, 8)                                    -- 15 in bags, keep 8: the 5-stack may go, the 10-stack not
    eq(candidates(), '9002x5=150:Your list, Trash')
    eq(planNext(), '9002x5')
    D.SetKeep(9002, 11)
    eq(candidates(), ''); eq(planNext(), 'none'); eq(D.plan.reason, 'keep')
end)

test('history: confirmed deletes only, once, value when known, 100 max, Clear', function()
    reset(full({{id = 9001, n = 3}, {id = 2589, n = 2}}))
    eq(deleteClick(), 'deleted')
    eq(#D.History('destroyed'), 0, 'not before the bags confirm')
    confirm(); fire('BAG_UPDATE_DELAYED'); fire('BAG_UPDATE_DELAYED')
    local h = D.History('destroyed')
    eq(#h, 1); eq(h[1].id, 9001); eq(h[1].count, 3); eq(h[1].value, 15); eq(h[1].name, 'Torn Pelt')
    -- a refused delete is not written
    reset(full({{id = 9001, n = 3}, {id = 2589, n = 2}}))
    eq(deleteClick(), 'deleted'); confirm(true); advance(4); D.Evaluate('x')
    eq(#D.History('destroyed'), 0)
    -- unknown value
    reset(full({{id = 9001, n = 3}, {id = 2589, n = 2}}))
    D.AddHistory('destroyed', 2589, 2)
    unloaded[2589] = true; D.AddHistory('destroyed', 2589, 1); unloaded[2589] = nil
    eq(D.History('destroyed')[1].value, nil); eq(D.History('destroyed')[2].value, 26)
    for i = 1, 120 do D.AddHistory('destroyed', 9001, i) end
    eq(#D.History('destroyed'), 100); eq(D.History('destroyed')[1].count, 120)
    local page = CreateFrame('Frame'); registered.Build(page, NgcFarmAPI)
    page.tabs.history.scripts.OnClick()
    ok(page.view.rows[1].cols[1].text:find('Torn Pelt %(9001%)'), page.view.rows[1].cols[1].text)
    eq(page.histNote.shown, true)
    page.histClear.scripts.OnClick()
    eq(#D.History('destroyed'), 0)
    page.tabs.rules.scripts.OnClick()
end)

test('auto-sell: off by default; never without a vendor window', function()
    reset(full({{id = 9001, n = 3}, {id = 2589, n = 2}}))
    C_Timer = fakeTimer
    openVendor(); sellRound()
    eq(#sales, 0); eq(D.sell, nil, 'off: nothing sold')
    closeVendor()
    D.SetAutoSell(true)
    eq(#used, 0)
    D.merchantOpen = true                            -- an event without the window: no UseContainerItem
    D.StartSelling(); runTimers(1)
    eq(#used, 0); eq(#sales, 0)
end)

test('auto-sell: list + gray, Never destroy and Keep (split), no value limit, summary, history', function()
    reset({[0] = {slots = 6, items = {{id = 9001, n = 3}, {id = 2589, n = 10}, {id = 9003, n = 1}, {id = 4306, n = 2}}}})
    rule(2589, 4)                                    -- 10 Linen, keep 4: sell 6 (split)
    D.Protect(9003)
    D.SetLimitOn(true); D.SetMaxValue(1)             -- the value limit does not apply to selling
    D.SetAutoSell(true)
    C_Timer = fakeTimer
    openVendor()
    for _ = 1, 8 do sellRound() end
    eq(D.Selling(), false)
    eq(bags[0].items[3] and bags[0].items[3].id, 9003, 'Never destroy item kept')
    eq(bags[0].items[4] and bags[0].items[4].id, 4306, 'unlisted white kept')
    local linen = 0
    for _, it in pairs(bags[0].items) do if it.id == 2589 then linen = linen + it.n end end
    eq(linen, 4, 'Keep 4 Linen')
    eq(bags[0].items[1], nil, 'gray sold')
    eq(coins, 3 * 5 + 6 * 13)
    ok(chatHas('sold 2 stacks %(9 items%) for 93c'), chat[#chat])
    local hs = D.History('sold')
    eq(#hs, 2); eq(#D.History('destroyed'), 0, 'sales apart from deletes')
    eq(#server, 0, 'nothing destroyed'); eq(#used, 0)
end)

test('auto-sell: refused items stay, no loop; vendor closed; cursor; no slot for a split', function()
    reset({[0] = {slots = 3, items = {{id = 9001, n = 3}, {id = 9002, n = 1}, {id = 2589, n = 1}}}})
    refuse[9001] = true
    D.SetAutoSell(true); C_Timer = fakeTimer
    openVendor()
    for _ = 1, 10 do sellRound(); runTimers(2.5) end
    eq(D.Selling(), false)
    eq(bags[0].items[1].id, 9001, 'refused: stays in the bags, not destroyed'); eq(#server, 0)
    eq(bags[0].items[2], nil, 'the Fang sold')
    ok(chatHas('Not sold: 1 the vendor did not take it'), chat[#chat])
    -- vendor closed while selling
    reset({[0] = {slots = 3, items = {{id = 9001, n = 3}, {id = 9002, n = 1}, {id = 2589, n = 1}}}})
    D.SetAutoSell(true); C_Timer = fakeTimer
    openVendor(); runTimers(.3)
    closeVendor(); confirmSales(); fire('BAG_UPDATE_DELAYED'); runTimers(3)
    eq(D.Selling(), false); ok(chatHas('The vendor closed'), chat[#chat])
    eq(#sales, 0); eq(#used, 0)
    -- cursor busy: nothing touched
    reset({[0] = {slots = 3, items = {{id = 9001, n = 3}, {id = 2589, n = 1}}}})
    D.SetAutoSell(true); C_Timer = fakeTimer
    others = 'money'
    openVendor(); runTimers(1)
    eq(#sales, 0); ok(chatHas('cursor'), chat[#chat]); others = nil
    closeVendor()
    -- Keep needs a split, bags full: skipped with a reason
    reset(full({{id = 2589, n = 10}, {id = 4306, n = 1}}))
    rule(2589, 4)
    D.SetAutoSell(true); C_Timer = fakeTimer
    openVendor(); sellRound(); sellRound()
    eq(bags[0].items[1].n, 10); ok(chatHas('Keep needs a split'), chat[#chat])
end)

test('selling and destroying never run together', function()
    reset(full({{id = 9001, n = 3}, {id = 9002, n = 1}, {id = 2589, n = 1}}))
    eq(offerAt(), '0:1=9001x3')
    D.SetAutoSell(true); C_Timer = fakeTimer
    openVendor(); runTimers(.3)
    eq(D.Selling(), true)
    eq(deleteClick(), 'busy'); eq(#server, 0); eq(offerFrame().note.text, 'Selling at the vendor: wait until it is done.')
    rule(2589); D.CleanUp(); eq(#server, 0, 'Clean up waits too')
    D.Stop()
    -- a delete waiting for the bags holds selling back
    closeVendor(); for _ = 1, 3 do confirmSales(); fire('BAG_UPDATE_DELAYED') end
    reset(full({{id = 9001, n = 3}, {id = 9002, n = 1}, {id = 2589, n = 1}}))
    D.SetAutoSell(true)
    eq(deleteClick(), 'deleted')
    C_Timer = fakeTimer
    openVendor(); runTimers(.5)
    eq(D.Selling(), false); eq(#sales, 0, 'waits for the pending delete')
    confirm(); runTimers(.5)
    eq(D.Selling(), true, 'starts once the bags confirmed the delete')
end)

test('re-check before a sale: a changed slot never sells another item', function()
    reset({[0] = {slots = 4, items = {{id = 9001, n = 3}, {id = 2589, n = 1}, {id = 4306, n = 1}}}})
    D.SetAutoSell(true); C_Timer = fakeTimer
    vendorOpen = true; MerchantFrame.shown = true
    D.merchantOpen = true
    D.sell = nil
    -- the plan picks 9001 at 0:1; swap Silk into that slot right before the step runs
    local plan = D.SellPlan(D.Scan())
    eq(plan.list[1].id, 9001)
    D.StartSelling()
    bags[0].items[1] = {id = 4306, n = 1}; bags[0].items[3] = {id = 9001, n = 3}
    runTimers(.1)
    eq(#sales, 1); eq(sales[1].slot, 3, 'sold the Torn Pelt where it is now, never the Silk')
end)

test('auto-sell: no item data = not gray, no price = not sold', function()
    reset({[0] = {slots = 4, items = {{id = 9001, n = 3}, {id = 9002, n = 1}, {id = 2589, n = 1}}}})
    rule(2589)
    unloaded[9001] = true; unloaded[2589] = true
    D.SetAutoSell(true); C_Timer = fakeTimer
    openVendor()
    for _ = 1, 4 do sellRound() end
    eq(bags[0].items[1].id, 9001, 'unknown quality: never sold as trash')
    eq(bags[0].items[3].id, 2589, 'listed but no price: not sold')
    eq(bags[0].items[2], nil, 'the loaded gray Fang sold')
    ok(chatHas('price not loaded yet'), chat[#chat])
end)


-- 1.5.1: the Reagent Bag counts (backpack + ordinary bags + Reagent Bag), its stacks qualify;
-- bag ids from Enum.BagIndex; never the bank. Each test sets Enum and clears it at the end.
local function withReagent(id, fn)
    Enum = {BagIndex = {Backpack = 0, Bag_1 = 1, Bag_2 = 2, Bag_3 = 3, Bag_4 = 4, ReagentBag = id,
        CharacterBankTab_1 = id + 1, Keyring = -1}}
    NUM_REAGENTBAG_SLOTS = 1
    local okRun, err = pcall(fn)
    Enum, NUM_REAGENTBAG_SLOTS = nil, 0
    if not okRun then error(err, 0) end
end

test('reagent: full ordinary bags + 3 free in the Reagent Bag = 3 free; threshold 0 opens no offer', function()
    withReagent(5, function()
        reset({[0] = {slots = 2, items = {{id = 9001, n = 3}, {id = 2589, n = 1}}},
            [5] = {slots = 4, item = 50001, items = {{id = 765, n = 2}}},
            [6] = {slots = 10, items = {}}})                   -- a bank tab: never counted
        eq(D.PromptSlots(), 0)
        local plan = D.Evaluate('test')
        eq(plan.free, 3, 'sum'); eq(plan.scan.slots, 6)
        eq(plan.scan.regular.free, 0); eq(plan.scan.spec.free, 3); eq(plan.scan.spec.equipped, true)
        eq(D.trash.plan.low, false, 'not low at threshold 0')
        eq(offerAt(), 'none'); ok(not offerShown())
        eq(plan.need, false, 'target 1 reached by the Reagent Bag')
        D.SetPromptSlots(3); D.Evaluate('settings')
        eq(D.trash.plan.low, true, 'threshold 3: 3 free is at the threshold')
        eq(offerAt(), '0:1=9001x3')
        local lines = table.concat(D.BagLines(plan.scan), '|')
        ok(lines:find('Free bag slots: 3 of 6', 1, true) and lines:find('Ordinary bags: 0 of 2', 1, true)
            and lines:find('Reagent Bag: 3 of 4', 1, true), lines)
    end)
end)

test('reagent: free ordinary slots + full Reagent Bag; its stacks are candidates with Keep and protection', function()
    withReagent(5, function()
        reset({[0] = {slots = 4, items = {{id = 2589, n = 1}, {id = 4306, n = 1}}},
            [5] = {slots = 3, items = {{id = 9003, n = 1}, {id = 765, n = 4}, {id = 2447, n = 2}}}})
        local plan = D.Evaluate('test')
        eq(plan.free, 2); eq(plan.scan.spec.free, 0)
        D.SetPromptSlots(2); D.Evaluate('settings')
        eq(offerAt(), '5:1=9003x1', 'the gray in the Reagent Bag is the cheapest (2c)')
        D.Protect(9003); D.Evaluate('rules')
        ok(offerAt() ~= '5:1=9003x1', 'protected: never offered')
        for _, e in ipairs(D.trash.plan.list) do ok(e.id ~= 9003, 'protected not listed') end
        -- listed item in the Reagent Bag: Keep 4 stops the stack of 4, Keep 2 lets it go
        rule(765, 4); D.Evaluate('rules')
        eq(D.trash.plan.kept, true, 'Keep blocks the reagent stack')
        D.SetKeep(765, 0); D.SetFreeSlots(4)
        D.CleanUp(); confirm()
        eq(deletedIDs(), '765x4', 'Clean up takes it from the Reagent Bag')
    end)
end)

test('reagent: all bags full -> 0 free, the offer opens; reagent stacks compete for cheapest', function()
    withReagent(5, function()
        reset({[0] = {slots = 2, items = {{id = 9001, n = 10}, {id = 2589, n = 1}}},
            [5] = {slots = 1, items = {{id = 9004, n = 3}}}})
        local plan = D.Evaluate('test')
        eq(plan.free, 0); eq(D.trash.plan.low, true)
        eq(offerAt(), '5:1=9004x3', 'Dull Shard 1c x3 in the Reagent Bag')
        ok(offerShown())
    end)
end)

test('reagent: no Reagent Bag (none equipped / not in Enum.BagIndex) = ordinary bags only', function()
    withReagent(5, function()
        reset({[0] = {slots = 2, items = {{id = 9001, n = 3}, {id = 2589, n = 1}}}})
        local plan = D.Evaluate('test')
        eq(plan.free, 0); eq(plan.scan.spec.equipped, false)
        ok(table.concat(D.BagLines(plan.scan), '|'):find('Specialty bag: none', 1, true))
        eq(offerAt(), '0:1=9001x3')
    end)
    reset({[0] = {slots = 2, items = {{id = 9001, n = 3}, {id = 2589, n = 1}}},
        [5] = {slots = 4, items = {}}})                        -- no Enum.BagIndex.ReagentBag: bag 5 is not read
    eq(D.Evaluate('test').free, 0, 'no ReagentBag in the client: nothing guessed')
end)

test('reagent: the id comes from Enum.BagIndex, not a fixed number', function()
    withReagent(9, function()
        reset({[0] = {slots = 1, items = {{id = 2589, n = 1}}}, [9] = {slots = 2, items = {}}, [5] = {slots = 8, items = {}}})
        eq(D.Evaluate('test').free, 2)
    end)
end)

test('reagent: put on, swapped, taken off -> the counter follows (BAG_CONTAINER_UPDATE)', function()
    withReagent(5, function()
        reset({[0] = {slots = 2, items = {{id = 9001, n = 3}, {id = 2589, n = 1}}}})
        eq(D.plan.free, 0)
        bags[5] = {slots = 4, family = 0, items = {}}; fire('BAG_CONTAINER_UPDATE')
        eq(D.plan.free, 4, 'put on')
        bags[5] = {slots = 6, family = 0, items = {{id = 765, n = 1}}}; fire('BAG_CONTAINER_UPDATE')
        eq(D.plan.free, 5, 'swapped for a bigger one')
        bags[5].items[2] = {id = 765, n = 1}; fire('BAG_UPDATE_DELAYED')
        eq(D.plan.free, 4, 'content changed')
        bags[5] = {slots = 0, family = 0, items = {}}; fire('BAG_CONTAINER_UPDATE')
        eq(D.plan.free, 0, 'taken off')
        eq(D.trash.plan.low, true)
    end)
end)

test('reagent: profession bags still do not count; a bag of unknown type in the Reagent Bag slot counts', function()
    withReagent(5, function()
        reset({[0] = {slots = 1, items = {{id = 2589, n = 1}}}, [1] = {slots = 4, family = 0x20, items = {}},
            [5] = {slots = 2, family = 0x400, items = {}}})
        local plan = D.Evaluate('test')
        eq(plan.free, 2, 'herb bag no, Reagent Bag yes'); eq(#plan.scan.special, 1)
    end)
end)

test('reagent: a Keep split goes to an ordinary slot; the Reagent Bag only for its own stacks', function()
    withReagent(5, function()
        reset({[0] = {slots = 1, items = {{id = 2589, n = 5}}}, [5] = {slots = 2, items = {{id = 765, n = 5}}}})
        local scan = D.Scan()
        eq(D.SplitSlot(scan, {bag = 0, slot = 1}), nil, 'ordinary stack: no ordinary slot free')
        local e = D.SplitSlot(scan, {bag = 5, slot = 1})
        ok(e and e.bag == 5 and e.slot == 2, 'reagent stack: free reagent slot')
        reset({[0] = {slots = 2, items = {{id = 2589, n = 5}}}, [5] = {slots = 2, items = {{id = 765, n = 5}}}})
        e = D.SplitSlot(D.Scan(), {bag = 5, slot = 1})
        ok(e and e.bag == 0 and e.slot == 2, 'ordinary slot first')
    end)
end)

-- 1.6.0: Include specialty bag (one switch for the Reagent, Soul and Leatherworking Bag)
local function free(plan) return plan.free end
local function lines(scan) return table.concat(D.BagLines(scan), '|') end

test('specialty: on when nothing is saved (as 1.5.x), a saved choice stays', function()
    withReagent(5, function()
        reset({[0] = {slots = 2, items = {{id = 2589, n = 1}}}, [5] = {slots = 4, item = 50001, items = {}}})
        eq(D.SpecialOn(), true); eq(saved.destroyer.specialBag, true); eq(free(D.plan), 5)
        D.SetSpecialBag(false)
        eq(saved.destroyer.specialBag, false)
        D._db = nil                                         -- a new login reads the saved data again
        eq(D.SpecialOn(), false, 'saved false kept'); eq(saved.destroyer.specialBag, false)
        saved.destroyer.specialBag = nil; D._db = nil
        eq(D.SpecialOn(), true, 'nothing saved: on')
    end)
end)

test('specialty: Reagent Bag on/off changes Free slots, the target and the threshold at once', function()
    withReagent(5, function()
        reset({[0] = {slots = 3, items = {{id = 2589, n = 1}, {id = 4306, n = 1}}},
            [5] = {slots = 4, item = 50001, items = {{id = 765, n = 2}}},
            [6] = {slots = 10, items = {}}})                   -- a bank tab: never counted
        D.SetFreeSlots(3); D.SetPromptSlots(1)
        eq(free(D.plan), 4); eq(D.plan.need, false); eq(D.trash.plan.low, false)
        eq(D.plan.scan.spec.kind, 'reagent'); eq(D.plan.scan.slots, 7)
        D.SetSpecialBag(false)                             -- no bag event needed
        eq(free(D.plan), 1, 'ordinary only'); eq(D.plan.scan.slots, 3)
        eq(D.plan.need, true, 'below target 3'); eq(D.trash.plan.low, true, 'at threshold 1')
        ok(lines(D.plan.scan):find('Reagent Bag: 3 of 4 (not counted)', 1, true), lines(D.plan.scan))
        D.SetSpecialBag(true)
        eq(free(D.plan), 4); eq(D.plan.need, false); eq(D.trash.plan.low, false)
    end)
end)

test('specialty: Soul Bag and Leatherworking Bag by type, in the Reagent Bag slot or a bag slot', function()
    withReagent(5, function()
        for _, c in ipairs({{50002, 'soul', 'Soul Bag'}, {50003, 'leatherworking', 'Leatherworking Bag'}}) do
            -- in the Reagent Bag slot (family reported 0: the type decides)
            reset({[0] = {slots = 2, items = {{id = 2589, n = 1}}}, [5] = {slots = 6, item = c[1], items = {{id = 765, n = 1}}}})
            eq(D.plan.scan.spec.kind, c[2]); eq(free(D.plan), 6)
            ok(lines(D.plan.scan):find(c[3] .. ': 5 of 6.', 1, true), lines(D.plan.scan))
            D.SetSpecialBag(false); eq(free(D.plan), 1, c[2] .. ' off')
            -- in an ordinary bag slot with its family (as Classic clients report it)
            reset({[0] = {slots = 2, items = {{id = 2589, n = 1}}},
                [2] = {slots = 4, item = c[1], family = c[2] == 'soul' and 0x4 or 0x8, items = {{id = 9001, n = 1}}}})
            eq(D.plan.scan.spec.kind, c[2]); eq(free(D.plan), 4); eq(#D.plan.scan.special, 0, 'no longer a not-counted pool')
            D.SetSpecialBag(false); eq(free(D.plan), 1)
            -- candidates unchanged: stacks in a bag slot with a family are still not taken
            D.SetSpecialBag(true); D.SetPromptSlots(5); D.Evaluate('settings')
            for _, e in ipairs(D.trash.plan.list) do ok(e.bag ~= 2, 'soul / leatherworking stack not offered') end
        end
    end)
end)

test('specialty: item info not loaded -> the bag family decides; name and slot number never do', function()
    withReagent(5, function()
        bagInfoKnown = false
        reset({[0] = {slots = 1, items = {{id = 2589, n = 1}}}, [1] = {slots = 4, family = 0x4, items = {}}})
        eq(D.plan.scan.spec.kind, 'soul'); eq(free(D.plan), 4)
        reset({[0] = {slots = 1, items = {{id = 2589, n = 1}}}, [1] = {slots = 4, family = 0x8, items = {}}})
        eq(D.plan.scan.spec.kind, 'leatherworking')
        bagInfoKnown = true
        -- an ordinary bag named "Reagent Bag" stays ordinary; a Reagent Bag named "Big Pouch" is one
        reset({[0] = {slots = 1, items = {{id = 2589, n = 1}}}, [1] = {slots = 4, item = 50005, items = {}},
            [5] = {slots = 3, item = 50001, items = {}}})
        eq(D.plan.scan.regular.slots, 5); eq(D.plan.scan.spec.slots, 3); eq(D.plan.scan.spec.kind, 'reagent')
        -- Enum.ItemContainerSubclass is read when the client has it
        Enum.ItemContainerSubclass = {Bag = 0, Soul = 21, Leatherworking = 27, Reagent = 31}
        bagTypes[50006] = 21
        reset({[0] = {slots = 1, items = {{id = 2589, n = 1}}}, [5] = {slots = 3, item = 50006, items = {}}})
        eq(D.plan.scan.spec.kind, 'soul')
        bagTypes[50006] = nil
    end)
    bagInfoKnown = true
end)

test('specialty: no specialty bag -> the switch changes nothing; other profession bags never count', function()
    withReagent(5, function()
        reset({[0] = {slots = 3, items = {{id = 2589, n = 1}}}, [1] = {slots = 4, item = 50004, family = 0x20, items = {}}})
        eq(free(D.plan), 2); eq(D.plan.scan.spec.equipped, false); eq(#D.plan.scan.special, 1)
        ok(lines(D.plan.scan):find('Specialty bag: none', 1, true))
        D.SetSpecialBag(false)
        eq(free(D.plan), 2, 'same'); eq(#D.plan.scan.special, 1)
    end)
end)

test('specialty: loot that does not fit -> the counter is split and the tooltip says what it takes', function()
    withReagent(5, function()
        -- ordinary bags full: 3 free in the Reagent Bag do not take Linen Cloth or a gray item
        reset({[0] = {slots = 2, items = {{id = 9001, n = 3}, {id = 2589, n = 1}}},
            [5] = {slots = 4, item = 50001, items = {{id = 765, n = 2}}}})
        eq(free(D.plan), 3)
        eq(D.FreeText(D.plan), 'Free slots: |cff8bd5ab3|r |cff8f8f94(0+3)|r / 1')
        ok(lines(D.plan.scan):find('Its slots take only crafting reagents: other loot needs an ordinary slot.', 1, true), lines(D.plan.scan))
        D.SetSpecialBag(false)
        eq(D.FreeText(D.plan), 'Free slots: |cffff6b6b0|r / 1', 'off: ordinary only, no split')
        -- a split for selling never puts an ordinary item into the Reagent Bag
        eq(D.SplitSlot(D.plan.scan, {bag = 0, slot = 2}), nil)
        local e = D.SplitSlot(D.plan.scan, {bag = 5, slot = 1})
        ok(e and e.bag == 5, 'a reagent stack may split inside the Reagent Bag')
    end)
end)

test('specialty: off -> a run to the target leaves the specialty bag alone; Clean bags now and Candidates unchanged', function()
    withReagent(5, function()
        reset({[0] = {slots = 2, items = {{id = 2589, n = 1}, {id = 4306, n = 1}}},
            [5] = {slots = 2, item = 50001, items = {{id = 765, n = 2}, {id = 2447, n = 1}}}})
        rule(765); rule(2589); D.SetFreeSlots(1)
        D.SetSpecialBag(false)
        eq(D.plan.next.id, 2589, 'Silverleaf in the Reagent Bag cannot raise Free slots')
        local ids = {}
        for _, c in ipairs((D.CandidateOrder(D.plan.scan))) do ids[#ids + 1] = c.rule.id end
        eq(table.concat(ids, ','), '765,2589', 'Candidates: the list as before')
        D.CleanUp(); confirm()
        eq(deletedIDs(), '2589x1'); eq(D.status, 'target')
        D.CleanAll(); confirm(); advance(.31); D.DeleteNext(); confirm()
        eq(deletedIDs(), '2589x1,765x2', 'Clean bags now still takes it')
    end)
end)

test('specialty: page switch saves, repaints the counter and the threshold at once', function()
    withReagent(5, function()
        reset({[0] = {slots = 2, items = {{id = 2589, n = 1}}}, [5] = {slots = 4, item = 50003, items = {}}})
        local page = CreateFrame('Frame')
        registered.Build(page, NgcFarmAPI)
        registered.OnShow(page)
        eq(page.special.checked, true)
        ok(page.free.text:find('(1+4)', 1, true), page.free.text)
        page.special:SetChecked(false); page.special.scripts.OnClick(page.special)
        eq(saved.destroyer.specialBag, false); eq(D.plan.free, 1)
        ok(not page.free.text:find('+', 1, true) and page.free.text:find('|r / 1', 1, true), page.free.text)
    end)
end)

-- 1.7.0: Show regular bag slots above Blizzard counter (BagCounter.lua)
-- Blizzard's backpack button with its own free-slot FontString (FreeSlots, CENTER 0,-10)
local function blizzardButton(withNative, nativeShown)
    local btn = CreateFrame('ItemButton', 'MainMenuBarBackpackButton', UIParent)
    btn.level = 4
    function btn:GetFrameLevel() return self.level end
    if withNative then
        local fs = CreateFrame('FontString', nil, btn)
        function fs:GetObjectType() return 'FontString' end
        fs.text, fs.shown, fs.points = '(24)', nativeShown ~= false, {{'CENTER', btn, 'CENTER', 0, -10}}
        function fs:SetPoint(...) error('Blizzard counter moved') end
        function fs:ClearAllPoints() error('Blizzard counter cleared') end
        function fs:SetText() error('Blizzard counter text changed') end
        btn.FreeSlots = fs
    end
    return btn
end
local function pointsOf(f) return f.points end
F.SetPoint = function(self, ...) self.points = self.points or {}; self.points[#self.points + 1] = {...} end
F.ClearAllPoints = function(self) self.points = {} end
F.SetMouseClickEnabled = function(self, v) self.clicks = v end
F.SetMouseMotionEnabled = function(self, v) self.motion = v end
F.EnableMouse = function(self, v) self.mouse = v end
F.GetStringWidth = function(self) return #(self.text or '') * 7 end
F.GetStringHeight = function() return 12 end
F.SetSize = function(self, w, h) self.w, self.h = w, h end
F.SetTextColor = function(self, r, g, b) self.rgb = {r, g, b} end
F.GetFont = function(self) return 'Fonts\\ARIALN.TTF', 12, 'OUTLINE' end
F.SetFont = function(self, ...) self.font = {...} end
local function counter() return _G.NgcDestroyerBagCounter end
local function withButton(withNative, fn, nativeShown)
    local old = _G.MainMenuBarBackpackButton
    local btn = blizzardButton(withNative, nativeShown)
    local C = D.BagCounter
    C.frame = nil; _G.NgcDestroyerBagCounter = nil
    local okRun, err = pcall(fn, btn, C)
    _G.MainMenuBarBackpackButton = old
    C.frame = nil; _G.NgcDestroyerBagCounter = nil
    if not okRun then error(err, 0) end
end
local function bagEvent(e) local ev = D.BagCounter._events; ev.scripts.OnEvent(ev, e) end

test('bag counter: off when nothing is saved (look unchanged), a saved choice stays', function()
    withButton(true, function(btn)
        reset(full({{id = 2589, n = 1}}))
        eq(D.BagCounterOn(), false); eq(saved.destroyer.bagCounter, false)
        bagEvent('PLAYER_ENTERING_WORLD')
        eq(counter(), nil, 'no extra frame while off')
        D.SetBagCounter(true)
        saved.destroyer.bagCounter = true; D._db = nil          -- /reload or a new version: kept
        eq(D.BagCounterOn(), true); eq(saved.destroyer.bagCounter, true)
        saved.destroyer.bagCounter = 'junk'; D._db = nil
        eq(D.BagCounterOn(), false, 'only a real true turns it on')
    end)
end)

test('bag counter: regular bags only; Reagent Bag never counts, whatever Include specialty bag says', function()
    withReagent(5, function() withButton(true, function(btn, C)
        reset({[0] = {slots = 4, items = {{id = 2589, n = 1}}},                       -- 3 free
            [1] = {slots = 6, item = 50005, items = {{id = 765, n = 1}}},              -- 'Reagent Bag' by name, an ordinary bag by type: 5 free
            [5] = {slots = 8, item = 50001, items = {}},                               -- Reagent Bag: 8 free, never here
            [6] = {slots = 20, items = {}}})                                           -- bank tab: never
        D.SetBagCounter(true)
        eq(counter().text.text, '8'); eq(counter().shown, true)
        local free, slots = D.RegularBagSpace(); eq(free, 8); eq(slots, 10)
        D.SetSpecialBag(true); eq(counter().text.text, '8', 'switch on')
        D.SetSpecialBag(false); eq(counter().text.text, '8', 'switch off')
        eq(D.plan.free, 8); D.SetSpecialBag(true); eq(D.plan.free, 16, 'NgcDestroyer threshold still uses its switch')
    end) end)
end)

test('bag counter: full specialty bag (Soul / Leatherworking in a bag slot) is left out; type, not name, decides', function()
    withButton(true, function(btn)
        reset({[0] = {slots = 4, items = {{id = 2589, n = 1}}},                       -- 3 free
            [1] = {slots = 2, item = 50002, items = {{id = 6948, n = 1}, {id = 6948, n = 1}}},   -- Soul Bag, full
            [2] = {slots = 4, item = 50003, items = {}},                               -- Leatherworking Bag, 4 free
            [3] = {slots = 4, item = 50004, items = {}},                               -- Herb bag: other profession bag
            [4] = {slots = 4, item = 50001, items = {}}})                              -- 'Big Pouch' = Reagent type
        D.SetBagCounter(true)
        eq(counter().text.text, '3')
        bagInfoKnown = false                                                           -- item info not loaded: the family decides
        bags[1].family, bags[2].family, bags[3].family, bags[4].family = 0x4, 0x8, 0x20, 0
        bagEvent('BAG_UPDATE_DELAYED')
        eq(counter().text.text, '7', 'unknown type in bag 4 with family 0 counts as regular; the others stay out')
        bagInfoKnown = true
    end)
end)

test('bag counter: bag put on / swapped / taken off and new contents update it', function()
    withButton(true, function(btn)
        reset({[0] = {slots = 4, items = {}}})
        D.SetBagCounter(true); eq(counter().text.text, '4')
        bags[1] = {slots = 10, family = 0, items = {}, item = 50005}; bagEvent('BAG_CONTAINER_UPDATE')
        eq(counter().text.text, '14', 'bag put on')
        bags[1] = {slots = 10, family = 0, items = {}, item = 50002}; bagEvent('BAG_CONTAINER_UPDATE')
        eq(counter().text.text, '4', 'swapped for a Soul Bag')
        bags[1] = {slots = 0, family = 0, items = {}}; bags[0].items[1] = {id = 2589, n = 1}; bagEvent('BAG_UPDATE_DELAYED')
        eq(counter().text.text, '3', 'taken off + looted')
        bagEvent('PLAYER_ENTERING_WORLD'); eq(counter().text.text, '3', '/reload')
    end)
end)

test('bag counter: above Blizzard\'s number, on the button, takes no clicks; Blizzard\'s counter untouched', function()
    withButton(true, function(btn)
        reset({[0] = {slots = 4, items = {}}})
        D.SetBagCounter(true)
        local f = counter()
        eq(f.parent, btn, 'child of the button: its scale, Edit Mode size and UI scale apply')
        local p = pointsOf(f)[1]
        eq(p[1], 'TOPRIGHT'); eq(p[2], btn); eq(p[3], 'TOPRIGHT'); eq(f.anchoredTo, 'corner')
        eq(f.text.font[2], 15, 'NumberFontNormal 12 + 3'); eq(f.text.font[3], 'THICKOUTLINE')
        eq(f.clicks, false); eq(f.motion, true); eq(f.mouse, false)
        eq(btn.FreeSlots.text, '(24)'); eq(btn.FreeSlots.shown, true); eq(#btn.FreeSlots.points, 1)
        ok(f.text.rgb and f.text.rgb[3] == 1 and f.text.rgb[1] < 1, 'own colour, not Blizzard white')
        ok(not f.text.text:find('%('), 'no brackets like Blizzard')
        -- tooltip: ours only, on our number
        f.scripts.OnEnter(f)
        eq(GameTooltip.text, 'Free slots in regular bags')
        f.scripts.OnLeave(f)
        bagEvent('UI_SCALE_CHANGED'); bagEvent('DISPLAY_SIZE_CHANGED'); bagEvent('EDIT_MODE_LAYOUTS_UPDATED')
        eq(#pointsOf(f), 1, 'one anchor after a scale / layout change')
    end)
end)

test('bag counter: Blizzard\'s number hidden or missing -> ours still shows on the button', function()
    withButton(true, function(btn)
        reset({[0] = {slots = 4, items = {}}})
        D.SetBagCounter(true)
        local f = counter()
        eq(f.shown, true); eq(pointsOf(f)[1][2], btn); eq(f.anchoredTo, 'corner', 'same corner')
        btn.FreeSlots.shown = true                         -- displayFreeBagSlots turned on
        local ev = D.BagCounter._events; ev.scripts.OnEvent(ev, 'CVAR_UPDATE', 'displayFreeBagSlots')
        eq(f.anchoredTo, 'corner'); eq(#pointsOf(f), 1)
    end, false)
    withButton(false, function(btn)
        reset({[0] = {slots = 4, items = {}}})
        D.SetBagCounter(true)
        eq(counter().shown, true); eq(counter().text.text, '4'); eq(counter().anchoredTo, 'corner')
    end)
end)

test('bag counter: no backpack button (bag bar replaced) -> no error, nothing shown', function()
    local old = _G.MainMenuBarBackpackButton
    _G.MainMenuBarBackpackButton = nil; D.BagCounter.frame = nil; _G.NgcDestroyerBagCounter = nil
    reset({[0] = {slots = 4, items = {}}})
    D.SetBagCounter(true); bagEvent('PLAYER_ENTERING_WORLD')
    eq(counter(), nil)
    _G.MainMenuBarBackpackButton = old
end)

test('bag counter: hidden values -> "?" (never a guess)', function()
    withButton(true, function(btn)
        reset({[0] = {slots = 4, items = {}}})
        D.SetBagCounter(true); eq(counter().text.text, '4')
        local oldSecret = issecretvalue
        issecretvalue = function(v) return v == 4 end
        bagEvent('BAG_UPDATE_DELAYED')
        issecretvalue = oldSecret
        eq(counter().text.text, '?')
    end)
end)

test('bag counter: page switch turns it on and off; off removes our number only', function()
    withButton(true, function(btn)
        reset({[0] = {slots = 4, items = {{id = 2589, n = 1}}}})
        local page = CreateFrame('Frame')
        registered.Build(page, NgcFarmAPI)
        registered.OnShow(page)
        eq(page.bagCounter.checked, false)
        page.bagCounter:SetChecked(true); page.bagCounter.scripts.OnClick(page.bagCounter)
        eq(saved.destroyer.bagCounter, true); eq(counter().shown, true); eq(counter().text.text, '3')
        page.bagCounter:SetChecked(false); page.bagCounter.scripts.OnClick(page.bagCounter)
        eq(saved.destroyer.bagCounter, false); eq(counter().shown, false)
        bagEvent('BAG_UPDATE_DELAYED'); eq(counter().shown, false, 'stays off')
        eq(btn.FreeSlots.shown, true); eq(btn.FreeSlots.text, '(24)')
        page.bagCounter:SetChecked(true); page.bagCounter.scripts.OnClick(page.bagCounter)
        eq(counter().shown, true, 'on again: the same frame')
    end)
end)

local passed, failed = 0, {}
for _, t in ipairs(tests) do
    local okRun, err = pcall(t[2])
    if okRun then passed = passed + 1 else failed[#failed + 1] = t[1] .. ': ' .. tostring(err) end
end
return passed, #tests, table.concat(failed, '\n')
