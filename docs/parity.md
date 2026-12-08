# Playable parity and remaining work

This guide maps durable compatibility scopes to the tracker. Source and original issue states were reviewed on **December 4, 2026**. The table is a dated tracker snapshot; use the linked issues for subsequent updates.

The client has working core multiplayer paths. Remaining issues cover missing functionality, partial implementation, and test coverage. Each completed issue records the behavior and cases it closes.

## Completed and active work

- [NWN-15](https://linear.app/nwnanalog/issue/NWN-15), the expanded handoff-proof validation fix, is **Done**. The old capture-size failure is historical.
- [NWN-40](https://linear.app/nwnanalog/issue/NWN-40), supported player browser/vault edge cases, is **Done**. The local receipt `evidence/nwn-40-completion.md` lists the tested cases.
- Many options components are complete: category/search shell, save/cancel/reset, presets, display controls, key actions, licenses, storage, and menu actions. The broader [NWN-38](https://linear.app/nwnanalog/issue/NWN-38) acceptance remains open. See [interface](interface.md).
- Spellbook gestures (NWN-28), text-token/localization work (NWN-33), and barter acceptance (NWN-25) are **In Review**. Earlier blanket missing-feature descriptions need their later evidence.
- The portable preview exists and the normal runtime selects accepted Core E. Native-service migration and clean-machine/gameplay release tests remain on the backlog.

The tracker contains mirrored/duplicate tickets whose titles quote older IDs and statuses. The table follows the original NWN-14–59 issue IDs. Follow those original issues when resolving the state of a canceled mirror.

## Completion contract

1. Exercise normal native entry with current base/server resources and unchanged server authority.
2. Pair original/replacement clients where interoperability matters; compare received state and independent saves/exports.
3. Exercise the controls and their selected, disabled, pending, and error states.
4. Include cold/warm entry, prolonged play, rejection/cancel, pending resources/effects, repeated travel, and reconnect.
5. Verify complete scene/effects and representative frame times at matched camera, input, resolution, and settings.
6. Retire connections, workers, models, GPU resources, and callbacks without contaminating later scopes.

## Multiplayer scope map

Tracker state is recorded at the review date. Todo includes functioning features with outstanding work or test cases.

| Issue | Scope | Tracker state |
| --- | --- | --- |
| [NWN-14](https://linear.app/nwnanalog/issue/NWN-14/resolve-intermittent-gameplay-disconnects-and-stalled-world-entry) | Resolve intermittent gameplay disconnects and stalled world entry | Todo |
| [NWN-15](https://linear.app/nwnanalog/issue/NWN-15/restore-complete-character-continuity-validation-for-handoffs) | Restore complete character-continuity validation for handoffs | Done |
| [NWN-16](https://linear.app/nwnanalog/issue/NWN-16/complete-cross-server-cancellation-failure-recovery-and-character) | Complete cross-server cancellation, failure recovery and character continuity | Todo |
| [NWN-17](https://linear.app/nwnanalog/issue/NWN-17/close-remaining-crash-and-shutdown-lifetime-failures) | Close remaining crash and shutdown-lifetime failures | Todo |
| [NWN-18](https://linear.app/nwnanalog/issue/NWN-18/complete-character-creation-across-base-and-active-server-rules) | Complete character creation across base and active-server rules | Todo |
| [NWN-19](https://linear.app/nwnanalog/issue/NWN-19/enable-the-existing-character-customize-workflow) | Enable the existing-character Customize workflow | Todo |
| [NWN-20](https://linear.app/nwnanalog/issue/NWN-20/complete-class-specific-and-custom-server-level-up-parity) | Complete class-specific and custom-server level-up parity | Todo |
| [NWN-21](https://linear.app/nwnanalog/issue/NWN-21/remove-remaining-character-menu-and-progression-stalls) | Remove remaining character-menu and progression stalls | Todo |
| [NWN-22](https://linear.app/nwnanalog/issue/NWN-22/enable-permitted-item-actions-in-associate-inventory) | Enable permitted item actions in associate inventory | Todo |
| [NWN-23](https://linear.app/nwnanalog/issue/NWN-23/finish-inventory-equipment-and-nested-container-behavior) | Finish inventory, equipment and nested-container behavior | Todo |
| [NWN-24](https://linear.app/nwnanalog/issue/NWN-24/complete-merchant-transactions-and-failure-state-parity) | Complete merchant transactions and failure-state parity | Todo |
| [NWN-25](https://linear.app/nwnanalog/issue/NWN-25/finish-mixed-client-barter-and-trade-interruption-cases) | Finish mixed-client barter and trade interruption cases | In Review |
| [NWN-26](https://linear.app/nwnanalog/issue/NWN-26/complete-quickbar-bindings-and-context-specific-radial-menus) | Complete quickbar bindings and context-specific radial menus | Todo |
| [NWN-27](https://linear.app/nwnanalog/issue/NWN-27/complete-skill-tool-trap-and-crafting-action-coverage) | Complete skill, tool, trap and crafting action coverage | Todo |
| [NWN-28](https://linear.app/nwnanalog/issue/NWN-28/complete-original-spellbook-pickup-cancel-and-drop-gestures) | Complete original spellbook pickup, cancel and drop gestures | In Review |
| [NWN-29](https://linear.app/nwnanalog/issue/NWN-29/complete-character-record-details-disclosure-and-examine-fidelity) | Complete character-record details, disclosure and Examine fidelity | Todo |
| [NWN-30](https://linear.app/nwnanalog/issue/NWN-30/finish-party-associate-and-possession-state-parity) | Finish party, associate and possession state parity | Todo |
| [NWN-31](https://linear.app/nwnanalog/issue/NWN-31/complete-hud-queue-effects-tooltips-and-health-state-acceptance) | Complete HUD queue, effects, tooltips and health-state acceptance | Todo |
| [NWN-32](https://linear.app/nwnanalog/issue/NWN-32/complete-chat-history-input-formatting-and-session-retention) | Complete chat history, input, formatting and session retention | Todo |
| [NWN-33](https://linear.app/nwnanalog/issue/NWN-33/complete-native-text-token-providers-and-localization-coverage) | Complete native text-token providers and localization coverage | In Review |
| [NWN-34](https://linear.app/nwnanalog/issue/NWN-34/finish-overhead-speech-and-nameplate-visual-acceptance) | Finish overhead speech and nameplate visual acceptance | Todo |
| [NWN-35](https://linear.app/nwnanalog/issue/NWN-35/complete-conversation-input-cinematic-and-presentation-parity) | Complete conversation input, cinematic and presentation parity | Todo |
| [NWN-36](https://linear.app/nwnanalog/issue/NWN-36/finish-map-journal-and-populated-world-message-workflows) | Finish map, journal and populated world-message workflows | Todo |
| [NWN-37](https://linear.app/nwnanalog/issue/NWN-37/complete-server-nui-behavior-and-classic-window-input-integration) | Complete server NUI behavior and classic-window input integration | Todo |
| [NWN-38](https://linear.app/nwnanalog/issue/NWN-38/finish-effective-options-video-modes-and-pregame-settings) | Finish effective options, video modes and pregame settings | Todo |
| [NWN-39](https://linear.app/nwnanalog/issue/NWN-39/complete-native-cursors-and-target-eligibility-across-contexts) | Complete native cursors and target eligibility across contexts | Todo |
| [NWN-40](https://linear.app/nwnanalog/issue/NWN-40/finish-connection-browser-and-character-vault-edge-cases) | Finish connection browser and character-vault edge cases | Done |
| [NWN-41](https://linear.app/nwnanalog/issue/NWN-41/complete-movement-collision-and-latency-correction-parity) | Complete movement, collision and latency-correction parity | Todo |
| [NWN-42](https://linear.app/nwnanalog/issue/NWN-42/complete-portal-trigger-and-zone-edge-travel-acceptance) | Complete portal, trigger and zone-edge travel acceptance | Todo |
| [NWN-43](https://linear.app/nwnanalog/issue/NWN-43/complete-combat-animation-timing-and-mixed-encounter-parity) | Complete combat animation, timing and mixed encounter parity | Todo |
| [NWN-44](https://linear.app/nwnanalog/issue/NWN-44/resolve-chained-special-attacks-and-complete-hit-or-weapon-effects) | Resolve chained special attacks and complete hit or weapon effects | Todo |
| [NWN-45](https://linear.app/nwnanalog/issue/NWN-45/complete-death-respawn-and-rest-or-recovery-workflows) | Complete death, respawn and rest or recovery workflows | Todo |
| [NWN-46](https://linear.app/nwnanalog/issue/NWN-46/implement-remaining-procedural-visual-programs-and-camera-shake) | Implement remaining procedural visual programs and camera shake | Todo |
| [NWN-47](https://linear.app/nwnanalog/issue/NWN-47/complete-gameplay-audio-sources-mixer-policy-and-device-acceptance) | Complete gameplay audio sources, mixer policy and device acceptance | Todo |
| [NWN-48](https://linear.app/nwnanalog/issue/NWN-48/complete-weather-lightning-audio-and-timer-behavior) | Complete weather lightning, audio and timer behavior | Todo |
| [NWN-49](https://linear.app/nwnanalog/issue/NWN-49/connect-and-accept-native-visibility-los-and-tile-fog-collection) | Connect and accept native visibility, LOS and tile-fog collection | Todo |
| [NWN-50](https://linear.app/nwnanalog/issue/NWN-50/finish-gameplay-lighting-vision-shadows-and-material-coverage) | Finish gameplay lighting, vision, shadows and material coverage | Todo |
| [NWN-51](https://linear.app/nwnanalog/issue/NWN-51/accept-whole-character-highlighting-and-large-scene-surface-fixes) | Accept whole-character highlighting and large-scene surface fixes | Todo |
| [NWN-52](https://linear.app/nwnanalog/issue/NWN-52/finish-elevated-and-overlapping-surface-movement-acceptance) | Finish elevated and overlapping-surface movement acceptance | Todo |
| [NWN-53](https://linear.app/nwnanalog/issue/NWN-53/complete-active-content-precedence-and-native-resource-compatibility) | Complete active-content precedence and native resource compatibility | Todo |
| [NWN-54](https://linear.app/nwnanalog/issue/NWN-54/finish-normal-client-dense-scene-loading-and-frame-time-acceptance) | Finish normal-client dense-scene loading and frame-time acceptance | Todo |
| [NWN-55](https://linear.app/nwnanalog/issue/NWN-55/audit-and-close-unsupported-gameplay-message-coverage) | Audit and close unsupported gameplay-message coverage | Todo |

## Later full-client phases

These remain outside the current multiplayer delivery focus.

| Issue | Scope | Tracker state |
| --- | --- | --- |
| [NWN-56](https://linear.app/nwnanalog/issue/NWN-56/implement-and-accept-native-single-player-campaign-play-and-saves) | Implement and accept native single-player campaign play and saves | Backlog |
| [NWN-57](https://linear.app/nwnanalog/issue/NWN-57/complete-remaining-native-services-and-standalone-client-delivery) | Complete remaining native services and standalone client delivery | Backlog |
| [NWN-58](https://linear.app/nwnanalog/issue/NWN-58/restore-lan-discovery-and-new-or-saved-game-hosting) | Restore LAN discovery and new or saved game hosting | Backlog |
| [NWN-59](https://linear.app/nwnanalog/issue/NWN-59/complete-dm-and-administrator-role-specific-workflows) | Complete DM and administrator role-specific workflows | Backlog |

## Evidence and history

The November 9 audit covered a bounded source/evidence review. Its socket-free batch passed 82 of 90 tests; eight failures reproduced the handoff capture defect that was later fixed. The batch covered socket-free tests. GPU, original-server, and mixed-client tests had separate runs. Retain these counts with the November 9 audit.

Original note paths and hashes resolve through [the documentation archive](archive.md). Generated reports/captures and local tests were subsequently removed from version control or archived under local evidence roots; not every old path exists in a clone. Retain original receipts and hashes with their recorded revision.

Use [networking](networking.md), [characters](characters.md), [gameplay](gameplay.md), [interface](interface.md), [rendering](rendering.md), [storage](resources.md), and [performance](performance.md) for behavior and owners. Changing task state belongs in the tracker; numerical performance must retain its actual source/runtime/workload scope.
