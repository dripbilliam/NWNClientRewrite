# Characters and progression

Character menus combine received server policy, active base/server 2DA and TLK resources, and private native drafts. The client prepares proposals from those active rules and applies the server's received result.

Reviewed on **December 4, 2026**.

## Choose and preview a character

The lobby distinguishes local files, the app-owned vault, Workshop aliases, and server-vault entries. Preview and Play carry the displayed file identity or saved revision. A changed entry invalidates the pending selection. Server-vault policy hides and rejects inappropriate local choices.

Browser/vault edge-case work [NWN-40](https://linear.app/nwnanalog/issue/NWN-40) is complete for its supported player scope. It covers unusual filenames/aliases, bounded reads, changed-file checks, permitted deletion, rejection, content failure, and reconnect. The local receipt is recorded at `evidence/nwn-40-completion.md`. DM/admin vaults, creator coverage, and general connection reliability remain separate.

The appearance cache stores last-observed visual fields keyed by account, server, and selection. Character files and inventory state stay with their vault/session owners. [Storage](resources.md) explains the durable vault and disposable preview data.

## Creation workflow

The native creator supports source-driven controls, recommendations, private choices, appearance/voice preview, and typed BIC construction. [native_creation.gd](../godot-client/systems/native_creation.gd) and [native_creation_frontend.gd](../godot-client/systems/native_creation_frontend.gd) coordinate the flow; the active catalog supplies rules and text.

Class, race, package, skills, feats, spells, domains/schools, companions, portrait, colours, and information must retain original physical IDs and writer field types. Resolve selected controls back to their physical table IDs before writing. Recommendation logic must remain legal under the current server's tables.

Recorded cases cover Fighter/Wizard original-server creation, save, and reconnect; Cleric creation; and cached custom Warlock controls/BIC output. The Cleric reconnect case stopped at IPC before export. Further class/domain and custom-server checks are listed in the creation matrix.

Cancel retires private preparation and pending callbacks. Submitted proposals finish through the server-result path. Compare the saved/exported BIC with the received result, including server-normalized HP.

## Existing characters

**Saved-character Customize remains unavailable** under [NWN-19](https://linear.app/nwnanalog/issue/NWN-19). The preservation layer is groundwork, separate from the creator's functioning Appearance/Information path.

Completing Customize requires eligible saved-character loading, permitted portrait/appearance/information edits, cancel/back behavior, atomic storage, catalog refresh, and original-server admission of the saved copy. Preserve fields outside the permitted edit and keep stale previews away from the replacement entry.

## Level-up

[native_level_up.gd](../godot-client/systems/native_level_up.gd) and its class/attributes/skills/feats/spell/domain/school helpers prepare a private progression proposal. The flow includes recommendations, HP/RNG handling, spell counters, and correlated replies. Live character state changes only when authority confirms it.

Later base-rule cases cover Wizard advancement, Fighter multiclassing, Cleric new-class, and Sorcerer progression. Domain/School Recommended and pending-submit Cancel have implemented fixes.

The remaining matrix includes custom classes/server rules, spontaneous and no-scroll books, domains/schools, legal companion levels, higher-level variants, rejection, and original input/visual behavior. [NWN-20](https://linear.app/nwnanalog/issue/NWN-20) tracks that coverage.

## Validation and remaining work

Test the creator/progression controls against an unchanged owned original server and compare received state with independent saves/exports. Include cancel, rejection, reconnect, and resource changes.

[NWN-18](https://linear.app/nwnanalog/issue/NWN-18) tracks creation coverage; [NWN-21](https://linear.app/nwnanalog/issue/NWN-21) tracks cold/warm menu/progression stalls. Historical writer fields, control addresses, and exact receipts remain in [the archive](archive.md).
