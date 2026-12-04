# Changelog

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
