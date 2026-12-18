# CX inventory across tabs and scrolling

Source review for NWNAnalog, 17 December 2026. The local [CX checkout](../../../references/cx) is on `main` at `f95ec922`, dated 7 December. The inventory code is under `managed/Services/Inventory`. The word Alloy here refers to the inventory running alongside that renderer. The scheduling, input and native calls belong to the CX inventory service. The checkout is an ignored reference. Links into it require the local copy.

**The important difference is how CX handles information it might have missed.** Only one backpack page is being sent by the server at a time. CX keeps the previously seen IDs and checks the current engine objects on every draw. It separately asks the server to send a page again when the view or an action makes the previous answer unreliable. That second step can eliminate an item even when its local object still claims the player owns it. A local redraw or a name search alone cannot do that.

## Reading guide

| Notes | Questions covered |
|---|---|
| [Page scheduling, receipt and invalidation](alloy-inventory-refresh.md) | What arrives, how a request is chosen, when old rows leave, and where evidence is ambiguous |
| [Controls and interaction](alloy-inventory-interaction.md) | What is visible and clickable, placement, scrolling, drag, search, modifiers, policy and focus |
| [Actions and transport](alloy-inventory-operations.md) | How an action reaches stock, source and destination, pending state, equipment, containers, gold and stores |
| [Icons and drawing](alloy-inventory-rendering.md) | Which part of the inventory owns a pixel, how models are built and how stale presentation differs from stale data |

## Lifecycle and ownership

The inventory branch of [InventoryService.cs](../../../references/cx/managed/Services/Inventory/InventoryService.cs#L56) has several independent lifetimes.

1. **Registration.** The service declares settings, registers a guarded self-check group and resolves the engine layout and function map. `InventoryNative.Attach` installs visibility, toggle, key, level-up, possession and container-page hooks, then chains repository, multi-box and equip callbacks. The success predicate at `InventoryNative.cs:106–109` checks the main hooks. It does not explicitly include the multi-box chain in that predicate. Failure returns before the managed window is armed. The existing panel retains the visible role.
2. **Bindings.** Initialization connects action dispatch, item names, the target cursor, store pricing and dragging, engine dragging, target coverage and policy keys. It creates the inventory and gold windows, registers frame-start model building at priority 50, defers the initial font pair when enabled and finally marks the service ready. Settings default to the stock panel. The chosen CX page style defaults to scrolling when enabled. There is no third CX option showing all six grids simultaneously. NWNAnalog's six-page overview needs its own visibility policy.
3. **Whose window opens.** The service takes the player's panel only when ready and enabled, and only for the controlled player or the invalid-owner sentinel. A different panel or creature yields to stock without sending a duplicate status change. A container can cause the initial player panel show before its container flag is set. An inventory key press makes a second open a toggle. A repeated non-key show leaves the open window alone. The native toggle hook also accounts for Windows inlining, a visible stock panel, level-up and the ruleset's refusal for a possessed familiar. See `InventoryNative.cs:124–200` and `InventoryService.cs:131–162`.
4. **Owner binding.** CX assigns the controlled creature to the hidden stock panel's shown-object field before asking for contents. Stock repository adds use this value for possession. A forgotten owner makes otherwise valid items fail the next local filter. The service aborts an outstanding equipment warm-up, arms the skin, restores saved placement or schedules centering, shows the remembered page, adopts the owner, refreshes labels, sends open, resets page knowledge and asks for the page. See `InventoryNative.cs:202–210` and `InventoryService.cs:164–189`.
5. **Visibility and teardown.** Hide releases press, drag, title movement, scrolling, search focus, tooltip, Take All and store hover. It keeps the query, remembered items and pending records in the reviewed code. The service synchronizes keyboard capture, closes a live container if still in game, and sends inventory close only when asked to notify. A level-up or familiar possession closes first. Changing the master setting defers the close to the next draw to avoid a network send from the inbound policy handler. Outside the module it resets worn warm-up, label state and barter membership. The observed reset path does not simply wipe every ID, counter and cached item. See `InventoryWindow.cs:145–154`, `InventoryService.cs:211–218,408–416`, `InventoryNative.cs:660–661`.

### Closed-window equipment warm-up

`WornWarmup.cs:11–61`, `InventoryService.cs:378–405` and `InventoryNative.cs:271–275` describe an independent one-shot state machine. CX expects stock to suppress equipment data while a container is open. The hidden panel can be used to populate slots in advance. It needs a valid player creature, connection and idle panel, an enabled service, no visible stock inventory or container and no familiar restriction.

| State or event | Response |
|---|---|
| Idle and eligible | Snapshot equip and backpack counters, adopt the player, send inventory open without showing the CX window |
| First counter advance or one second elapsed | Mark worn data sent, send close and enter done |
| User opens the inventory | Abort the warm-up and leave the connection open for the real window |
| Container, visible inventory or lost game while awaiting | Cancel without a closing packet that could interfere with a real window |
| Eligibility lost while the panel is still safely idle | Cancel and close the temporary opening |
| Already marked sent | Enter done and close an outstanding warm-up only if still safe |
| Module exit | Reset the one-shot state and worn flag |

A backpack addition or a timeout is only a proxy for equipment readiness. This is a description of CX behavior, not evidence that all slots arrived. It should never be used as a reason to close an active loot window. A regular draw without loot also marks the worn state sent.

## Where the data comes from

- `InventoryNative.cs:212–264` observes incoming adds before chaining to stock. A real backpack add advances a monotonic local counter, stamps the item and page and removes the ID from the barter set. An ordinary non-backpack box can seed an ID with stamp zero without overwriting a backpack stamp. A barter add is tracked separately. The watch list limit is four times the 512-item backpack model cap. CX logs capacity overflow once. A counter is local evidence of observing an add, never a server transaction number.
- `InventoryNative.cs:397–465` reads the current player and creature. A missing app or creature sets the bag count to zero and exits that fill. Missing item objects and items now inside containers leave the watch list. A different possessor skips the row but can leave its ID watched. A worn or bartered ID stays out of the backpack. This distinction lets an existing object return to the backpack later. Coordinates, quantity, item flags and footprints are read again, subject to the model cap. There is no permanent per-page copy of a completed icon being treated as proof of ownership.
- `InventoryNative.cs:467–492,614–642` reads slot boxes first, falling back to the creature slot by mask bit if the box is empty. Equipped items use negative grid positions. The item record includes stack, base type, native ghost, usability, identification, occupied width and height (at least one), allowed slots, stacking, containment and active cast-spell property 15. The UI converts bottom-up wire coordinates to the top of the occupied rectangle within each page. The same transformation reverses it.
- Backpack and loot each sum a mixed contribution for each ID, cell and stack. Reordering alone does not change this value. The model increments its epoch on a digest change. Loot also changes epoch at reset and on page arrivals. Search caches its last query and these two epochs. The search key has no independent name-only or equipment-only revision. A rename or an isolated slot change can leave the search dim set unchanged until another input changes. A digest is an invalidation aid, never an ownership check.
- `InventoryLabelState.cs:8–53` and `InventoryNative.cs:644–703` cache a different set of inputs for AC and maximum weight. Creature ID, availability of stats, armor class, strength and the two Expertise flags control when stock character data is recomputed. Force on open, explicit refresh and module reset invalidate the labels. Missing panel or creature defers the read. The stock text supplies localization and encumbrance formatting. The separate current gold and carried weight fields are read every fill. Item names are resolved on demand with the native identified-name logic.

## Exact order in an open frame

| Stage | Consequence |
|---|---|
| Frame start, `InventoryService.cs:331–348` | Up to four new icon models across equipment, backpack and loot using the current model. A newly arrived item can have data before its model exists. |
| Module, window, game and settings checks | Reset as needed, warm up when closed, close on game loss or deferred disable. Relayout on viewport, settings, scale or policy change. No font atlas means the open draw returns before model filling. |
| Modal edge and fill | Dismissing a stock modal invalidates other backpack pages. Read the live backpack and worn slots, then the loot grid. Relayout when loot visibility changes. |
| Equipment callback counter | When the bag is idle, a changed equip counter can force even a currently selected visible page to be requested again. While the bag waits, that comparison stays pending. |
| Bag stream, loot stream | Resolve arrivals and plan the next request independently for each grid. Backpack pruning changes the watched IDs after fill. A pruned ID can therefore survive in the current frame's model until the next fill. |
| Pending overlay and tick | Overlay unresolved actions on fresh data. Observe gold, weight, worn IDs and loot changes. Advance Take All and scroll position. A stale mark raised here is consumed by a subsequent scheduling pass. |
| Labels, search, drawing and overlay | Recompute invalidated text and matches, build clipped UI batches, interleave icons and text, render tooltip and drag feedback. |

See `InventoryService.cs:408–492` and `InventoryWindow.cs:343–384,844–895`. The page range is based on the current scrolled position, not the eventual target of a wheel event. A stationary, unchanged range has no periodic server poll.

## Why this logic exists

The local CX Git history separates problems that look similar on screen.

| Source change | What it addresses |
|---|---|
| `7144fe1d` (#449) | A container opened first could leave worn slots unknown. Weight, gold and equipment changes reveal a reason to check non-streamed pages. |
| `167de650` (#483) | A one-shot worn-slot warm-up deals with first-container loading indicators. |
| `e1584f78` (#503) | AC and maximum-weight labels have their own invalidation key. |
| `267e9376` (#544) | Occupied container drops can spill to another free cell, making a local destination guess unreliable. |
| `38f6b833` (#547) | An already-seen page is distinct from a fresh page. Scrolling back, container changes and actions can invalidate pages without any weight change. |
| `a76dd0dd` (#551) | Barter offers are excluded, both loot directions invalidate other container pages, and equipment changes can force a reread of the streamed backpack page. |

### Reproducible evidence

Run `pwsh -NoProfile -File godot-client/tools/native_parity/alloy_inventory_model_check.ps1` from the repository root with the reference checkout in place. It compiles the unchanged CX `InventoryModel.cs` in memory and drives it with supplied logical timestamps. In this review all 19 checks passed, including 216 legal height and row round trips on the two grids. There is no real-time wait, network connection or game process. The test reaches the actual model methods. It does not run CX hooks, its renderer or a live server.

| Simulated input | Model observation |
|---|---|
| Ask page 0, then receive page 1 | The wait for 0 survives. |
| After 0 arrives, expand the visible range from 0 to 0–1 | Nothing through 299 ms, request 1 at 300 ms. |
| Keep 0–1 visible once both arrive | Still no further request even after a long simulated idle interval. |
| Drop 0 from view with 1 selected, then reveal 0 again | 0 is stale, a previously arrived empty 0 remains usable, and 0 is requested after dwell. |
| While 0 is stale, focus 4 and force 1 | 1 wins, followed by 4. Asking never creates two outstanding pages on the same grid. |
| Replace the container while awaiting a page | The new object starts on grid page 0, without the old page history or wait. |

CX's own `BagRefreshApprovedExamples.cs` uses a deterministic server stand-in. `BagRefresh.SelfCheck.cs` exercises unchanged-weight and cross-tab changes. `PageRetry.SelfCheck.cs` exercises retries and the explicit refresh control. `InventoryWindow.StockActs.SelfCheck.cs` groups the stock gestures, barter, shop, loot, targeting and Take All examples. Worn-slot and store-highlight fixtures, label and warm-up checks, the broader `InventoryWindow.SelfCheck.cs` and `GoldPrompt` cover the other subsystems. Outside the directory, `managed/Ui/AboveNuiApprovedExamples.cs`, `EscOrderApprovedExamples.cs` and `PopupBandApprovedExamples.cs` exercise layer and focus interactions. `tools/live/inventory_*_regression.sh` contains separate client harnesses, including grid, key, chest, split, store, Take All and targeting. Those harnesses were inspected as test references and were not run on the user's game.

## Consequences for NWNAnalog

The most direct failure case is a player leaving a tab, consuming or storing a zero-weight item, and scrolling back. A stable local object and unchanged weight give no evidence either way. The return itself must trigger a page read. An action whose outcome can land on an arbitrary page must invalidate other visible pages too, even without a scroll. Compare occupied cells and quantities using item identity, raw coordinates and the current owner. Keep the displayed inventory separate from the object registry. Never send an item action solely because the registry still contains that item.

The local stock server decompilation at `backups/animations/native-inventory-panel-decompile-v1.txt:23–28` (`0x1404beb40`) and the [client trace](../stock-render-tree/inventory-page-population.md) support changed-page selection. A second identical select can be ignored. Switching away and back can force a repeat read without closing an open corpse. A reply can still be delayed, split or silent. A safe implementation must bound its wait, distinguish an unresolved page from a confirmed item deletion, preserve late additions and protect unrelated pages. The host must carry area, owner and opening identity through any delayed work. The native client has one displayed page and CX has one viewport. Their timing and layout do not define a six-page overview.

The reference also has limits worth retaining in the test plan. Action focus and forced retry each have a single slot, so rapid touches can overwrite an earlier one. A matching add is only evidence for the observed item. CX's page stamps cannot distinguish a delayed same-page reply belonging to a different request. A container close and immediate reopen of the same ID can evade an ID-only comparison if the closed state was never sampled. Search, carried-state hashes and the current engine object cannot certify that every non-streamed page is correct. No claim of universal freshness follows from these checks.

## What changed after the review

The native inventory UI now uses [a per-window page scheduler](../../systems/native_backpack_refresh.gd). [The owner](../../systems/native_inventory.gd) starts it on the first visible backpack page. All shows six pages, so it eventually asks for all six. The continuous view uses the actual clipping mask from [the overview](../../systems/inventory_backpack_overview.gd). It can span multiple pages. A query can still ask for names outside the viewport, preserving NWNAnalog's global search.

- Changing the visible range starts a 300 ms dwell. Crossing quickly over an intermediate page no longer schedules a read of that page. A page present on both sides of a scroll need not be fetched twice. Returning to an off-stream page asks again without needing a change in weight.
- An explicit source or destination, split or merge operand receives priority. Unknown placement can invalidate all other pages. Weight in tenths, gold, worn slot IDs, the current container, receipt, page count, loot cells and stacks provide additional invalidation signals. Signals are coalesced. The scheduler defers maintenance while a drag, Take All or barter is in progress. A matching command ID releases one pending page request. This is a scheduling acknowledgement only.
- [The session](../../../electron/network_game_session.mjs) now supports one-page combined requests through [the host](../native-session-host.cjs). Same-page and unknown selections take an intermediate step. The window stays open. The unflagged full-range transport entry remains for older callers. Ordinary tabs with search retain other pages within the opening. When a previous tab has known rows, both revisiting it and probing it for search now use the same reconciliation rule. Search still restores the visible panel. A fresh ordinary opening clears prior backpack membership before sending, including with search enabled. A repeated ordinary open or click on an already selected tab switches away and back to force disclosure after clearing. A real close followed by an open can rely on the stock status change.
- A page request records the old displayed IDs and raw cells. A complete add for the requested page can finish immediately when all expected IDs are accounted for. When IDs are missing, the session waits through the one-second response window to allow additional updates. An update or move protects the corresponding item. Pruning requires a complete matching add, no undecodable update during the wait, a current opening, and no intervening change to that item's coordinates. Only display membership is removed. Other pages, equipment, loot and canonical items survive.
- [Issued commands](inventory_selection_lifetime_check.gd) carry the original channel, owner, absolute coordinates or equipped slot, stack count and applicable loot opening. Merges carry both sides. The [dispatch checks](inventory_selection_lifetime_check.mjs) run again after any asynchronous panel change. A conflicting ID in the same cell prevents use. An intentional cross-page backpack drag can finish after switching ordinary pages if its original owner and position still match. A combined bag-open action also carries the raw cell for the session to recheck at dispatch. A queued action cannot rely solely on a still-live item object after a move. The [bag command checks](inventory_item_use_check.mjs) exercise both valid and retired selections. Targeted powers take a separate route through the game desktop. The accepted dispatch now carries its item ID to the scheduler, so it can renew the affected page. Dispatch is not proof that a charge was spent.

- The owner retains an accepted drop or transfer to a different destination until the old source changes. The [vanilla packet check](inventory_transfer_replay.mjs) covers drop, pickup, equip and both directions of a container transfer. For equip, the attached owner can change before the backpack row disappears. Both drawing and command validation exclude the attached item from the backpack while keeping stock cache values intact. A rejected local command releases only the corresponding pending request. A newer tab choice can now cancel a pending search observation before its restore.

- Scripted inventory changes can arrive after an item power has finished opening a dialogue. The rewrite now coalesces native acquisition and loss feedback for 300 ms after the last event. The [bulk action checks](inventory_bulk_refresh_check.gd) cover successive notifications, simultaneous visible pages, ordinary tabs, interrupted reads and stale areas. This extra invalidation is specific to NWNAnalog. See the [Scroll Case evidence](gameplay-correctness-20261217.md#scroll-case-and-bulk-item-messages).

### Evidence and remaining risks

The [owner and scheduling fixture](inventory_refresh_check.gd) covers retries, changed pages, scrolling, overlap and action priority. [Transport cases](inventory_combined_refresh_check.mjs) exercise incomplete, silent, duplicate and delayed replies, explicit updates, cancellation and unrelated pages with mocked timers. The [recorded item-use check](inventory_recorded_use_check.mjs) also tries a simulated in-place read using the final rows of the real reopen. Both the fixed reopen and the simulated return end at four rows with the consumed ID absent. The original retained display ends at five. This checks the client against known input. It does not demonstrate that a live server sends identical rows on an in-place read.

A wholly silent page cannot establish that its last item left. The rewrite conservatively retains earlier rows on silence or an incomplete update. This diverges from CX's quiet-time eviction. A fully decoded fragment followed by another beyond the response window can still cause temporary disappearance. A later add restores the item. No local counter can prove the age of a same-area packet. Check actual server delivery before tightening these assumptions.

CX stamps a slot before calling native equip. The stock equipment path in the saved Ghidra evidence reads the cached GUI slot at `0x14079f523` and `0x14079f927`. The equip call at `0x14079f54d` updates the creature and owner, while a matching unequip clears the GUI slot at `0x14079f99b`. The CX stamp is an extension. The rewrite deliberately retains the stock distinction. See [the equipment order fixture](inventory_equip_order_check.mjs).
