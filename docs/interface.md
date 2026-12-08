# Interface and input

The client reconstructs screens from installed GUI art, model hooks, fonts, text, and native Godot controls. Compatibility includes choices, actions, disabled/pending/error states, and usable input.

Reviewed on **December 4, 2026**. Options search, video controls, and browser filtering have implemented paths.

## Windows and input

[native_game_desktop.gd](../godot-client/systems/native_game_desktop.gd) coordinates windows/actions; [native_gameplay_ui.gd](../godot-client/systems/native_gameplay_ui.gd) and [native_window_layers.gd](../godot-client/systems/native_window_layers.gd) manage layering/pointer coverage.

Focus/modal ownership decides whether gameplay shortcuts run. A front panel must prevent gestures reaching lower windows while preserving world input where no active UI claims it. Transparent art, hit geometry, and modal membership are separate concerns; server NUI must cooperate with the same policy.

Movable windows, saved placement, scrolling, drag/drop, focus loss, scale, resize, and reopen/travel all matter. Test placement and input with the supported resolutions, UI scales, and window stacks.

## Options transactions

The [options shell](../godot-client/systems/native_stock_options.gd) provides categories, cross-category search, stock captions, client controls, and an edit baseline.

| Operation | Behavior |
| --- | --- |
| Open/search | Populate current values and filter/group settings without committing |
| Edit/preset | Stage supported settings; some display/live-preview operations can occur |
| Save | Validate drafts, finish required async identity/display operations, commit; show failures |
| Cancel | Discard drafts and restore previewed window mode where needed; wait for pending mode operations |
| Unavailable | Disable editing and explain missing or role-inapplicable behavior |

Graphics presets, resolution/refresh, UI scale, key defaults/OK/Cancel, licenses, download browsing/sorting/deletion/housekeeping, and menu/character actions have implemented paths. Capabilities and roles still constrain individual controls. Host-rule and campaign controls follow the current role and offline-support restrictions.

The broader [NWN-38](https://linear.app/nwnanalog/issue/NWN-38) acceptance remains open even though many component tickets are complete. Verify effective renderer/input/audio behavior, persistence, pending/failure states, and OS/device behavior.

## Inventory, icons, and trade

Item descriptors and active `baseitems.2da` supply grid/icon/model/palette inputs and actions. The [icon scene service](../godot-client/systems/native_item_icon_scene_service.gd) retains compatible scenes and batches changed viewport bindings. The inventory/session owner retains authoritative item state.

Server receipts decide placement, equipment, quantities, currency, and trade. A drag carries item/container identity; replacing a container must cancel an old held gesture. Pickup cursor state must survive drag/accept/reject/barter-close/cancel. Recent fixes address those scoped cursor/gesture cases.

Core inventory/equipment/merchant/barter actions work. Associate permissions, nested containers, paired equipment, quantities, changing range/control, interruption, and mixed-original-client outcomes remain broader scopes.

## Characters, spellbook, and HUD

Character menus use active rules/text and private drafts. Browser/vault completion is separate from [saved-character Customize](characters.md#existing-characters).

Spellbook pickup/drop/cancel work is **In Review** under [NWN-28](https://linear.app/nwnanalog/issue/NWN-28); the issue records the current implementation and remaining review. Records/Examine must respect disclosure. Party/possession, queues, effects/timers, tooltips, and health retain their own input/lifecycle coverage.

## Text, dialogue, and server NUI

Chat, replies, speech, names, and localized tokens combine received context with installed text/fonts. Missing class/race/world/player identity must remain unavailable. Token-provider work is **In Review** under [NWN-33](https://linear.app/nwnanalog/issue/NWN-33).

Recent dialogue changes fix scoped clipping/long-text layout. Complete styles, voices/cinematics, skip/cancel, keyboard, and scaling remain broader acceptance. Compare rendered glyphs and wrapping at matching font, scale, and viewport settings.

[native_nui.gd](../godot-client/systems/native_nui.gd) projects inline/resource-backed JUI and bind changes. Resource completions check window token/serial; closed/reopened windows cannot receive stale art. Typed interaction events return to the server. Classic-modal integration, popups, styles, pending resources, and travel remain part of complete acceptance.

## Review a change

Exercise mouse/keyboard, text focus, scroll/drag, selected/disabled/pending/error, Escape/cancel, resize/scale, stacking, and reopen/travel. Verify action results from received state.

[Parity](parity.md) maps the broader scopes. Historical GUI/control inventories remain in [the archive](archive.md); the inventories list resource/control locations for implementation and review.
