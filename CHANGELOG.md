# Changelog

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
