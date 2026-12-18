# How CX refreshes the inventory across tabs

I reviewed the local CX checkout at `f95ec922` (7 December 2026). Inventory is in [managed/Services/Inventory](../../../references/cx/managed/Services/Inventory), separate from the Alloy renderer. These are CX implementation and self-check findings. They describe the checkout, without implying that this version is installed or that any particular server guarantees its assumptions.

## What stays current

The server streams one backpack page per player. CX keeps a union of observed item IDs behind a window the height of one ordinary page. Tabs and smooth scrolling share that model. A scroll position between pages can show parts of two. A page the player last saw, a page currently trusted by the UI and the server's selected page are three separate states. A cached item can still exist in the engine long after it left the character.

1. **Open.** `InventoryService.cs:164–209` sends open, resets the page state and asks for the current page. If the selected page is unknown or already the one wanted, it selects a different page and immediately selects the wanted page. This avoids relying on a same-page select causing a resend. It never uses close to force normal page changes. Closing can also close a container.
2. **Schedule.** `InventoryModel.cs:36–162` tracks the selected page, outstanding request, per-page freshness, whether the page has ever arrived, the next action's page and an explicit retry. Only one request per grid is outstanding. A retry wins, then an affected page, then the first stale page in view. Tabs have no delay. Scrolling waits for the range of visible pages to settle for 300 ms. Crossing a boundary keeps the overlapping pages fresh. Dropping a non-streamed page from view and returning to it makes it eligible for another read. An unknown blank page displays a loader and refuses drops. A previously seen empty page remains usable while revalidating.
3. **Observe.** `InventoryNative.cs:212–298,416–492` numbers backpack additions and records the latest number by page and item ID. Each frame the window reads current objects again, filtering for local, carried, unequipped items. The inventory digest includes identity, coordinates and quantity, independent of enumeration order. Rebuilding from the local engine does not discover a silent server-side change by itself.
4. **Remove old rows.** A request remembers the current addition counter. A later addition for that page or one second of silence ends CX's wait. CX prunes older IDs whose current repository position is on that page. That catches an item removed by a script without an explicit delete, even if its engine object survived. A missing page terminator matters here. CX assumes a whole page in one update pass. Neither an individual add nor a quiet second proves that every item arrived. A later add can restore an item it temporarily hid.
5. **No periodic sweep.** A stationary window can still show stale off-stream data when a silent external change affects no tracked signal. CX provides a manual refresh limited to once a second. It forgets freshness for both grids, requests the streamed page too, and invalidates labels. Only without a container open does it toggle inventory closed and open for worn slots. See `InventoryWindow.Refresh.cs` and `InventoryService.cs:315–327`.

## What causes another request

| Event | CX response |
|---|---|
| Explicit move or unequip | Prioritize the destination backpack page. |
| Take or put | Touch the source and the destination in their respective grids. Invalidate other relevant loot pages. |
| Automatic placement | Touch the source and invalidate other possible destinations. No local guess about the server's chosen slot. |
| Split, merge, use, radial menu, aim or target | Focus the affected item and mark other backpack pages stale. A split result may be on a different page. |
| Buy, sell or drop | A purchase can change other pages. A specified purchase cell gets priority. Dropping touches the source. Stock sales also mark the item pending. |
| Gold, carried weight or equipment IDs change | Invalidate non-streamed pages. An equipment change can force a fresh read of the visible idle streamed page too. The first observation only records a baseline. |
| Loot changes or a modal closes | Invalidate backpack freshness, even if weight is unchanged. |
| Move-like operation still unresolved after three seconds | Ask for the source grid page again when the source item is still there. A send alone never establishes success. |

`InventoryWindow.cs:343–379,774–865`, `InventoryModel.cs:262–285`, `InventoryService.cs:251–311,416–438` and `InventoryService.Gold.cs:116–129` contain these decisions. Pending state holds the source ID, grid or slot, cell and stack. The UI can show a temporary position and reject a repeat drag. The overlay ends on a source change, disappearance or timeout. This temporary styling is separate from a stale ID erroneously retained in the grid.

**Containers have independent evidence.** `InventoryNative.cs:308–326,502–576` associates the container page notification with the opening's object and grid page, ignoring the initial hide/show pair. Missing cells are evidence of departure only on a fresh, currently streamed grid without a request outstanding. An object that vanished or is no longer in the container can be dropped sooner. Single-page loot can settle on contents or the quiet interval. Multipage placeables turn via the shortest wrapped sequence and retry after five seconds. Take All waits for the previous source to leave the same opening before continuing. See `InventoryService.cs:350–375` and `InventoryWindow.Loot.cs:171–221`.

CX's own offline examples in `BagRefresh.SelfCheck.cs` and `PageRetry.SelfCheck.cs` specifically exercise returning to a page with zero weight change, two overlapping pages, loot changes, cross-page split, loadout swaps, unanswered moves and manual refresh. These are useful cases for our tests. They are not packet captures.

## What the NWN protocol lets us establish

The local stock mappings in [inventory_input.js](../../../src/inventory_input.js#L23), [inventory_gui.js](../../../src/inventory_gui.js#L38) and [the stock panel analysis](../stock-render-tree/inventory-page-population.md) agree on one selected page. The server ignores a same-page selection. Changing panel clears the previous update list. The stock client resets its single displayed grid and retains canonical game objects. The stock client and CX have different UI lifetimes.

[The decoder](../../../src/network_object_updates.js#L62) distinguishes backpack add and move with coordinates, quantity update and delete by ID. The primary repository is `R`, equipment `I`, and the container `C`. Lowercase equivalents belong to a separate window. The container or merchant page notification is not a backpack completion. No backpack request sequence, item count or final-page marker exists in these decoded records. An object update being decoded completely only guarantees that the individual message parsed. It cannot label an arbitrary later message as the last fragment of a requested page.

[The recorded offline example](inventory_recorded_use_check.mjs) exercises an opening, use and reopen of page zero. With the old retained grid, a consumed stack survived in a five-row display. Clearing visible membership before opening left the four recorded rows and preserved the stack changes from three to two to one. There was no explicit delete for the consumed stack. The recording does not exercise a six-page view that stays open.

## Gaps in the rewrite at review time

- [Session](../../../electron/network_game_session.mjs) clears backpack display membership on a new combined opening and queues six page selections. Any matching row with a Y coordinate can end the wait. The 750 ms timeout has no empty-page evidence. The sweep finishes with the last requested page as the tracked page. Previously received rows survive later scans.
- [World state](../../../src/network_world.js#L606) updates existing rows by ID, removes explicit deletes and moves ownership between grids. A new ID in an old cell does not revoke a different ID. A move after clearing can update canonical coordinates without redisclosing the row.
- [UI](../../systems/native_inventory.gd) builds the combined inventory from all available rows. The scroll mask controls icon submission. Scrolling while the window stays open does not ask the server to renew those rows. A fresh opening ID protects against using a previous opening's display. That guard does not prove every page has arrived.
- Combined search uses local known items. The ordinary tab search has its own probe and restoration path. Sending a search request while a container is open can interfere with its selected grid. Existing checks separate these cases.
- The host serializes normal commands. Closing or replacing the window can interrupt a combined scan. A maintenance scan must avoid superseding an explicit user request, blocking item commands for a six-page sweep, or running after an owner, area or mode change.
- The item-action path checks membership and handles changes while selecting a page. The separate native host item-use branch calls generic object use. A UI check can go stale in the queue. A container receipt and a backpack coordinate bind different lifetimes.
