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
C_Item = {
    GetItemInfoInstant = function(id) return names[id] and id or nil end,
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
    for bag, b in pairs(t) do bags[bag] = {slots = b.slots, family = b.family or 0, items = b.items or {}} end
end
local cursor, deleted, server, deleteBlocked, others = nil, {}, {}, false, nil
local deleteHook
local secret = false
C_Container = {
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
        if cursor or not it or it.locked then return end
        it.locked = true
        cursor = {bag = bag, slot = slot, id = it.id}
    end,
}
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
    chunk('NgcDestroyer', ns)
end
load('Core.lua'); load('UI.lua'); load('Baganator.lua')
local D = ns.D
local eventFrame = D._events
function fire(e, ...) eventFrame.scripts.OnEvent(eventFrame, e, ...) end
-- 1.3.0: no key/world hooks any more; a click on Delete next (D.DeleteNext) is the input
local function key() D.DeleteNext() end
local function click() D.DeleteNext() end

local function reset(bagSetup)
    saved = {}
    D._db = nil
    D.run, D.pending, D.last, D.plan, D.selected, D.warned, D.resultFree = nil, nil, nil, nil, nil, nil, nil
    D.status = 'ready'
    cursor, others, deleted, server, deleteBlocked, deleteHook = nil, nil, {}, {}, false, nil
    D.trash.full, D.trash.suppressed, D.trash.offer, D.trash.note, D.trash.plan = false, false, nil, nil, nil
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
    ok(registered and registered.id == 'destroyer' and registered.name == 'NgcDestroyer', 'registered')
    ok(registered.icon:find('NgcDestroyer\\Media\\destroyer'), 'icon path')
    ok(type(registered.Build) == 'function' and type(registered.OnShow) == 'function', 'callbacks')
end)

test('NgcFarm 3.4 shortcut: Destroyer / Open bag cleanup opens the page only', function()
    local sc = registered.shortcut
    ok(sc and sc.label == 'Destroyer' and sc.action == 'Open bag cleanup' and type(sc.Open) == 'function', 'shortcut')
    local toc = assert(io.open('NgcDestroyer.toc', 'rb')):read('*a')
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
    eq(table.concat(keys, ','), 'chars,freeSlots,includeTrash,order,protected,report,rules,trashOffer')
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
    eq(chat[#chat], '|cffd9a06b[NgcDestroyer]|r Deleted: |cffffffff|Hitem:2589|h[Linen Cloth]|h|r \195\1515')
    fire('BAG_UPDATE_DELAYED'); fire('BAG_UPDATE_DELAYED'); D.Evaluate('bags')
    eq(#chat, before + 1, 'no duplicates on later bag updates')
    -- Auto reports too
    bags[0].items[2] = {id = 2589, n = 7}
    D.SetAuto(true); advance(.31); click(); confirm()
    eq(chat[#chat], '|cffd9a06b[NgcDestroyer]|r Deleted: |cffffffff|Hitem:2589|h[Linen Cloth]|h|r \195\1517')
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
    eq(chat[#chat], '|cffd9a06b[NgcDestroyer]|r Deleted: |cffffffff|Hitem:2589|h[Linen Cloth]|h|r \195\15112')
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
    eq(D.trash.plan.full, true, 'ordinary bags full')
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
    deleteHook = function() fire('ADDON_ACTION_FORBIDDEN', 'NgcDestroyer', 'DeleteCursorItem()') end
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
    bags[0].items[2] = nil; fire('BAG_UPDATE_DELAYED')
    local before = #chat
    SlashCmdList.NGCDESTROYER(' TRASH ')
    ok(chat[#chat]:find('Bags are not full %(1 free slots%)'), chat[#chat]); eq(#chat, before + 1)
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
    D.UI.Paint()
    local row = page.list.rows[2]
    eq(row.protect, 9001); eq(row.protLabel.shown, true); eq(row.keep.shown, false)
    row.remove.scripts.OnClick()
    eq(D.IsProtected(9001), false)
    -- cursor: protect the held item
    cursor = {bag = 0, slot = 2, id = 2589}
    page.protectButton.scripts.OnClick()
    eq(cursor, nil); eq(D.IsProtected(2589), true); eq(D.FindRule(2589), nil)
    page.gray:SetChecked(false); page.gray.scripts.OnClick(page.gray)
    eq(D.TrashIncluded(), false)
    page.gray:SetChecked(true); page.gray.scripts.OnClick(page.gray)
end)

local passed, failed = 0, {}
for _, t in ipairs(tests) do
    local okRun, err = pcall(t[2])
    if okRun then passed = passed + 1 else failed[#failed + 1] = t[1] .. ': ' .. tostring(err) end
end
return passed, #tests, table.concat(failed, '\n')
