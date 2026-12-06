# Changelog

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
