"""NgcDestroyer inside the real NgcFarm window: NgcFarm's own test harness (tools/test_main_window.lua,
mocked WoW API, Lua 5.1) loads NgcFarm's UI, Modules and Prices, then NgcDestroyer registers, its page is
built with the real NgcFarm look (NgcFarmAPI.UI) and sorts by NgcFarm's own prices.
NgcFarm checkout: $NGCFARM or ../NgcFarm. Skipped when it is not there.
Run: python3 -m unittest tools/test_with_ngcfarm.py"""
import os
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
NGCFARM = pathlib.Path(os.environ.get('NGCFARM', ROOT.parent / 'NgcFarm'))
HARNESS = NGCFARM / 'tools' / 'test_main_window.lua'
RUNNER = 'local failed = 0\nfor _, name in ipairs(order) do'

TEST = r'''
test('NgcDestroyer: page in the NgcFarm window', function()
    for _, name in ipairs({'MapOverlay.lua', 'Modules.lua', 'UI.lua'}) do
        assert(loadchunk(read(name), '@' .. name))('NgcFarm', ns)
    end
    local M = getmetatable(UIParent)
    for _, k in ipairs({'EnableKeyboard', 'SetPropagateKeyboardInput', 'EnableMouseWheel', 'SetTexCoord',
        'SetWordWrap', 'SetDisabledTexture', 'SetAlpha', 'SetDrawLayer'}) do M[k] = M[k] or function() end end
    function M:GetHighlightTexture() return CreateFrame() end
    function M:IsVisible() return self.shown ~= false end
    WorldFrame = CreateFrame()
    NUM_BAG_SLOTS, NUM_REAGENTBAG_SLOTS = 4, 0
    local bag = {{id = 2589, n = 5}, {id = 4306, n = 3}}
    C_Container = {GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end,
        GetContainerNumFreeSlots = function(b) return 0, 0 end,
        GetContainerItemInfo = function(b, s) local it = b == 0 and bag[s]; if it then return {itemID = it.id, stackCount = it.n, isLocked = false} end end}
    C_Item = {GetItemInfoInstant = function(id) return id end, GetItemInfo = function(id) return 'Item ' .. id end,
        GetItemIconByID = function() return 'icon' end}
    -- NgcFarm prices: AH Auctionator source; silk cheaper than linen here
    NgcFarmDB.priceSource = 'auctionator'
    Auctionator = {API = {v1 = {GetAuctionPriceByItemID = function(_, id) return ({[2589] = 900, [4306] = 300})[id] end}}}
    local dns = {}
    local root = NGCD_ROOT
    for _, name in ipairs({'Core.lua', 'Sell.lua', 'BagCounter.lua', 'UI.lua', 'Baganator.lua'}) do
        local f = assert(io.open(root .. '/' .. name, 'rb')); local text = f:read('*a'); f:close()
        assert(loadchunk(text, '@' .. name))('NgcFarm_Destroyer', dns)
    end
    local D = dns.D
    D._events.scripts.OnEvent(D._events, 'PLAYER_LOGIN')
    ns.UI:Toggle()
    local panel = ns.UI.panel
    local button
    for _, b in ipairs(panel.moduleButtons) do if b.moduleID == 'destroyer' then button = b end end
    assert(button and button:GetText():find('Destroyer', 1, true) and button:GetText():find('NgcFarm_Destroyer\\Media\\destroyer', 1, true), 'Modules entry with icon')
    button.scripts.OnClick(button)
    local page = panel.modulePages.destroyer
    assert(panel.tab == 'module:destroyer' and panel.header:GetText() == 'Destroyer' and page and not page.error, page and page.error and page.error:GetText())
    assert(page.logo and page.clean and page.list, 'page built')
    -- 1.5.0 tabs and settings with the real NgcFarm widgets
    for _, key in ipairs({'candidates', 'protected', 'history', 'rules'}) do page.tabs[key].scripts.OnClick(page.tabs[key]) end
    assert(page.list:IsShown() and page.trash and page.gray and page.limit and page.sell and page.promptSlots and page.maxValue and page.bagCounter, 'settings')
    assert(page.bagCounter:GetChecked() == false, '1.7.0 counter off by default')
    D.AddRule(2589); D.AddRule(4306)
    D.SetOrder('ah')
    local o = D.OrderedRules()
    assert(o[1].rule.id == 4306 and o[1].price == 300 and o[2].price == 900, 'NgcFarm AH prices')
    assert(page.list.rows[1].rule.id == 4306)
    assert(page.free:GetText():find('Free slots', 1, true) and page.status:GetText():find('Below target', 1, true), page.status:GetText())
    -- NgcFarm 3.4: the session window icon "Destroyer — Open bag cleanup" opens this page only.
    local sc = ns.Modules.Shortcut and ns.Modules.Shortcut('destroyer')
    if sc then
        assert(sc.label == 'Destroyer' and sc.action == 'Open bag cleanup' and sc.state == 'ready', 'shortcut')
        panel.tabs.history.scripts.OnClick()
        assert(ns.Modules.OpenShortcut('destroyer') == true and panel.tab == 'module:destroyer', 'opens the page')
    end
end)
'''


@unittest.skipUnless(HARNESS.exists(), 'NgcFarm checkout not found')
class WithNgcFarmTest(unittest.TestCase):
    def test_page_in_ngcfarm(self):
        from lupa.lua51 import LuaRuntime
        text = HARNESS.read_text(encoding='utf-8')
        self.assertIn(RUNNER, text)
        text = text.replace(RUNNER, TEST + "\norder = {'NgcDestroyer: page in the NgcFarm window'}\n" + RUNNER)
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.globals().ROOT = str(NGCFARM).replace('\\', '/')
        lua.globals().NGCD_ROOT = str(ROOT).replace('\\', '/')
        lua.globals().NO_EXIT = True
        lua.execute(text)
        self.assertEqual(lua.globals().TEST_FAILURES, 0)


if __name__ == '__main__':
    unittest.main()
