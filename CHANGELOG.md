# Changelog

## 1.8.2 (2026-12-21)
- Clearer texts: page title *DESTROYER* (was *NGCDESTROYER*); *Offer when free slots are at or below*
  (was *Prompt when free bag slots...*, the same word as the clean-up offer); *Regular bag slots on the
  backpack button* (since 1.8.1 the number is in its corner, not above Blizzard's); "regular bags"
  everywhere instead of "ordinary bags"; shorter Auto and gray-items tooltips; shorter TOC note.
  No behaviour changes.

## 1.8.1 (2026-12-20)
- Regular bag slots counter (1.7.0) easier to read: moved to the **top right corner** of the backpack
  button (Blizzard's number stays at the bottom), bright cyan, 3 px bigger than Blizzard's font, thick
  outline and shadow. Same place whether Blizzard's number is shown or not.

## 1.8.0 (2026-12-20)
- **Renamed to NgcFarm Destroyer** (addon folder and TOC `NgcFarm_Destroyer`, like the other NgcFarm
  modules). Title *NgcFarm Destroyer*; *Destroyer* in the NgcFarm module menu; chat lines start with
  *[NgcFarm Destroyer]*. Settings stay where they were (NgcFarmDB.modules.destroyer): nothing to move.
- Install: remove the old `NgcDestroyer` folder from AddOns (the NGC updater moves it to its backups),
  otherwise both would load. Slash command `/ngcd` unchanged.
- MIT license (LICENSE) and a GitHub release built for every commit on main.

## 1.7.0 (2026-12-20)
- **Show regular bag slots above Blizzard counter** (account; off when nothing is saved, so the bag
  button looks as before; a saved choice is kept; next to *Include specialty bag*): a second number on
  Blizzard's backpack button, right above Blizzard's own free-slot count *(24)*. It counts free slots of
  the backpack and regular bags only, never the Reagent Bag, Soul Bag, Leatherworking Bag or any other
  specialty bag (by bag type, whatever *Include specialty bag* says), never the bank.
- Light blue, no brackets, own tooltip *Free slots in regular bags* on the number itself; it takes no
  clicks (clicks, drags and dropped items reach the button). Blizzard's counter and tooltip are not
  touched. A child of the button, so the bag bar size, UI scale and resolution apply to it.
- Updates on bag contents, a bag put on / swapped / taken off, entering the world and /reload, UI
  scale, resolution, Edit Mode layout and Blizzard's counter turned on or off (CVar
  displayFreeBagSlots). Blizzard's number off or missing: ours still shows where it would be.
  Switched off: our number is hidden.

## 1.6.0 (2026-12-17)
- **Include specialty bag** switch (account; on when nothing is saved, so the 1.5.x behaviour stays;
  a saved choice is kept): one switch for the Reagent Bag, Soul Bag and Leatherworking Bag. On: its
  free slots count in Free slots, the target and the offer threshold; off: ordinary bags only. A change
  refreshes the counter and the threshold at once. Never the bank.
- The bag is recognised by its type (bag item class/subclass, else bag family), not by name or slot.
- Free slots shows the split when the bag counts, e.g. *19 (16+3) / 3*; the tooltip names the bag and
  what it takes (its slots do not take any loot).
- Unchanged: which items qualify, Never destroy, Keep, value limit, selling. With the switch off, a
  run to the target and the offer skip stacks in the specialty bag (deleting them cannot raise Free
  slots); Clean bags now and Candidates as before.

## 1.5.2 (2026-12-10)
- Shorter Auto tooltip (two lines). Other tooltips were already short.

## 1.5.1 (2026-12-10)
- **Reagent Bag counts** (replaces the earlier ordinary-bags-only rule): free slots = backpack +
  ordinary bags + Reagent Bag, one sum (D.Scan) for Free slots / Clean up / Auto, **Prompt when free
  bag slots are at or below**, the offer, the Delete next prompt and the page. Example: ordinary
  bags full + 3 free in the Reagent Bag = 3 free; at threshold 0 no offer opens.
- Stacks in the Reagent Bag are candidates for deleting, the offer and selling, with every rule
  (Never destroy, your list, gray items, Keep, Maximum stack value).
- Bag ids from the client: `Enum.BagIndex.ReagentBag` (+ `NumReagentBagSlots`), backpack/bags from
  `Enum.BagIndex` / `NumBagSlots`; the old loop read `NUM_BAG_SLOTS + i` and treated the Reagent
  Bag as a special bag. Never the bank. Profession and soul bags still do not count.
- The counter follows bag changes, a bag put on, swapped or taken off (`BAG_CONTAINER_UPDATE`).
- Free slots tooltip: sum, then Ordinary bags / Reagent Bag (or *none*).
- Keep split when selling: an ordinary slot first, a Reagent Bag slot only for a stack from it.

## 1.5.0 (2026-12-07)
Stage 1 (protection, Next, preview):
- **Never destroy** list (item IDs): wins over your list and over gray items for deleting, the
  offer and Auto-sell. Protect next to Add, in the offer window and on the Candidates tab; the
  **Never destroy** tab lists them, **x** removes one.
- Offer window: **Next** skips the offered stack for this clean-up only (nothing saved, no loop:
  after the last one the window closes); a new clean-up (a new drop to the threshold or Offer now)
  forgets the skips. **Protect** refreshes the offer. The window shows why a stack qualifies.
- **Candidates** tab: icon, name, pieces, stack value, reason (*Trash*, *Your list* or both, an item
  that is both listed once), Protect; cheapest stack first, unpriced last; refreshed on bag
  changes. Selecting a row deletes nothing.
Stage 2 (value limit, threshold):
- **Maximum stack value** (switch off by default + a money box): stacks worth more (vendor price ×
  pieces) are never offered or deleted (Clean up, Auto, Clean bags now, offer); a stack without a
  known price is not deleted while the limit is on. Selling ignores it.
- **Prompt when free bag slots are at or below** (default 0 = full bags): ordinary bags only (1.5.1: + Reagent Bag).
  Cancel waits until the free slots rose above it and dropped again; Offer now works at any time.
Stage 3 (Keep, selling, history):
- Keep: only whole stacks that leave Keep pieces are deleted (unchanged), also for a gray item on
  the list; selling sells only the surplus and splits a stack into a free ordinary slot when it
  must (no free slot: skipped, with the reason in chat).
- **Auto-sell eligible items at vendors** (off by default): on MERCHANT_SHOW sells listed and
  (when included) gray items, never Never destroy items, Keep surplus only; one sale at a time,
  counted when the bags confirm it; never while a delete waits or the cursor holds something;
  nothing is deleted meanwhile; failed sales stay in your bags (no retry loop); the vendor closing
  stops it. One chat summary: stacks, pieces, money received.
- **History** tab: the last 100 confirmed deletes and, apart, the last 100 sales (date, name, ID,
  pieces, value when known); Clear history. A record only: it cannot restore items.
- Tabs on the page: Your list, Candidates, Never destroy, History.

## 1.4.0 (2026-12-06)
- **Include all gray items** (setting, on by default; a saved off stays off): besides the items on
  your list, gray (poor quality) items qualify for Clean up, Clean bags now, Auto and the offer,
  without being written into the list. Quality is read while scanning; unknown item data is never
  gray. A listed gray item counts once (its rule and Keep). Off: only the list.
- **Protect**: item IDs that are never deleted or offered (wins over the list and over gray).
- One qualification (`D.Qualify`: protected → list → gray) for every place that picks a stack,
  also the re-check right before each delete.
- **Offer to delete cheapest trash when bags are full** (setting, on by default): when the ordinary
  bags are full (free space in special bags does not count), one window offers the qualifying
  stack with the lowest vendor value (price × pieces) with Delete / Cancel. Nothing is deleted
  without the Delete click; slot, count, full bags and the choice are checked again first and a
  changed state refreshes the offer. Unloaded prices are skipped, never 0. Cancel waits for the
  next fill-up or Offer now / `/ngcd trash`. Turning it off closes the window.
- Fix: the Delete next prompt showed a wrong count (×2) after the item name.
- Tests updated for 1.3.0's click-only deleting and extended (62 cases).

## 1.3.0 (2026-12-04)
- Fix: "NgcDestroyer has been blocked from an action only available to the Blizzard UI" when
  clicking a macro button such as RestedXP's Active Targets (`/cleartarget`, `/targetexact`,
  `/tm`). `UI.lua` assigned the global `SlashCmdList` (`SlashCmdList = SlashCmdList or {}`); that
  write tainted the variable, and Blizzard's macro code reads it for every non-secure slash command
  (`/tm` → `ChatFrameUtil.ImportAllListsToHash`), so the protected `SetRaidTarget` ran tainted and
  was blocked in NgcDestroyer's name. Now only the `NGCDESTROYER` key is added.
- Deleting only on a direct click of NgcDestroyer's own buttons: `DeleteCursorItem` is restricted
  (one item per hardware event). The global keyboard frame (`NgcDestroyerInput`, propagated key
  presses), the `WorldFrame` OnMouseDown hook and the page OnMouseDown hook are gone.
- Clean up / Clean bags now: each click deletes one stack; while the run is on the button reads
  **Delete next**. Clean up still ends at Free slots, Clean bags now ignores it; Keep and the
  order are unchanged.
- Auto: when free slots drop below the target the run starts and a **Delete next** prompt appears
  (when the NgcFarm page is closed; also for Clean up runs): left-click deletes the next stack,
  right-click stops, Shift-drag moves it (position saved). One chat line says what to click.
- If the game blocks an action of NgcDestroyer anyway (`ADDON_ACTION_FORBIDDEN` /
  `ADDON_ACTION_BLOCKED`), the run stops at once (status *Blocked by the game*), nothing is
  retried, and the chat names the blocked function. The game's own message is not hidden.

## 1.2.0 (2026-12-04)
- Shortcut for NgcFarm 3.4's session window ("Destroyer — Open bag cleanup"): opens this page only,
  never Clean up or a deletion. TOC fields `X-NgcFarm-Module: destroyer`, `X-NgcFarm-Name`,
  `X-NgcFarm-Action` (older NgcFarm versions ignore them).

## 1.1.0 (2026-12-04)
- AH price / Vendor price: items without a price go first, then the cheapest (stable order between
  unpriced items and at equal prices). A vendor price of 0 counts as no price and shows "—".
- The list shows the deleting order: a red bar on the next item, items Keep (or ordinary bags) leave
  nothing of are dimmed; the Baganator marks follow the same plan.
- New "Clean bags now": deletes every qualifying listed stack whatever Free slots says, Keep always
  holds; same run, checks and one-stack-per-input as Clean up; ends when nothing qualifies (Bags
  cleaned) or on Stop. Free slots and Auto stay as they are. Reported in chat like the others.
- Last run line names the mode (Clean up, Auto, Clean bags now).

## 1.0.0 (2026-12-04)
- First version: NgcFarm module page (Modules → NgcDestroyer) with its own icon.
- Rules by item ID (drop, Shift-click link, item ID; a duplicate selects the listed item), Keep per item,
  order Manual / AH price / Vendor price (NgcFarm prices), Free slots target.
- One engine for Clean up and Auto (per character): one stack per real key press or click, at most every
  0.3 s, every check repeated before each delete, deletes counted when the bags confirm them.
- Ordinary bags only for the target; special bags shown in the tooltip; Keep counts all carried bags.
- Optional Baganator marks (next = red, same item = orange).
- Report deleted items (on by default): `[NgcDestroyer] Deleted: [item link] ×N` in your own chat window,
  once per stack, only after the bags confirm the delete.
