# CX inventory operations and transport

This is a source review for NWNAnalog issues #2, #6, #8 and #9. It records what the local CX reference at `f95ec922` (see [the refresh review](alloy-inventory-refresh.md)) actually asks the engine to do, how it recognizes the result, and what can be compared with the rewrite. No code, tests or client runs are part of this review. The operation owner is `references/cx/managed/Services/Inventory`. Alloy provides UI infrastructure. Reading the renderer alone misses the inventory state machine.

All unqualified C# filenames below are relative to that directory. Line numbers refer to the local snapshot. Engine names are the names CX uses at its bindings. A native address in a CX comment is a lead for a build-specific check. This review makes no new claim of installed-binary or live-server verification. A request, successful local call, visible ghost, inferred arrival and confirmed ownership change are five different observations.

[Activation](#activation-and-the-hidden-stock-panel) · [Gestures](#gesture-to-operation) · [Dispatch](#dispatch-and-message-arguments) · [Policy and opcodes](#server-policy-and-transport-index) · [External drops](#store-barter-quickbar-and-the-world) · [Gold](#gold) · [Refresh and confirmation](#what-is-refreshed-and-when) · [Take All](#take-all) · [NWNAnalog comparison](#direct-comparison-with-nwnanalog) · [Self-checks](#what-cxs-offline-checks-actually-exercise)

## The boundaries that matter

| Boundary | Who owns it | What can be concluded |
| --- | --- | --- |
| Click, drag or key | `InventoryWindow.cs:11–29,387–744` and `InventoryWindow.Loot.cs:63–149,165–239` | Hit testing and source type produce an `InvAction`, a local operation, a refusal or no action. The window knows the global display row and the grabbed cell. |
| Route and send | `InventoryService.cs:248–327`, `InventoryService.Gold.cs:53–150`, `InventoryNative.cs:705–1044` | Policies may deny, delegate or use the native sender. Sender wrappers generally return void. They cannot establish that the server accepted the operation. |
| Known objects | `InventoryNative.cs:228–325,392–492,494–576` | CX records IDs, resolves them against the live engine and copies the current values each frame. Equipment, backpack and open loot have distinct sources. |
| Streamed pages | `InventoryModel.cs:36–162`, `InventoryService.cs:180–209,350–375` | One request per grid is in flight. Page freshness and whether a page has ever been seen are distinct. A page change has a different purpose from moving an item. |
| Presentation while waiting | `InventoryWindow.cs:774–865` | A small list overlays ghost state on the latest copy. It can prevent another drag. It cannot prove the item moved. |
| Visible result | `InventoryService.cs:332–348,408–481` | The service builds icon models, copies each grid, handles streams and pending state, then emits clipped icons. A record can exist despite an invisible icon. |

## Activation and the hidden stock panel

`InventoryService.cs:56–119,131–161` registers the self-checks and attaches the engine hooks. Failure to attach leaves stock in control. `InventoryNative.cs:90–109` installs the multi-invbox chain in addition to the ordinary invbox chain, but the final `_ready` expression explicitly checks only the ordinary add slot. Do not infer that every optional entry point is present just because inventory attached.

| Entry or transition | CX operation | Source |
| --- | --- | --- |
| Player visibility request | Intercept only when ready, enabled, on the player's panel and for the player or INVALID. Container opening initially shows the player panel. Other stock shows make CX yield without a second inventory status notification, then call the original. | `InventoryNative.cs:124–138`, `InventoryService.cs:138–162` |
| Inventory key versus engine show | The inventory-button hook brackets the original with a key flag. A toggle on the eligible hidden panel uses the flag as `notify`. A second notifying show closes the open CX window. A repeated non-notifying show leaves it open. A shown stock panel or refused familiar uses stock. | `InventoryNative.cs:140–163,190–200`, `InventoryService.cs:147–155` |
| Level-up or familiar possession | Close with notification before the original call. Level-up suppresses reopening through the toggle while that call runs. The familiar rule uses `ALL_ASSOCIATES_CAN_INTERACT`. | `InventoryNative.cs:165–200` |
| Open | Abort any silent warm-up. Show the remembered view, set the hidden panel's shown creature to the player, refresh labels, send `GuiInventory_Status(1, player)`, reset page state to unknown, snapshot the equipment sequence and ask for the current page. The hidden panel matters because the stock repository add uses that displayed creature for possession according to CX. | `InventoryService.cs:164–189`, `InventoryNative.cs:202–210,715–728` |
| Close inventory | Hide CX and release search keyboard ownership. In game, if container mode is active, call `InvSetContainerGuiVisible(0,1,0,INVALID)` for local teardown and container status. Send inventory status off only if requested. Closing the loot pane alone uses a different call, below. | `InventoryService.cs:211–218,238–244`, `InventoryNative.cs:593–600` |
| Disable or leave game | Master disable is deferred until Draw to avoid sending inside an inbound policy handler. It closes with notification. Losing in-game state closes without notification. Outside the module, Draw clears worn-sent state, warm-up and labels. | `InventoryService.cs:131–134,408–414` |

The UI window captures the pointer and suppresses its input under an engine modal. Hover, drag, selection and key paths still run through CX's window callbacks. Search alone requests keyboard ownership. Closing an engine modal stales off-stream backpack pages (`InventoryService.cs:99–119,224–244,419–422`).

### Worn equipment and warm-up

A slot callback increments `EquipSeq`, stamps the item **before** calling the engine and chains onward even when replacement is disabled (`InventoryNative.cs:114–122`). The counter is incremented at callback entry without a player filter. Treat it as a refresh hint. For display, CX resolves the actual player, uses the stock slot box when valid and otherwise takes the creature's equipment entry indexed by the slot mask's bit. It suppresses these IDs from the backpack. This distinction matters during appearance changes and before a panel has been built (`InventoryNative.cs:397–419,446–484`).

CX assumes the server omits worn slots while a container is open. The closed-window warm-up is a separate state machine in `WornWarmup.cs:8–61`, `InventoryService.cs:378–411` and `InventoryNative.cs:271–275`.

1. On module entry, eligibility requires the client to be in game, replacement enabled, a hidden valid player panel, no container, a valid creature and message object, and no familiar refusal. Skip when already sent.
2. Snapshot equip and bag sequence numbers. Adopt the panel, then send status open without showing CX.
3. Any later equipment callback, any later backpack add or one second of quiet finishes the warm-up. Mark worn sent and send status closed. This is an inference, even for a naked player.
4. A real inventory open aborts without a close. A container opening or departure from game cancels without a close. Loss of eligibility while still in game and safe to close cancels with a close. A fresh module resets the one-shot state.
5. In a normal open frame with no loot, `InventoryWindow.Tick` marks worn sent. A changed equipment sequence when no bag request is outstanding triggers `RefreshBackpackForEquip`. This stales the non-streamed pages and forces a repeat of the selected page if visible and idle (`InventoryService.cs:427–433`, `InventoryWindow.cs:341–370`).

A warm-up is a real protocol operation. Copying it into a different client without checking who owns the panel and whether another status exchange is pending could close a real container.

## Gesture to operation

The window emits 18 action kinds (`InventoryWindow.cs:11–19`). Window movement, selecting a page, editing a search query and running Take All are local. Take All produces ordinary Take requests. A click on an arbitrary inventory item does not necessarily mean Use.

| Gesture in order of handling | Result | Source |
| --- | --- | --- |
| Press outside | Blur search and pass through. A press inside cuts the active tip. A press on something other than Take All in this window cancels the Take All run. | `InventoryWindow.cs:428–439` |
| Target cursor active | On an item, left press dispatches Target before the ordinary rules. Right press and its matching release pass through. Escape also passes through unless search owns focus. With no item, remaining left-button controls can still run. | `InventoryWindow.cs:440–448,556–561,586–589,717–734` |
| Ordinary right press | Resolve the cell, worn slot or loot cell to its OID. If valid, emit Radial with the screen point. Empty chrome consumes the press without a radial. | `InventoryWindow.cs:450–455,728–745` |
| Title, tab or scroll control | Drag either title to move the joined window. Tab changes the viewed page. Arrow steps change the target by one row. The thumb follows the pointer directly. Wheel changes one tab or two rows, with a separate loot target. | `InventoryWindow.cs:457–478,514–550`, `InventoryWindow.Loot.cs:101–126` |
| Close, loot close, Take All, refresh, search or gold | Respectively Close, CloseLoot with the current owner, start or continue the paced runner, rate-limited Refresh, focus search, or Gold if writable. | `InventoryWindow.cs:457–478` |
| Second press with SDL click count at least two and the same last-clicked OID | Loot uses Take with automatic placement. A backpack container uses Use. A backpack cast-spell item uses Aim. Other items, including worn slots, have no double-click action. The second press consumes the match and clears the remembered ID. | `InventoryWindow.cs:415–424,482–488,593–598`, `InventoryWindow.Loot.cs:165–169` |
| Ctrl+click | Loot uses automatic Take. Worn uses Unequip at the first free backpack footprint starting at the current page. Backpack uses Equip at the first visible eligible empty slot in slot table order. No eligible slot or room yields Refused. | `InventoryWindow.cs:489–494,694–715` |
| Shift+click | For a non-loot stackable item of quantity greater than one, Split with integer half of the stack. Ctrl and the double-click branch take precedence. | `InventoryWindow.cs:495–500` |
| Left drag | Preserve the original OID, source type, occupied width/height and grabbed cell. A worn item uses its center cell. Movement must exceed four scaled design pixels on either axis. A ghost blocks this drag transition. Moving over a tab switches it. Leaving the window permits native hover while the drag remains active. | `InventoryWindow.cs:502–534` |
| Left release | Finish local moving or scrolling first. Without an owned press check for a native store drag. A plain click records the OID for SDL double-click matching. A real drag computes a drop once, with no send for a no-op. | `InventoryWindow.cs:586–612` |
| Escape, Ctrl+F, typing, Page Up or Page Down | With the target-cursor exception above, Escape cancels a drag/press, then unfocuses search, then closes loot, then closes inventory in priority order. Ctrl+F requires enabled, visible search. Return unfocuses, Backspace removes the last character. Text chunks append while the current length is under 32. Page keys change page outside search. | `InventoryWindow.cs:553–584` |

`ReadOnly` is checked on gold, the Ctrl shortcut, TakeAuto and before Shift/ordinary drag. Check the actual branch order before treating it as a blanket permission check. Right-click, target handling and the backpack double-click path occur earlier. Store release has its own path. Ghosting is checked at drag start and is not a general-purpose stale-action guard.

### Drop decision table

The backpack and worn-slot drag previews and final release use the same decision code, with refusal text omitted for preview. The grid compares the item under the **pointer**, then validates the entire footprint. For an internal drag it subtracts the grabbed-cell offset and clamps to the pointer's page. A store drag instead centers the footprint. CX tests two items as merge candidates when both are stackable, their base IDs match and their OIDs differ. This local test cannot authorize a merge or determine the eventual stack size.

| Destination | Decision order | Source |
| --- | --- | --- |
| Backpack cell | Merge with a compatible stack first. Refuse an unknown blank page. A different container item under a non-container drag accepts automatic Put, or automatic Unequip for a worn source, unless it is the currently open container. If the footprint does not fit, refuse an internal move but let the server place a worn or looted item. Matching original coordinates do nothing. Otherwise emit Move, Unequip or Take by source. | `InventoryWindow.cs:632–658,681–692` |
| Backpack tab | Same-page internal move does nothing. Find the first free footprint from that tab, or refuse as full. Dispatch Move, Unequip or Take. This path calls FirstFree directly. | `InventoryWindow.cs:659–665` |
| Equipment slot | Same-slot release does nothing. Try Merge with the worn stack before checking mask. A mask mismatch plays `gui_cannotequip` and gives feedback. Otherwise Equip even over another item, allowing a server swap. A locally unusable item suppresses its Equip ghost. | `InventoryWindow.cs:666–679,791–793` |
| Loot cell | Refuse a worn source and a container item into an item bag. Try Merge. Refuse unknown blank page. For an occupied footprint, refuse a rearrangement within loot or a known-full container, otherwise Put with automatic placement. A free footprint is an explicit Put even for a rearrangement. Exact same position does nothing. | `InventoryWindow.Loot.cs:128–150,224–233` |
| Outside inventory and its loot pane | Emit Drop with the screen point, the source slot mask when worn and the source loot OID when in loot. The destination later selects quickbar, offer, sale, ground drop, potion use, barter or no action. | `InventoryWindow.cs:632–642`, `InventoryService.Gold.cs:94–130` |
| Other internal chrome | No operation. | `InventoryWindow.cs:678–679` |

A placeable with room for additional pages is never considered full by this check. At the page limit or for an item bag, all pages must be known and fail FirstFree before CX says full. A backpack can likewise be declared full for Take All only after every page has been seen or contains known items.

## Dispatch and message arguments

`InventoryService.OnAction` first handles local and specialized cases, then calculates the wire row for ordinary operations, checks the policy route and invokes the binding. IDs and masks are unsigned. `Other` means different things for a source container, destination container and the second item of a merge. Do not substitute it for the actual wire owner.

The screen uses a global top-down row within a vertical stack of pages. The repository uses a bottom-up row within each page. For a positive item height `h`, use `floor(Y / rows) * rows + rows - (Y % rows) - h`. The transform is its own inverse. Use the backpack's row count for Move, Unequip, Take and Buy, the loot row count for Put. Buy uses the store drag's height. Automatic placement leaves both bytes at `0xff`. Split counts, pixel coordinates and mask fields do not use a row conversion. See `InventoryModel.cs:164–167`, `InventoryService.cs:274–282` and `InventoryWindow.Loot.cs:16–18`.

| Action | Normal CX path and arguments, omitting the message receiver | Confirmation or side effect |
| --- | --- | --- |
| Equip | `SendInvEquip(oid, mask, PlayerId())` | Watch the item's source and slot updates. Server handles swaps. |
| Unequip | `SendInvUnequip(oid, x, wireY, Other != 0 ? Other : PlayerId())` | A drop onto a closed bag targets that bag. A normal drop targets the player. |
| Move | `SendInvRepositoryMove(oid, x, wireY, PlayerId())` | Same-grid pending preview may move before the real item does. |
| Take | `SendInvRepositoryMove(oid, x, wireY, explicit ? PlayerId() : INVALID)` | The action carries the source container in Other. Automatic Take sends INVALID as destination. |
| Put | `SendInvRepositoryMove(oid, x, wireY, Other)` | The destination is the container OID, even for automatic placement. |
| Merge | `SendInputMergeItem(destinationOid, sourceOid)` | The destination is Oid. The moving source is Other. CX ghosts the source and touches the destination. |
| Split | `SendInputSplitItem(oid, count)` | A changed source stack can settle it. The new OID and page are chosen by the server. |
| Buy | `SendStoreRequestBuy(oid, x, wireY, PlayerId())` | No purchase confirmation UI in this drag path. Dirty pages only, no pending item ghost. |
| Use | Call the stock backpack grid's `InvboxHandleDoubleClick` with the resolved item. | A container opens through stock behavior. This path differs from using a dragged potion on a creature. |
| Radial | `ItemActivateRadialMenu(flags)` at a temporarily overridden click point. | Touch the item page and stale other backpack pages. The menu opening alone establishes no item mutation. |
| Aim | Early case. Call the native double-click path and mark touched pages. | Stock selects the spell targeting behavior. CX recognizes active cast-spell property 15. |
| Target | Early case. Resolve the OID and live targeting mode, call `TargetFire.Fire`, log whether the mode resolved and mark touched pages. | A rejected target can leave the cursor active. No automatic assertion of item consumption. |
| Drop | Early case. Dispatch by the outside destination and its route. | Only the ordinary engine world drop and sale branches call MarkPending on this Drop. |
| Gold | Early case. Open the amount prompt and route again on release. | A confirmed prompt only puts the amount on the cursor. |
| CloseLoot | Early case. `SendInputUseObject(containerOid, 0, 0)`. | Wait for actual container mode or owner change. Keep inventory open. |
| Close | Early case. Hide, clean up container and send inventory status off. | See activation and lifecycle above. |
| Refresh | Early case. Forget page freshness, invalidate labels, optionally request worn slots. | Rate-limited. Never issue the inventory status cycle while looting. |
| Refused | Early case. Show the optional feedback text and play the optional GUI sound. | No request to change inventory. |

Sources are `InventoryService.cs:248–327`, `InventoryNative.cs:363–388,614–640,705–797,958–964,1036–1044`. `Msg()` reports a missing connection. The optional buy, sell and barter bindings have additional pointer checks. `MarkPending` follows a void dispatch even when the wrapper returned without sending. Any implementation that has an explicit transport failure result can distinguish this case.

### Targeting and item menus

`InventoryService.cs:75–81` binds `TargetFire.Live` and installs a cover callback. `InventoryWindow.Aim` checks whether the pointer is over the window and the cursor is active. `InventoryNative.Cover` returns ownership even over empty chrome and missing items, with a null world object, so the world beneath cannot become the advertised target. A real item is resolved afresh. `FireTarget` separately checks app, mode, item and object and then delegates to the native mode. Read the mode again to distinguish resolution from refusal. The ordinary tooltip and store price are cleared while targeting (`InventoryWindow.cs:719–759`).

For a looted item, an open item bag uses possessed radial flags (1) and a placeable or corpse uses ground flags (0). Otherwise CX queries the creature's worn IDs to choose equipped (3) or possessed (1). It sets `RadialService.OpenAt` to the CX click point for the call and clears it in `finally`. The inventory service opens the menu. `../Camera/TargetFire.cs:34–52` forwards execution to `RustHost.TargetFireExec`. The radial implementation owns subsequent commands and their validation (`InventoryService.cs:305–310`, `InventoryNative.cs:781–797`).

### Server policy and transport index

The service allows the `inventory.` knob family through `ServerPolicy.AllowKnobs`. CX defaults its replacement off. With it enabled, the default mode is scrolled, search and Take All are on, edge scrolling during a drag is off and dropping out to the world is on. The page limit is clamped to 1–6. A one-page limit disables smooth scroll. The policy can override visual components, slot visibility, positions and labels. Search requires both the knob and the component. Take All requires the knob and a writable window. See `InventoryKnobs.cs:22–50`, `InventoryWindow.cs:163–202` and [CX's policy contract](../../../references/cx/docs/ui-policy-contract.md#L753).

The route key is `inventory.<lowercase action>.route`, parsed by the Rust host with the configured default `engine`. Deny shows feedback and returns. Server emits the CX event with minor `0x48` through the configured policy wire and returns. Engine follows the stock paths. `ServerPolicy.Emit` can return false with no wire. These callers do not fall back to a native mutation. The ordinary server-event and deny paths return before MarkPending. Close, CloseLoot, Refused, Aim, Target and Refresh do not go through the generic route switch. Gold and Drop have their own route decisions. See `references/cx/managed/Framework/ServerPolicy.cs:11–26,256–265`.

| Event family | Payload in field order | Scope |
| --- | --- | --- |
| Ordinary | `action;oid;mask;x;wireY;other` | Equip, Unequip, Move, Take, Put, Buy, Merge, Split, Use and Radial. OID, mask and Other use lowercase hex without a prefix. X and Y are decimal. Use and Radial keep screen coordinates. |
| Outside or gold | `action;oid;mask;amount;0;target;x;y;z` | Quickbar puts the slot in amount. Offer and sale pass a default hit. World action uses the resolved verb. Gold passes its destination as the first ID and amount as the amount field. Target is the hit OID or INVALID. Position uses invariant decimal with up to three fractional digits. |
| No policy-event transport | Local gestures and special cases above | Take All emits individual Take requests. It has no standalone transfer opcode. The same `inventory.use` route can have either payload shape depending on the gesture. |

Sources are `InventoryService.cs:251–313` and `InventoryService.Gold.cs:54–60,84–150`. CX policy events belong to that extender. Do not assume an arbitrary NWN server or NWNAnalog implements that side channel.

The following are **decimal major/minor pairs annotated by CX**, from [SymbolMap.cs](../../../references/cx/managed/Framework/SymbolMap.cs#L3533), lines 3533–3603. They identify outgoing bindings. They are not measurements of this session or a map of every possible response.

| Family | Pairs | Notes |
| --- | --- | --- |
| Inventory | 12/1 Equip, 12/7 Unequip, 12/9 RepositoryMove, 12/3 Drop | Take and Put use RepositoryMove with different owner and coordinate arguments. |
| Inventory GUI | 13/1 Status, 13/2 SelectPanel | CX takes over the player's primary panel. |
| Container GUI | 25/2 next, 25/3 previous | Stock arrow handlers. Full inventory close uses the native container visibility routine. The panel's own close control instead uses UseObject. |
| Input | 6/9 UseItem, 6/11 UseObject, 6/22 Merge, 6/23 Split | The selected cast action is resolved through the native targeting and ability path. |
| Store | 7/1 Buy, 7/2 Sell | Optional store bindings. |
| Barter | 35/1 Start, 35/5 AddItem | Further trade stages belong to the native barter flow. |
| Gold | 8/1 TransferGold | The symbol comment also mentions additional minor values. The wrapper passes its last three optional fields as zero. |

Treat the stock hook map as build-specific. `InventoryNative.cs:742–753` cites the stock container double-click at `0x68c1f0` and close at `0x68be50`. `SymbolMap.cs:3533–3536,3584–3587` records the inlined Windows show/toggle distinction and container callbacks. `InventoryModel.cs:229–231` gives the slot-name table as Windows RVA `0xe4ffa0` and Linux `0x183c1e0`. These are CX's documented references. Checking them against the installed image remains separate work.

### Store, barter, quickbar, and the world

The storefront has two directions. When hovering over a backpack or worn item, CX calls `StoreMouseoverInventoryItem` on the active store only when the hovered OID changes. Empty or loot hover clears it. Stock motion is allowed through while the engine itself owns the drag. A buy requires an engine drag, a native mouse captor tagged `Stor`, a valid dragged ID and valid base-item dimensions. Release over CX with no local press computes a centered backpack cell. Occupied, blank, non-cell or oversized drops use automatic placement. Release passes back to the engine so it can finish its drag. The buy path issues no local confirmation dialog. See `InventoryWindow.cs:149–161,531–534,602–626,747–759` and `InventoryNative.cs:935–980`.

For an outgoing drag, `DropInWorld` tests the following in order. The first applicable branch ends processing. The `dropground` preference is checked **after** quickbar, offer and sale. The order prevents a click on UI from falling through to a world drop.

| Destination or guard | Required source and action | Native transport or result |
| --- | --- | --- |
| Another CX window | Any source over a non-quickbar CX window | Ignore. |
| Quickbar | Backpack, worn, or the current open item bag. Exclude a placeable or corpse. Validate the hit as one of the player's 36 native buttons by offset and stride. | Route `inventory.quickbar` with slot 0–35. Call `QuickButtonSetItem(button, oid, 0xff00ff, 0)` and play the item drop sound. No inventory move. If over the CX bar without a valid button, stop. |
| Player's barter grid | Native GUI hit tagged `Bart`, source mask and Other both zero. | Route `inventory.offer`. Center the item's base footprint using the GUI hit and model position. A taken cell becomes `0xff,0xff`. Call `SendBarterAddItem(oid,x,y)` when available. Set engine Ghost and pending coordinates, register the offered ID and add the ghost to the barter box. |
| Store grid | Native GUI hit tagged `Stor`. Backpack only. | Route `inventory.sell`, call `SendStoreRequestSell(oid)`, then mark the Drop pending. No confirm prompt. |
| World drop disabled | All remaining sources | Ignore. |
| Ground | Any supported item source with a ground hit | Route `inventory.drop`, then `SendInvDrop(oid,x,y,z)`. Mark Drop pending. |
| Player or own associate hit with potion | Creature is the player or an associate whose master is the player. Item base 49 or 104. | Route `inventory.use`, then `SendInputUseItem(oid,0,0xff,targetOid,zeroVector)`. No Drop pending state. |
| Other creature | Non-player creature and backpack source only, after the potion case. This includes a non-potion on an owned associate. | Route `inventory.barter`, then `SendBarterStart(creatureOid,oid)`. Starting an offer is distinct from an accepted transfer. |
| Any other hit | Includes an engine GUI object and an unsupported creature/source combination | No world action. |

`InventoryNative.PickWorld` converts the pointer to GUI coordinates by flipping Y through viewport height. It suppresses native GUI hits, resets reusable hit state, calls the camera hit check and object resolver, records ground or object, then resets again to unlink the hit record. It does not reinterpret an arbitrary screen point as a valid ground location. The same picker serves gold.

Barter is special. The ordinary and multi-invbox add chains record offered IDs. `Fill` suppresses such an item even if the player remains its possessor and the item is outside a container. A backpack add removes it from the offered set. An absent object or changed possessor removes its barter association, and module label reset clears the offered set. `InventoryNative.Offer` writes a local ghost after the conditional send. The ghost itself cannot confirm the trade. The inventory service covers offer/start and stock callbacks. It does not implement the entire trade negotiation or completion protocol.

Sources are `InventoryWindow.cs:389–413`, `InventoryService.Gold.cs:94–150`, `InventoryNative.cs:216–262,429–451,661,799–932,975–998`.

### Gold

The button opens a separate modal. `OpenGold` checks the deny policy and reads the player's current purse. A zero purse shows feedback. Opening a valid prompt clears previous carried gold, centers it, initializes the amount to the purse and enables first-digit replacement. While open, Draw re-reads the purse and clamps the amount down if necessary. The prompt and carried state suppress chords. Losing in-game state clears both.

- The modal accepts up to nine typed digits, including keypad digits, Backspace, Delete, Home/End, arrow and page keys, slider, amount chips (1, 10, 100, 1,000, Half and All) and the mouse wheel. Step buttons and arrows use 1, Shift 10 or Ctrl 100. Page keys step by a tenth and wheel by a hundredth of the purse with a one-gold minimum. Editing can reach zero. Confirm refuses amounts below one.
- Drop or Enter stores a cursor amount and hides the prompt. Escape can close the prompt or cancel carried gold. A subsequent press ends carry. Only left press tries a transfer. Any CX window blocks it and an engine panel is rejected by the shared world picker.
- Ground sends INVALID with the hit point. A creature, placeable or ground item whose base is a container sends its OID with the zero vector. The native form is `SendGoldTransfer(target, vector, amount, 0, 0, 0)`. The route is checked at this point too. The displayed purse is read back from the creature. The prompt does not debit it.
- The prompt's live clamp ends when the amount becomes carried. Do not infer a second balance check in `DropGold` from the earlier prompt clamp.

See `GoldPrompt.cs:25–34,59–186`, `InventoryService.Gold.cs:17–92,132–179` and `InventoryNative.cs:1000–1034`.

## What is refreshed and when

See also [the refresh walkthrough](alloy-inventory-refresh.md). This section connects its page scheduler to the operations above.

### Objects, rows, and freshness

- **Backpack.** `InventoryNative.cs:47–67,237–298,397–465,614–640` keeps up to 2,048 ID stamps and copies up to 512 backpack items. An add to the player's exact backpack grid advances the global and per-page sequence, marks the ID as returned from barter and records its stamp. Other non-barter adds may seed an unseen ID at stamp zero. CX calls the original hook. The next frame resolves IDs again, removes missing and in-container entries from the candidate set, skips a wrong possessor and excludes worn and bartered items. An ID skipped for a different possessor may remain in the candidate set. An item read includes width, height, current quantity, base item, slot mask, stackability, container flag, cast-spell property and engine flags for ghost, usability and identification.
- **Equipment.** `InventoryModel.cs:220–260` defines 14 slot masks in CX order. Ctrl+click visits bullets, bolts, arrows, left ring, right hand, belt, head, chest, boots, right ring, left hand, arms, cloak and neck. `WornSlot.cs:6–16` sets `CNWCItem.EquipSlot` to the mask on non-null items because the stock unequip looks up this field. A null represents a slot emptying. A displayed slot, the creature's equipment vector and the item's own slot field are three separate observations.
- **Containers.** `InventoryNative.cs:494–576` and `InventoryModel.cs:298–331` scope the loot union to the player panel's active container OID. An observed change to a different OID or INVALID clears the union, resets the digest, resets the model, stamps an opening time and restarts at page zero. The new pane reads title, item-bag flag and pages. An item bag is restricted to one page. A placeable uses the clamped count from 1 to 255. The model capacity is 2,048. A missing or wrongly sized native grid yields an empty visible model and a warning. A valid grid unions current IDs with earlier pages. Remove an ID when its object disappears, its in-container bit clears, or it belongs to the live, fresh, non-awaiting page but no longer appears on the actual grid. Keep other pages. This test relies on the observed container lifetime and the live grid. It does not individually verify a parent-container OID on every retained item.
- **Coordinates.** `InventoryModel.cs:164–217,224–227,304–309` uses six 10×6 backpack pages and 7×5 loot pages. Object INVALID is `0x7f000000`. Fits rejects page crossing, out-of-bounds rectangles and overlaps except the explicitly ignored OID. FirstFree starts at the requested page, wraps, skips Blank pages, visits columns left to right and searches from the bottom row up. ItemAt tests the whole footprint.
- **Changes.** Each grid sums an order-independent mix of OID, x, y and quantity to bump its epoch. These fields do not include every icon, property or disclosure change. Separately `InventoryModel.BackpackChanged` records gold, weight in tenths and the worn-ID signature. The first observation seeds the baseline. A later changed signature can stale non-streamed pages. Slot changes use the stronger equipment refresh. A changed loot epoch while loot is open also stales backpack pages. See `InventoryNative.cs:457–492,564–571`, `InventoryModel.cs:262–285`, `InventoryWindow.cs:341–375`.
- **Per-frame order.** Draw checks module, open state, in-game state, master and layout, then fonts and modal transition. It copies backpack and loot, relayouts on a loot visibility change, handles idle equipment refresh, runs BagStream and LootStream, applies pending previews, ticks interactions and Take All, refreshes labels and applies search. Only then does it emit chrome, clipped item icons and overlays. A change detected by Tick generally affects the next scheduler pass. See `InventoryService.cs:408–481`.

### Page scheduler and arrival

`InventoryModel.cs:36–162` tracks Selected, Awaiting, AskedAt, Focus, forced repeat, Fresh and ever-seen **per grid**. `Blank` requires a page that is neither fresh nor ever seen and has no remembered item. An already-seen empty page can accept a drop during a refresh. Staleness alone does not revoke item authority in this code.

| Operation | Effect |
| --- | --- |
| Restart | Clear Fresh and seen flags, reset outstanding work and remembered view. This does not destroy the backpack's ID candidates. |
| Ask | Set Selected and Awaiting to the requested page, stamp time, consume matching Focus, invalidate a previous stream outside the active view. |
| Arrived | Mark that page fresh and seen. Only a matching Awaiting is cleared. |
| Touch | If the page is valid and different from Selected, place it in Focus. There is one focus field. A second touch on the same grid can replace the earlier focus. |
| Stale | Invalidate all pages except the current stream. Also invalidate the current stream if Focus is leaving it. |
| Again | Mark one valid page stale, assign forced repeat, abandon an outstanding request for that page. |
| Forget | Clear Fresh and pending view/focus work. Force the current selected page again. Preserve seen history. |
| Want | Wait while a request is outstanding. Then service forced repeat, then Focus. Otherwise identify the visible page range, stale non-selected pages outside the old/new intersection and restart dwell on change. Request the first visible stale page after dwell. |

**Backpack arrival.** `InventoryService.cs:41–53,180–209` uses zero dwell for tabs and 300 ms for scroll. For unknown or same-page selection it sends panel 1 if the target is 0, otherwise panel 0, then selects the target. Otherwise it selects the target directly. Each call uses `SendGuiInvSelectPanel(page, 1)`. The service snapshots BagSeq and begins waiting. An add on the requested page newer than that stamp **or** one second since the request calls PruneBagPage and Arrived. Pruning removes old-stamp IDs that still resolve to a repository position on the requested page. Its scratch array has 512 slots. The page is then available for another Want decision. The implementation assumes a complete resend in one update pass and silence for an empty page. No request-specific end-of-page marker is checked here. A late or partial batch could be mistaken for a complete page. Do not treat that assumption as independent evidence of deletion in NWNAnalog.

**Container arrival.** `InventoryNative.cs:308–326,506–576,584–591` calls the original page-number handler, ignores another panel, and filters the opening hide/show pair. A subsequent page event records the current container OID, grid page and an incrementing count. The latest matching event marks that page arrived and bumps its epoch. A single page uses any visible ID or a one-second grace from OpenedAt. A newly opened multipage grid asks for page zero. `InventoryService.cs:350–375` waits for the outstanding request, forcing an unanswered one again after five seconds and reporting the first such stall. For multiple pages it chooses the shorter wrapping direction and invokes the stock page arrows as a burst. A same-page repeat takes a step forward and back. The loot scheduler uses 300 ms dwell. A single-page refresh does not go through that arrow path.

**Manual refresh.** `InventoryWindow.Refresh.cs:9–36` accepts at most one press per second, forgets backpack pages and any open loot pages, and the service invalidates label inputs. Only without active container mode does it send inventory status off then on to request worn data again (`InventoryService.cs:315–327`). Calling this cycle while looting can close the container.

### Operation-driven invalidation and settlement

`InventoryWindow.cs:774–865` calls Touch before deciding whether an action also needs a pending preview. TouchAt searches backpack first, then loot. A worn-only item has no source page. "Stale" uses the scheduler rule above, so it can invalidate the selected page too.

| Action | Pages requested or invalidated by the action | Preview owner |
| --- | --- | --- |
| Explicit Move, Unequip | Touch the backpack destination. | Source OID. |
| Explicit Take | Touch source page and backpack destination. Stale loot. | Loot OID of the item. |
| Explicit Put | Touch source page and loot destination. Stale loot. | Item OID. |
| Automatic Move, Unequip, Take or Put | Touch source. Stale backpack. Take and Put additionally stale loot. | Item OID. No guessed cell. |
| Explicit Buy | Touch backpack destination and stale backpack. | None. |
| Automatic Buy | Stale backpack. | None. |
| Split, Merge, Use, Radial, Aim, Target | Touch Oid's current page and stale backpack. For Merge this is the destination stack. | Split uses original item. Merge uses Other. No ghost for the four remaining actions. |
| Equip | No explicit Touch branch. Watch worn sequence and worn-ID changes. | Source OID unless locally unusable. |
| Drop, including the sale branch | Touch source page. | Source OID on ordinary ground drop or sale. |
| Offer, quickbar, world potion use, barter start, gold | No generic MarkPending in these world branches. | Offer has its own engine-side ghost. |

The list holds up to 16 records, discarding the oldest on overflow. Each captures the item OID, original grid or worn status, x/y, quantity, intended grid or unknown, destination x/y and local clock. ApplyPending runs against fresh per-frame copies in reverse order.

1. For a grid source, absence from that source, changed coordinates or changed quantity settles the record. For a worn source CX checks whether the ID has left all worn slots. It does not verify the exact requested destination.
2. While waiting, ghost the source. For same-grid operations only, overlay the proposed coordinates. A worn record ghosts its current slot. Cross-grid moves do not create an authoritative destination row.
3. After more than three seconds, remove the preview. If an unchanged grid entry remains, force its source page again, including the current stream. There is no matching per-slot retry in this branch. A timeout cannot tell whether a move succeeded.
4. Hide explicitly cancels gestures and Take All (`InventoryWindow.cs:149–154`). It does not explicitly clear this pending array. The records lack a container serial or request ID. Reusing this mechanism without additional checks across owner replacements would conflate separate lifetimes.

### Take All

The title control is enabled by the Take All knob and writable state. A click records the open container and its opening timestamp, clears counters and attempts the first transfer immediately. Clicking the same button while running does nothing. A different press inside the inventory, Hide, loss of eligibility or changed opening cancels the loop. `TakingHere` actually checks an active source marker and the captured OpenedAt, so distinct opening stamps matter.

The runner chooses the topmost, then leftmost known item. It stops with feedback if every known backpack page lacks room for its footprint. It sends a normal automatic Take for just that item and waits while the ID is still found in loot. At three seconds without departure it stops. A missing ID increments the taken count. At least 500 ms must pass between sends and only one take can be outstanding. When no items remain, Touch the first still-Blank loot page. If no such page exists the run ends. See `InventoryWindow.Loot.cs:34–47,165–239`, `InventoryWindow.cs:149–154,428–438`.

This is an observed-departure heuristic. The runner never proves that a specific item reached the player's backpack. Another looter, script removal or a temporary omission could make the source ID disappear. A merge may also legitimately change the destination OID. A reliable transfer count requires additional evidence.

### What the player sees

CX's replacement has a joined **side** loot pane. That differs from NWNAnalog's normal inventory where the container occupies the equipment rectangle. CX can keep the paper doll visible alongside loot. Copying the visibility decision into a shared-rectangle layout would recreate the equipment overlay in screenshot one. State and display must be considered separately.

- `InventoryWindow.Loot.cs:49–99,105–126` chooses the side with room, scrolls in its own coordinate space and returns a separate scissor. The loot view fits at least one full page. Opening or closing it triggers a relayout. An explicit policy title takes priority over the color-stripped container name, then the TLK fallback.
- `InventoryService.cs:332–348,408–481` budgets four successful new model builds per frame in equipment, backpack, then loot order. The draw owner clips grid icons independently of the chrome and draws the drag icon last. A bookkeeping check of the item count cannot prove the icon was clipped and drawn correctly.
- `InventoryWindow.Draw.cs:150–165,369–391,425–438` distinguishes unknown empty equipment with a spinner from known empty slots with a silhouette or label. The drag icon uses 85% alpha. Ghosts use 40%, unmatched search results 22%, other items 100%. Ghost state wins over dimming. Highlighting calls the drop rules without constructing refusal text.
- `InventoryWindow.cs:747–771,867–890` uses case-insensitive substring matching on plain names from the known backpack, worn and loot models. The dim set is recomputed when either grid epoch or the search text changes. The cache key does not separately include worn IDs or a name-only revision. Search does not issue a new page scan here. A tooltip includes quantity for a stack and can show kilograms while the panel keeps pounds.
- `InventoryNative.cs:644–681` tracks the player, stats availability, AC, strength, Expertise and Improved Expertise. When invalid or forced it calls the hidden panel's character-data update and reads the engine's AC and maximum weight text. A missing panel leaves a forced refresh stale.

## Direct comparison with NWNAnalog

These references describe the working tree at review time, including work already present when the comparison began. The [session review](../../reports/native-session-1797488157933.review.md) describes an earlier snapshot. The recorded action journal counted 69 opens, 16 closes, 61 page requests, nine container commands, 159 item actions and 20 item abilities. It does not contain a complete per-item inbound ledger. It cannot prove actual duplication or permanent loss.

### Ownership and transport

NWNAnalog has an extra boundary between the game UI, the host, the session and the replicated world. A successful local command and an accepted server mutation are distinct here too.

| Stage | NWNAnalog path | Contrast with the CX operation |
| --- | --- | --- |
| Window role | [native_inventory.gd:113–145,521–634](../../systems/native_inventory.gd#L113), [native_inventory_windows.gd](../../systems/native_inventory_windows.gd) | Primary projects I/R/C/M/A/B. Alternate projects the lowercase i/r/c group, suppresses item commands and has distinct displayed-owner state. A new C owner **or receipt** increments the container serial, resets the page and cancels Take All. CX intercepts only the player's panel and yields other stock windows. |
| Open or change mode | [native_inventory.gd:767–844,1103–1140](../../systems/native_inventory.gd#L767), [network_game_session.mjs:450–545](../../../electron/network_game_session.mjs#L450) | NWNAnalog distinguishes ordinary, retained reopen, combined All and continuous presentation. A combined request visits six panels. The visibility mask primarily controls icon work in continuous mode. CX scrolls one page-height viewport between pages and requests stale visible pages after dwell. |
| Action validation | [native_inventory.gd:1085–1107](../../systems/native_inventory.gd#L1085), [network_game_session.mjs:1008–1044](../../../electron/network_game_session.mjs#L1008) | Require the view, current item payload and location, matching container serial when applicable, and for combined R the controlled owner, exact ID and coordinates in R, with its opening no longer pending. The session revalidates membership for combined backpack actions and both merge participants. This explicit disclosure check is stronger than CX's cached object lookup. |
| Sending | [native-session-host.cjs:1467,1517–1552](../native-session-host.cjs#L1517) | Window, page, container, gold, object use and item actions have separate dispatches. Generic native commands handle store, barter, quickbar and item abilities. The host emits accepted/rejected command messages about local handling. Server `inventory-result`, `inventory-ack`, store and examine events arrive separately through the UI protocol at line 846. |
| Page selection around actions | [network_game_session.mjs:1058–1081](../../../electron/network_game_session.mjs#L1058) | A combined backpack-to-backpack move invalidates the tracked selected panel. Other combined actions may preselect a placed destination or R source page before the send, then check controlled actor, source, merge target and supplied container receipt again. CX's Touch generally schedules later refresh work. These are different ordering guarantees. |
| World application | [network_world.js:608–652](../../../src/network_world.js#L608) | Rows are keyed by slot for I/i and by item ID for other channels. Add merges the item and relocates its ID across related views. Delete revokes channel membership, including a retained matching R location when the visible row has already been cleared. Quantity updates change stack and cost. A move may update a retained R location without recreating a missing row. A second ID in the same cell is not equivalent to deleting the old ID. |
| Reply handling | [native_inventory.gd:737–751,1222–1274](../../systems/native_inventory.gd#L737) | The UI can clear pending state on a server result, learn acknowledgement, store transaction, identify examine, rejection or six-second timeout. Split and merge also check changed stack or disappearance. A generic rejected command currently clears the pending map. A Take All rejection has separate request-ID handling. CX principally uses the source-change overlay with a three-second fallback. |

The primary repository and the alternate inventory use different status owners and panel flags. The local [inventory input translation](../../../src/inventory_input.js#L19) ignores a same-page select and clears the prior update list on a genuine page change. [The update decoder](../../../src/network_object_updates.js#L62) does not supply a backpack page-completion token per request. A container or store page count says nothing about backpack completion. Keep explicit deletes, current location and per-opening disclosure as separate evidence. The local [recorded-use example](inventory_recorded_use_check.mjs) covers a consumed stack without an explicit delete on a page-zero reopen. It cannot establish ordering across six pages that stay open.

### Outgoing field order and differing defaults

A C++ sender's function-argument order may differ from the packet layout. The rewrite's [request writers](../../../src/network_player_requests.js#L59) show the field order after the header. The conditional fields below matter for comparing captures.

| Request | Fields in NWNAnalog | Cross-check |
| --- | --- | --- |
| 13/1, 13/2 | Open BOOL, owner ID. For select, page byte then primary BOOL. | The second select field chooses the GUI. It carries no completion status. CX always selects primary. |
| 12/1, 12/3 | Item ID, destination ID, slot mask for Equip. Item ID and world XYZ floats for Drop. | Compare the mask to the slot's bit. Slot table indexes differ. |
| 12/5, 12/7, 12/9 | Item ID, destination ID, byte x, byte y. | Pickup, Unequip and RepositoryMove share a writer at lines 129–137. The writer preserves the supplied ID, including the controlled ID on NWNAnalog automatic Take. CX supplies INVALID on that operation. The server's interpretation still requires checking. |
| 6/22, 6/23 | Receiving stack ID then moving stack ID. For split, item ID then a 16-bit amount. | Both implementations put the merge destination first. The rewrite validates a requested amount and can split inside an owned bag. CX's Shift shortcut halves a non-loot stack. |
| 8/1 | Target ID, signed amount and placement BOOL. Ground adds XYZ floats. Placement adds two cell bytes. | CX passes zero for the optional placement fields. The rewrite's barter handoff can set placement. |
| [25/1, 25/2, 25/3](../../../src/network_container.js#L1) | Close carries the target argument, default zero in the writer. Next and previous have no payload. | Incoming status carries target ID and primary BOOL. INVALID means closed. The BOOL identifies which GUI receives it. Opening by use is 6/11. |
| [7/1, 7/2](../../../src/network_store.js#L24) | Buy writes item ID, x, y, destination ID. Sell writes item ID. | The rewrite's store session omits destination, so the writer defaults to INVALID. CX explicitly passes PlayerId for a drag buy. Other rewrite operations include panel 4, page 5, close 6 and identify 7. |
| [35/1, 35/5](../../../src/network_barter.js#L6) | Start writes the target then the item. Add writes item and x/y. | The rewrite also emits close 3, remove 6, lock 7, accept 9, window 12 and move 13. Replies distinguish start, close, lock, accept and rejection. |

These defaults describe differences in the call paths. No comparative live test in this review establishes that either pair produces a different server outcome.

### What an incoming result can prove

[network_inventory_response.js:1–7](../../../src/network_inventory_response.js#L1) decodes the following incoming inventory minors. For each pair, odd means success, even means failure. These are response meanings. Treating every local `accepted:true` as one of these replies conflates two different channels.

| Server minor | Fields used by the client | Remaining evidence needed |
| --- | --- | --- |
| 1/2 Equip | Item ID, alternate flag and slot mask | Confirm which equipment cache and GUI row currently own that ID. |
| 3/4 Drop | Item ID and alternate flag | Ground disclosure or removal from the player's repository. |
| 5/6 Pickup | Item ID and alternate flag | Current backpack ownership before a subsequent equip. |
| 7/8 Unequip | Item ID and alternate flag | The cached worn slot and a later repository position, if returned to a grid. |
| 9/10 Move | Item ID and alternate flag | No destination coordinates, quantity, container opening serial or local request ID in this result. The changed row or equivalent evidence has to come separately. |
| 14 Learn | Item ID and alternate flag, exposed as `inventory-ack` | Request 12/13 can be acknowledged even on refusal. Check feedback or known spells for actual success. |

The decoder has no matching explicit split or merge result in that list. NWNAnalog therefore also watches replicated stack and location changes. A second simultaneous action for the same ID is particularly hard to correlate using only these fields.

[network_equipment_cache.js:12–55](../../../src/network_equipment_cache.js#L12) reconciles only successful primary equip and unequip results against existing live objects. It keeps creature slots, equipment owner, appearance and last GUI slot distinct. A successful equip result can update the creature slots and appearance without writing `inventoryEquipmentSlot`. The I add in [network_world.js:628](../../../src/network_world.js#L628) writes that cached slot. Unequip consults it, including a special case for helmet mask 1 that leaves attachment changes to appearance. CX explicitly stamps the non-null item at its creature equip callback. The order **equip result → unequip result before the I add** deserves a regression case. This source difference alone does not show that it happened in the recorded session.

### Item and UI differences

| Path | NWNAnalog behavior in the reviewed code | Implication |
| --- | --- | --- |
| Activation | [inventory_slot.gd:121–135,179–212](../../systems/inventory_slot.gd#L179), [native_inventory.gd:1188–1203](../../systems/native_inventory.gd#L1188) | Double-click activation is suppressed in examine or click-pickup mode. Otherwise a C item becomes a move, a container uses object use, a wearable uses toggle and another item requests an ability. CX's backpack double-click only dispatches a container or cast-property action. |
| Drop and merge | [inventory_repository.gd:105–156](../../systems/inventory_repository.gd#L105), [inventory_slot.gd:214–241](../../systems/inventory_slot.gd#L214), [server_inventory.gd:934–962](../../systems/server_inventory.gd#L934) | NWNAnalog resolves the grabbed cell and global page, dispatches move or unequip and supports dedicated barter, gold and merchant targets. Its direct drag-merge predicate requires a continuous backpack, no store, two matching R stacks, space in the target and neither pending. CX permits additional merge candidates on other grids and worn slots. |
| Loot equip and take | [native_inventory.gd:1188–1217,737–750](../../systems/native_inventory.gd#L1188) | Equipping a loot item queues pickup and waits for the player's R location before sending equip. Taking normally sends a move to the controlled ID with a container receipt when present. CX's automatic Take binding supplies INVALID and both coordinates at 255. Compare actual encoded packets before assuming the different high-level arguments are interchangeable. |
| Take All | [native_inventory.gd:177–338](../../systems/native_inventory.gd#L177) | Scoped to generation, area, controlled actor, container and serial. Refuse an overlapping drag, pending action or unresolved transfer. Wait for a successful move result **and** departure from both the C list and canonical C ownership. A stop can retain the unresolved transfer. The button toggles cancel. The next page is requested explicitly. The six-second deadline in `native_inventory.gd:72` applies to waiting for a move or the next page. Silence stops the run as unconfirmed. CX counts source absence alone, scans known loot in display order and paces sends. |
| Store | [server_store.gd:100–133](../../systems/server_store.gd#L100), [native_inventory.gd:670–702](../../systems/native_inventory.gd#L670), [network_game_session.mjs:931–955](../../../electron/network_game_session.mjs#L931) | NWNAnalog validates generation, availability, price, channel and stack at separate points. Its drop handler selects the row and purchase cell. R and I are eligible sources for the merchant. The session separately sends buy, sell, identify, page, panel and close. Identify triggers an examine. CX sends buy or backpack sale directly from drag release. |
| Quickbar and trade | [server_quickbar.gd:440–451](../../systems/server_quickbar.gd#L440), [server_inventory.gd:956–959](../../systems/server_inventory.gd#L956), [native_barter.gd:241–316](../../systems/native_barter.gd#L241) | Inventory shortcuts check R/I and carry view and entry IDs. CX also permits its open item bag. NWNAnalog has its own barter serial and offer state, separate add/move/remove handling, and lock and acceptance receipts. Neither implementation should treat a drag as settled ownership. |
| Radial and targeting | [native_item_context.gd:41–106,176–226](../../systems/native_item_context.gd#L41), [native_game_desktop.gd:1033,1763](../../systems/native_game_desktop.gd#L1033) | The rewrite owns its drawer, item action policy and revalidation. An unrelated repaint may preserve a menu only after rechecking actor/item lifetimes, location, container, equipment, relevant prices and action inputs. CX hands the original item to the native radial and targeting context. Its inventory window cannot by itself specify NWNAnalog's nested drawer behavior. |
| Gold | [native_gold_transfer.gd:146–227](../../systems/native_gold_transfer.gd#L146), [network_game_session.mjs:995–1007](../../../electron/network_game_session.mjs#L995) | The rewrite opens at one gold, creates a drag bound to a serial and actor context, and checks balance again. It handles inventory containers, world destinations and a separate barter placement. CX's gold prompt hands off to a world click and rejects CX UI destinations. |
| Close and container replacement | [network_game_session.mjs:957–974](../../../electron/network_game_session.mjs#L957), [native_inventory.gd:606–634,1125–1139](../../systems/native_inventory.gd#L606) | The session distinguishes UseObject from actual container close or page actions. Close applies its local transition only if the original area, actor, peer and opening receipt still match. The UI resets search, gold/context and pending Take All state. A retained combined view has a different lifetime from an ordinary view. |
| Search and retained icons | [native_inventory.gd:448–520,795–844,1029–1079](../../systems/native_inventory.gd#L448), [server_inventory.gd:715–817,851–910](../../systems/server_inventory.gd#L715) | Ordinary search can request separate page probes. Combined search works from known rows. Icon host readiness, clipping and retained tickets are separate from object disclosure. CX's name search only dims the already known union. An on-screen slot, a live binding and an actionable row need distinct checks. |

The operation named `item-use` in [the host](../native-session-host.cjs#L1547) dispatches [generic object use](../../../electron/network_game_session.mjs#L1094), while `native-item-ability` invokes [useItem](../../../electron/network_game_session.mjs#L885). Generic object use checks the current object and ownership or area. Its admission path does not call the combined action's exact-row helper. A queued open can therefore have different safeguards from a queued move. The separate "examine" and "power" branches in `native_inventory.gd:1163–1171` also precede the ordinary pending guard.

The reviewed CX action enum has no inventory Sort operation. A script sorting a backpack can produce a series of ordinary moves, deletes, re-adds, stack changes and slot changes. The presence of those paths is not proof of an atomic sort, or a reason to reassign ownership from guessed visual positions. No evidence in these inventory paths establishes that looting removes a player effect.

### What would settle the remaining questions

- Match local requests, actual result messages, item and row changes, controller and container lifetimes. Preserve the distinction between a missing visible row, a retained object, a newly revealed occupant of the same cell and an explicit delete.
- Cover a delayed first item, a partial resend, a truly empty page, a page change while waiting, repeated replies, an item moved before its source refresh, a merge consuming its source, an unanswered sale and an inventory close followed by the same owner reopening. Exercise ordinary, All and continuous views independently.
- Check Take All with success arriving before departure and vice versa. Include cancellation while a move is in flight, another player removing the item, a filled backpack and same-ID container reopen.
- For the screenshots, verify the normal loot rectangle hides worn art without changing worn state. Verify both the backpack and loot icons after each opening order, delayed icon readiness, mode switch and container change. Restore equipment art on close. [The headless check](inventory_loot_icons_check.gd) and [the rendered check](inventory_loot_icons_rendered.gd) measure different things. Only the latter can check the composed pixels. No capture was made for this document.

## What CX's offline checks actually exercise

The registration points are `InventoryService.cs:56–72` and `InventoryWindow.StockActs.SelfCheck.cs:14–45`. These are source references to checks and expected examples. None were run as part of this documentation task.

| Check file below `managed/Services/Inventory` | Evidence available in source |
| --- | --- |
| `InventoryWindow.SelfCheck.cs:15–245,245–383,383–535` | Moves, slot masks, unequip, outside release, hover pricing, clicks, targeting cancellation, tab switching, scroll, dwell and blank-page handling, tooltip ownership, policy controls, loot, search, emission and viewport fit. |
| `InventoryWindow.StockActs.SelfCheck.cs:59–192` | Synthetic window and event recorder, names, occupied-slot swaps and SDL double-click cases. |
| `InventoryWindow.StockActs.SelfCheck.cs:193–425` | Drag destinations, spill into occupied loot, automatic placement and barter conditions. |
| `InventoryWindow.StockActs.SelfCheck.cs:426–603` | Store-owned pointer motion, buys and aiming. |
| `InventoryWindow.StockActs.SelfCheck.cs:604–830` | Take All sequencing, confirmation, pacing and stop conditions. |
| `InventoryWindow.StoreHighlightApprovedExamples.cs:56`, `InventoryWindow.StoreHighlight.SelfCheck.cs:14,85` | Store footprint previews, unlit cases and edge placement. |
| `BagRefreshApprovedExamples.cs:15–48,67,85,109` | Simulated page server, off-stream quantity change, drag buy into a stack and scripted equipment replacement. |
| `BagRefresh.SelfCheck.cs:12,28,65,113` | Weightless purchase, cross-tab container updates, overlapping scroll views, split and put. |
| `PageRetry.SelfCheck.cs:12,36,56,80,96,107,119` | Refresh rate, forced repeat of the active page, unanswered move and sale, purchase page, loot retry and unusable-item presentation. |
| `WornSlot.SelfCheck.cs:15–43`, `WornIds.SelfCheck.cs:12–50` | The item's slot field and choice of slot-box versus creature IDs. |
| `WornSlotsApprovedExamples.cs:13`, `WornSlots.SelfCheck.cs:11`, `WornWarmup.cs:64–107` | Unsent and sent equipment, warm-up success, silence, mid-warm-up container or player open, disable and reset. |
| `GoldPrompt.cs:267`, `InventoryLabelState.cs:58` | Modal editing and label invalidation. |
| `../Camera/TargetFire.SelfCheck.cs:16–48` | Separate cover behavior for targeting. See the service's bridge at `../Camera/TargetFire.cs:34–52`. |

The checks use known fixtures. They can show intended behavior under their event ordering. They cannot prove that the server delivers all rows in one update, that an empty page always produces silence, that a display disappearance proves a transfer, or that the user's loot screenshots have been corrected.
