# NgcFarm Destroyer

An [NgcFarm](../NgcFarm) module (sidebar → **Modules → Destroyer**) that deletes the items **you
list** from your bags to keep a number of free bag slots, and gray items when **Include all gray
items** is on. Protected items and anything else are never touched.

## Use

- **Add an item**: drop it from your bags on the `+` slot (or on the list), Shift-click it while the
  box has the focus, or type its item ID. Adding an item that is already listed selects it.
- **Keep**: pieces that always stay in your bags (all your carried bags, this character; never bank,
  mail or other characters). `0` = every piece may go. Whole stacks only: a stack goes only when
  `pieces in bags − stack ≥ Keep`. Stacks are never split.
- **Order**: *Manual* (top of the list first, ▲/▼), *AH price* or *Vendor price* (cheapest per piece
  first, NgcFarm's own prices and source from NgcFarm Settings; items without a price go **first**;
  equal prices and unpriced items keep the manual order). The manual order is kept while a price
  order is shown. The list is the deleting order: the next item has a red bar, items nothing of may
  go now (Keep, or no stack in your counted bags) are dimmed.
  Within one item the smallest qualifying stack goes first.
- **Free slots** (default 1): free slots to keep in your bags (backpack + ordinary bags, + the specialty bag
  while **Include specialty bag** is on).
- **Clean up**: one run until Free slots is reached (or nothing more may go); every click deletes
  one stack and the button reads **Delete next** while the run is on. **Stop** ends it.
- **Clean bags now**: one run that deletes every listed stack Keep allows, whatever Free slots says
  (also when the target is already reached), one stack per click. Ends when nothing qualifies
  (*Bags cleaned*) or on Stop.
- **Auto** (off by default, per character): when free slots drop below the target a run starts and
  the **Delete next** prompt appears (also for any run while the page is closed): left-click deletes
  the next stack, right-click stops, Shift-drag moves it. The game does not let an addon delete
  without a click, so Auto never deletes by itself.
- **Report deleted items** (on by default, account): one line in your own chat window for each
  deleted stack, only after the bags confirm it: `[NgcFarm Destroyer] Deleted: [item link] ×20`. Turning it
  off only silences the lines.
- **Include all gray items** (on by default, account): besides the items on your list, all gray
  (poor quality) items qualify too, without adding them to the list. Their quality is read while the
  bags are scanned; an item whose data is not loaded yet is never taken as gray. A gray item that is
  also listed counts once, as its rule (its Keep applies). Unlisted gray items go after the listed
  ones in Manual order (cheapest vendor price first); AH / Vendor order sorts them with the list.
  Off: only the list. It changes only *which* items may go; nothing is deleted without a click.
- **Protect** (next to Add): an item ID that is never deleted or offered, listed or gray.
  Protection wins: protecting a listed item removes its rule, a protected item cannot be added.
  Protected items are shown under the list (*PROTECTED*); **x** removes the protection.
- **Offer to delete cheapest trash when bags are full** (on by default, account): when no bag
  slot is free (see Free slots), one window offers the qualifying stack (same rules as above: list, gray when
  included, never protected, Keep, not locked, counted bags only) with the lowest vendor value
  (price per piece × pieces): icon, name, pieces, value, **Delete** / **Cancel**. Items without a
  loaded vendor price are skipped (never 0). Delete checks the slot, its count, full bags and the
  choice again first; if anything changed the offer is refreshed and nothing else is deleted.
  **Cancel**: no new offer until the bags are not full and fill up again, or **Offer now** /
  `/ngcd trash`. Turning the option off closes the window. Shift-drag moves it.
- **Never destroy** (1.5.0): item IDs never deleted, offered or sold, whatever the list or the gray
  setting says. Add with Protect (next to Add, in the offer window, on the Candidates tab); see and
  remove them on the **Never destroy** tab.
- **Offer window** (1.5.0): Delete, **Next** (skip this stack for the current clean-up only, nothing
  saved; after the last stack the window closes, no loop), Protect, Cancel. A new clean-up forgets
  the skips.
- **Prompt when free bag slots are at or below** (default 0 = full bags): the offer opens when the
  free slots (see Free slots) reach it. Cancel: no automatic prompt until they rose above it
  and dropped again. Offer now / `/ngcd trash` works at any number of free slots.
- **Maximum stack value** (off by default): stacks worth more (vendor price × pieces) are never
  offered or deleted; with the limit on, a stack without a known price is not deleted. Selling
  ignores it.
- **Candidates** tab: what may be deleted now, cheapest stack first (unpriced last): icon, name,
  pieces, value, reason (*Trash*, *Your list* or both), Protect. Selecting a row deletes nothing.
- **Auto-sell eligible items at vendors** (off by default): when a vendor opens, sells the listed
  and (when included) gray items, never Never destroy items, only the pieces above Keep (a stack is
  split into a free ordinary slot, or a specialty-bag slot for a stack from a bag of that kind, when needed; no free slot = skipped, reason in chat). One sale
  at a time, counted when the bags confirm it; failed ones stay in your bags; closing the vendor
  stops it. Chat summary: stacks, pieces, money received. Deleting waits while it sells.
- **History** tab: the last 100 confirmed deletes and, apart, the last 100 sales; Clear history.
  It is only a record: it cannot restore items.
- `/ngcd` opens the page, `/ngcd trash` opens the offer now.

## How deleting works

`DeleteCursorItem` is a restricted function: one item per hardware event. NgcFarm Destroyer calls it
only inside the `OnClick` handler of its own buttons (Clean up / Clean bags now / Delete next on the
page, the Delete next prompt), so a run deletes **one stack per click**, at most every 0.3 s. There
are no keyboard or world-click hooks, no timers delete and no input is simulated. Between clicks
the status shows *Click Delete next*. If the game blocks an action anyway, the run stops (*Blocked
by the game*), nothing is retried, and the chat names the function; the game's message stays.

Slash commands: only the `NGCDESTROYER` key is added to `SlashCmdList`; the global itself is never
assigned (that taints Blizzard's macro handling of non-secure commands such as `/tm`).

Before every delete the bags are scanned again: run still on, free slots, the rule and Keep, the
stack's item, count and slot, its lock, and an empty cursor (also no spell waiting for a target, no
repair mode). The stack is picked up, the cursor is checked to hold that item, then deleted. It is
counted only when the bags show the stack gone; a delete the game refuses puts the stack back, and
three failures in a row stop the run. Bags are read on events (`BAG_UPDATE_DELAYED`,
`ITEM_LOCK_CHANGED` during a run), never every frame.

## Special bags

**Include specialty bag** (1.6.0, account, on when nothing is saved = the 1.5.x behaviour; next to
*Last run*): one switch for the one specialty bag you can wear, a **Reagent Bag**, **Soul Bag** or
**Leatherworking Bag**. On: its free slots count in Free slots, the target (Clean up, Auto) and
*Prompt when free bag slots are at or below*. Off: ordinary bags only. A change repaints the counter
and the threshold at once. It changes nothing about which items may go (list, gray, Never destroy,
Keep, value limit, selling); with it off, a run to the target and the offer skip stacks in that bag,
because deleting them cannot raise Free slots (Clean bags now still takes them).

The bag is known by its type, never by name or slot number: the bag item put on
(`C_Container.ContainerIDToInventoryID` → `GetInventoryItemID` → `GetItemInfoInstant`: class
Container, subclass `Enum.ItemContainerSubclass` Reagent / Soul / Leatherworking), else the bag
family (`GetContainerNumFreeSlots`: 0x4 soul, 0x8 leatherworking). A bag in the Reagent Bag slot of a
type not known yet counts as a specialty bag. Bag ids come from the client (`Enum.BagIndex`).

Its slots take only matching items, and the next loot is not known ahead, so its free slots are
never shown as universal: *Free slots: 19 (16+3) / 3* (ordinary + specialty), and the tooltip names
the bag, its free slots (or *not counted*) and what it takes. Other profession bags and quivers never
count and their stacks are not taken; pieces there still count for Keep. Never the bank, bank bags
or other storage.

## Regular bag slots on the backpack button

**Show regular bag slots above Blizzard counter** (1.7.0, account, off when nothing is saved; next to
*Include specialty bag*): a second number, bright cyan, 3 px bigger than Blizzard's with a thick
outline, in the top right corner of Blizzard's backpack button (`MainMenuBarBackpackButton`; 1.8.1,
1.7.0 put it right above Blizzard's own count at the bottom, `MainMenuBarBackpackButton.FreeSlots`,
shown by the CVar `displayFreeBagSlots`). It is the free slots
of the backpack and regular bags only (`D.RegularBagSpace`): the Reagent Bag slot and any specialty
or profession bag (by type, as above) are always left out, whatever *Include specialty bag* says;
never the bank. Hover the number for its tooltip *Free slots in regular bags*; the frame takes no
clicks. Blizzard's number, its position and its tooltip are never changed. Blizzard's number shown, off or
missing: ours stays in the corner; `?` = the game hid the bag data.

## Baganator (optional)

With Baganator loaded (also later), a corner widget marks the next stack in **red** and the other
qualifying stacks of that item in **orange**, while a run is on or Auto is on. The marks are the
engine's own plan (Keep, order, ordinary bags). Without Baganator nothing changes.

## Saved data

`NgcFarmDB.modules.destroyer` (account): `rules = {{id, keep}}` in manual order, `order`,
`freeSlots`, `report`, `prompt` (prompt position), `trashOffer`, `includeTrash` (both `true` only
when nothing is saved; a saved `false` stays), `protected = {itemID...}` (Never destroy), `trashPos` (offer position), `maxValueOn`, `maxValue`
(copper), `promptSlots`, `autoSell`, `history = {destroyed = {...}, sold = {...}}` (100 each); `chars["Name-Realm"].auto` per character. Runs, queues and slot numbers are never saved.

## Development

- `python3 -m unittest tools/test_destroyer.py` — engine, offer and page with a mocked WoW API (Lua 5.1).
- `python3 -m unittest tools/test_with_ngcfarm.py` — the page inside NgcFarm's own window test harness
  (needs an NgcFarm checkout next to this one, or `$NGCFARM`).
- `python3 tools/make_icon.py <NgcFarm>/curseforge/logo.png` — Media textures.
- `python3 tools/build_release.py` — `release/NgcFarm_Destroyer-<version>.zip`.
