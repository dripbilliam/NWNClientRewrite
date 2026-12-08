# Resources, storage, caches, and audio

NWNAnalog keeps original game inputs, downloaded server content, disposable derived data, and durable player settings in different stores. Resource selection remains session-specific even when bytes or decoded results can be shared. Godot owns native catalog/decoding/preparation; Node retains content download, settings, and character-vault services.

Reviewed against source on **December 4, 2026**. The tables below list the development and portable-preview paths used by the current bootstrap.

## Resource resolution

A resource request identifies a name and numeric resource type. [session_catalog.gd](../godot-client/systems/native_data/session_catalog.gd) mounts the supplied installation, active archive descriptors, enabled Workshop roots, NWSync manifests, and selected loose directories. [resource_catalog.gd](../godot-client/systems/native_data/resource_catalog.gd) sorts layers by descending priority, retaining insertion order for equal priorities.

The catalog compiles the first winning layer for each resource key into a lookup map. Consumers use that binding until a catalog or alias change invalidates it.

| Default layer | Priority/behavior in the current native session builder |
| --- | --- |
| Portrait directories | Type-restricted portrait lookup: install at 90,000,000; profile/Workshop from 91,000,000 downward |
| Admitted NWSync manifests | 40,000,000 plus descriptor order |
| Explicit session archives | Descriptor-supplied priority; default 30,000,000 |
| Additional enabled Workshop HAKs | From 29,000,000 downward; already registered archives are skipped |
| Profile/install/Workshop overrides | From 10,000,000 downward in the builder's ordered directory list |
| Localized, retail, and base KEY indexes | 3,000,000; 2,000,000; 1,000,000 respectively, when present/required |
| Loose music fallback | Type-restricted BMU lookup below installed archives/overrides |
| Loose ambient fallback | Separate audio catalog/cache view, so a fallback WAV does not contaminate ordinary WAV resolution |

Session archive descriptors can override the default priorities in this table. Portrait aliases, visual aliases, language, disabled Workshop entries, and type restrictions also participate.

Mounting reads indexes and builds bindings. Payload reads occur on demand. Worker forks share published immutable indexes and open independent payload handles. Index identity hashes table bytes, including changes that preserve archive size and timestamp.

## Native formats and dependency identity

Native readers cover KEY/BIF, ERF/MOD/HAK, GFF/BIC, 2DA/TLK, binary/ASCII models, images/palettes, and audio inputs. Counts, offsets, physical table row IDs, encodings, default tokens, and zero-length resource existence matter to compatibility. Rules consumers retain the physical class/item IDs from the active server's tables.

A model's dependencies include more than MDL bytes: supermodels, textures, TXI inputs, palettes, and relevant output variants can change the prepared result. Reuse must preserve both winning lookup decisions and dependency bytes. See [rendering](rendering.md) for how the resulting bundles become live placements.

## Storage map

Paths using `user://` resolve through Godot's user-data directory. Resolve them with Godot's user-data path APIs. In the portable preview, the bootstrap redirects APPDATA/LOCALAPPDATA beneath the selected data root's `Godot/` directory; Godot then applies its normal application-specific user-data layout.

| Data | Development route | Portable preview |
| --- | --- | --- |
| Original installation | Workspace-derived `../FullDecomp/NwnRootInstall` | Explicit path selected in launcher Settings |
| Original NWN Documents/profile | Bootstrap-discovered Documents folder | Explicit selected Documents folder |
| Path selection | Development bootstrap conventions | `Data/config/folders.txt`; alternate data-root pointer in bundle's `launcher-data.txt` |
| Host settings/login profiles | Electron settings directory, `client-settings.json` | `Data/config/client-settings.json` |
| App-owned character vault | Settings directory's `network-characters/` | `Data/config/network-characters/` |
| Client NWSync downloads | `<NWN Documents>/replacement-client/server-content/` | `Data/cache/nwsync/` |
| Original installed NWSync | `<NWN Documents>/nwsync/`, read through helper | Same selected profile input; separate from app-owned download cache |
| Native decoded/prepared cache | `user://native-prepared-v2/` by default | Same logical `user://` path under redirected Godot data |
| Verified NWSync raw-byte cache | `user://native-original-bytes-v1/` | Same logical path under redirected Godot data |
| Last observed character appearance | `user://character-appearance-v1/` | Same logical path under redirected Godot data |
| Native options/window/chat preferences | Godot `user://` config files | Godot application user-data subtree under `Data/Godot/` |
| Host/native diagnostics | Workspace report/runtime-log locations used by the launch | `Data/logs/` and route-specific report subdirectories |
| Temporary tickets/session files | Development temp/run locations | `Data/sessions/` through redirected TEMP/TMP |
| Documents backups | Portable backup workflow when used | `Data/Backups/` |

Here `Data` means the **selected** data root; the launcher can place it outside the executable's folder. The portable launcher remembers an alternate root in `launcher-data.txt` beside the bundle. That pointer still requires a writable bundle location when saving a changed selection; a fully read-only install-location workflow remains a release test.

The original game/profile supplies external content. Keep a separate backup of that source; the app-owned cache stores downloads and derived data.

## Memory residency and concurrent reads

[resource_residency.gd](../godot-client/systems/native_data/resource_residency.gd) owns process-level immutable index, binding, decoded-data, and synced-byte stores. Catalog-local stores retain their own request bindings and prepared data.

| Tier | What it avoids | Identity/lifetime rule |
| --- | --- | --- |
| Index residency | Re-reading/re-decoding archive or manifest tables | Actual source/index identity; immutable after publication |
| Ordered bindings | Recompiling the winning resource map | Exact ordered layer identities |
| Source-byte residency | Re-reading the same winning payload | Catalog request identity plus verified content |
| Decoded/prepared memory | Parsing or expanding compatible data again | Decoder/content identity and store generation |
| Live render resource pool | Recreating compatible meshes/textures/templates | GPU/content identity plus active leases; see rendering guide |

[preparation_store.gd](../godot-client/systems/native_data/preparation_store.gd) coalesces simultaneous requests: one leader loads/decodes while followers wait for the same generation's result. Mutable callers receive private graph copies unless a path deliberately accepts immutable shared data. Clearing a store advances its epoch, and publication rejects completions from an older epoch.

Raw-byte stores share an aggregate payload budget, with a default requested fraction of 12.5% of physical memory when applied. The accepted range is 1–80%, with a 64 MiB floor and validation against already retained bytes. This budget accounts for retained raw payloads. Decoded containers, native objects, textures, meshes, driver allocations, and other application state are additional costs.

Current process stores have separate thresholds: index/binding stores each start at 256 MiB, decoded data at 1 GiB, and catalog prepared data uses accounting-dependent thresholds. Stores allocate as entries arrive and evict when their thresholds are reached. Retained-container accounting includes costs absent from serialized-byte counts.

Eviction detaches cached references; live consumers retain their owned data until release. Large Variant graphs are released outside shared cache locks to avoid blocking unrelated catalog operations during recursive destruction.

## Prepared disk cache

[prepared_cache.gd](../godot-client/systems/native_data/prepared_cache.gd) stores data-only Godot Variants. Its key combines the cache revision, engine-version hash, decoder identifier, and source SHA-256. Dependency-sensitive higher-level preparation supplies the relevant input identity.

Each file uses an `NWNC` header, format version, bounded payload length, and SHA-256 payload checksum. Loading also validates revision/source/decoder fields before returning the dictionary. The serialized payload limit is 256 MiB per entry. Total disk usage is managed separately.

Writes serialize and checksum into a uniquely named temporary file, flush it, then publish through a destination-specific synchronization gate. Verified-publication metadata reduces repeat work. Payload checksums detect corruption, including same-length edits. A rejected entry sends the caller back to source preparation where supported.

The [prepared write queue](../godot-client/systems/native_data/prepared_write_queue.gd) moves optional model/raw-byte publication and maintenance away from the critical asset path. It bounds packet count and retained bytes. A full queue skips the optional cache write and lets asset publication continue.

## NWSync downloads, installed reuse, and raw bytes

The host's [NWSync service](../electron/nwsync_content.mjs) handles required-content download/admission. Godot's [nwsync_store.gd](../godot-client/systems/native_data/nwsync_store.gd) resolves mounted manifest entries, reads payloads, decompresses/verifies them, and supplies the existing format readers.

The installed SQLite-backed store is read through `nwn-content-reader.exe`. A shared installed-manifest reader tracks source generation and can reuse a resident manifest while that identity matches. Payload readers use a bounded pool (four slots in the current store), which bounds the number of concurrent helper processes. The original database stays a separate input.

The optional [source_bytes_cache.gd](../godot-client/systems/native_data/source_bytes_cache.gd) stores verified raw payloads as lowercase 40-character SHA-1 content identities ending in `.raw`. It checks expected length and hashes before accepting a hit. Invalid/missing entries fall back to the canonical source. Default limits are 64 MiB per entry and a 2 GiB pruning target; entries contain the verified source payload.

Raw writes use unique `.part` files followed by rename. Pruning considers only owned, correctly named regular files in the configured root, skips links, and removes older entries until within the target. Raw/prepared cache roots are rejected inside the source workspace.

## Prework and storage maintenance

**Options → Prework** lets the player prepare selected installed/downloaded content, cancel preparation, inspect saved output, and clear saved prework. Preparation runs from the menu independently of server admission. [prework_store.gd](../godot-client/systems/native_data/prework_store.gd) records dependency bytes, lookup and absence facts, schema/processor identity, and engine identity so a saved bundle is reusable only when its inputs still match.

Prework, prepared disk entries, raw bytes, and NWSync downloads are different stores. Clearing derived preparation can require rebuilding without requiring a content redownload. Removing a download manifest changes the available app-owned content; reclaiming unreferenced blobs is a separate action.

The storage UI inventories downloads and supports sorting, selected manifest deletion, and housekeeping. [nwsync_storage_maintenance.gd](../godot-client/systems/native_storage/nwsync_storage_maintenance.gd) validates the app cache root and takes an exclusive cache lease before destructive maintenance. Active readers hold shared leases through [nwsync_cache_lease.gd](../godot-client/systems/native_storage/nwsync_cache_lease.gd). Maintenance rejects unsafe/changed selections and the original installed SQLite store.

## Durable settings, credentials, characters, and backups

Settings and character entries are durable user data. [client_settings.mjs](../electron/client_settings.mjs) stores preferences/login profiles; [network_character_vault.mjs](../electron/network_character_vault.mjs) owns versioned character entries and content-addressed blobs. Local preview/Play must remain pinned to the displayed file or saved-vault revision. Server-vault characters remain under server policy.

New Windows login records use the native current-user DPAPI helper. A protected key copied to a different account or machine can require re-entry. The portable importer offers preferences and saved logins separately, records each category once per selected data root, backs up replaced preferences, and retains existing portable logins. Legacy protected keys can require re-entry.

The character-appearance cache stores bounded **last observed visual data**, scoped to account/server/selection. BIC files, inventory, and credentials remain with their vault, session, and settings owners.

Use the portable launcher's **Back Up** for the selected NWN Documents folder. NWSync inclusion is opt-in; incomplete copies keep a `.partial` suffix. Back up the NWNAnalog data root separately to retain application settings and character entries. See [backup and restore](../PORTABLE-WINDOWS.md#backup-and-restore) before moving or replacing durable application data.

## Audio resources and lifetime

[area_audio.gd](../godot-client/systems/native_render/area_audio.gd) resolves area music/ambience from installed tables and area day/night/fade state. [native_server_audio_streams.gd](../godot-client/systems/native_server_audio_streams.gd) owns server-script stream slots at connection scope, allowing eligible playback/gain state to survive area travel. Character voices and other sound consumers use the same resource identity rules.

 Complete placed/animation sounds, mixer priority, pause, codecs, devices, and preference behavior still need broader acceptance under [NWN-47](https://linear.app/nwnanalog/issue/NWN-47).

## Invalidation and diagnosis

When content changes, identify the failing tier before clearing everything:

1. Confirm the active catalog's winning provider and resource type.
2. Check source/dependency hashes, alias revision, manifest generation, and decoder/schema identity.
3. Distinguish a raw-byte miss from a decode/prework miss and from GPU publication failure.
4. On travel/reconnect, check connection/area/catalog tokens before accepting a late completion.
5. Clear only app-owned derived data relevant to the problem, with readers/writers retired through the supported workflow.

When reproducing loading behavior, record which disk, memory, GPU, and shader tiers were retained and which resource layer won lookup. [Performance](performance.md) defines measurements for each phase.
