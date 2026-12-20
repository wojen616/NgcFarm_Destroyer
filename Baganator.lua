local _, ns = ...
-- Optional Baganator marks (a corner widget): red edge = the next stack NgcDestroyer deletes,
-- orange = the other qualifying stacks of that item. The marks are D.Marks(): the engine's own
-- plan (Keep, order, ordinary bags), checked against bag, slot and item id. Without Baganator
-- nothing here runs; a Baganator loaded later registers then.
local D = ns.D
local B = {}
D.Baganator = B

B.WIDGET_ID = 'ngc_destroyer'
B.WIDGET_LABEL = 'NgcFarm Destroyer: next to delete'
local EDGE = 2
local COLORS = {next = {1, .1, .1}, same = {1, .55, 0}}

function B.MarkFor(details)
    local where = details and details.itemLocation
    if not (where and where.bagID and where.slotIndex and details.itemID) then return nil end
    local mark = D.Marks()[where.bagID .. ':' .. where.slotIndex]
    if mark and mark.id == details.itemID then return mark.mark end
    return nil
end

local function createFrame(button)
    local holder = CreateFrame('Frame', nil, button)
    holder:SetSize(1, 1)
    holder.edges = {}
    local target = button.icon or button
    local function edge(from, to, width, height)
        local tex = holder:CreateTexture(nil, 'OVERLAY', nil, 7)
        tex:SetPoint(from, target, from)
        tex:SetPoint(to, target, to)
        if width then tex:SetWidth(width) else tex:SetHeight(height) end
        holder.edges[#holder.edges + 1] = tex
    end
    edge('TOPLEFT', 'TOPRIGHT', nil, EDGE)
    edge('BOTTOMLEFT', 'BOTTOMRIGHT', nil, EDGE)
    edge('TOPLEFT', 'BOTTOMLEFT', EDGE, nil)
    edge('TOPRIGHT', 'BOTTOMRIGHT', EDGE, nil)
    return holder
end

local function update(holder, details)
    local mark = B.MarkFor(details)
    if mark then
        local c = COLORS[mark]
        for _, tex in ipairs(holder.edges) do tex:SetColorTexture(c[1], c[2], c[3], 1) end
    end
    holder:SetShown(mark ~= nil)
    return false
end

function B.Signature(marks)
    local parts = {}
    for key, m in pairs(marks) do parts[#parts + 1] = key .. '=' .. m.mark .. m.id end
    table.sort(parts)
    return table.concat(parts, ',')
end

local lastSignature
function B.Register()
    if B.registered then return true end
    local bag = _G.Baganator
    if not (bag and bag.API and bag.API.RegisterCornerWidget) then return false end
    B.registered = true
    bag.API.RegisterCornerWidget(B.WIDGET_LABEL, B.WIDGET_ID, update, createFrame, {corner = 'top_right', priority = 1}, true)
    D.OnChange(function(what)
        if what ~= 'plan' and what ~= 'state' and what ~= 'settings' and what ~= 'rules' then return end
        local signature = B.Signature(D.Marks())
        if signature ~= lastSignature then              -- refresh only when the marks really changed
            lastSignature = signature
            local refresh = bag.API.RequestItemButtonsRefresh
            local reason = bag.Constants and bag.Constants.RefreshReason and bag.Constants.RefreshReason.ItemWidgets
            if refresh then refresh(reason and {reason} or nil) end
        end
    end)
    return true
end

if not B.Register() then
    local waiter = CreateFrame('Frame')
    waiter:RegisterEvent('ADDON_LOADED')
    waiter:SetScript('OnEvent', function(self, _, name)
        if name == 'Baganator' and B.Register() then self:UnregisterAllEvents() end
    end)
end
