# Director capture v1

## Record from the client

Open Game Options → Entity Inspector after the world appears. **Snapshot area** records one accepted presentation. **Record take** starts with the next accepted presentation. Close the inspector if desired, play normally, then reopen it and choose **Stop**. Travel or disconnect closes the segment. Wait for **Saved** and the first eight characters of the take ID. A failed or overloaded recording is incomplete. Only use folders with a complete manifest.

The default location is `%LOCALAPPDATA%\NWNAnalog\Director\Takes\<take_id>`. To choose another folder, set `NWNANALOG_DIRECTOR_OUTPUT` to an absolute path before launching the client. Each segment gets a new directory. Keep captures private. They include the visible in-game names of characters. Review a recording before sharing it.

The recorder is off by default. The offline loading player can request the same observer with `NWNANALOG_DIRECTOR_REPLAY=1` and its existing `--offline-replay=true` switch. This needs a replay that actually reaches the Alloy world presentation path. That route still needs a full replay test.

## Exchange files

* `manifest.json` describes a client disclosure, the world basis, timing, included and unavailable channels, counts and SHA-256 digests. Unknown data stays unknown. The writer publishes the complete manifest only after flushing and checking the other three files.
* `initial.json` holds time zero at sequence zero. A row has a local lifetime ID, kind, data and optional world pose. A pose carries position, xyzw quaternion, scale and space. A snapshot has zero duration and an empty event stream.
* `events.jsonl` uses integer presentation microseconds then sequence. Apply all rows at a timestamp in order. Each kind.start creates a local lifetime. A kind.update replaces its data, pose replaces the transform, and kind.stop removes that lifetime. An animation.event records an observed notification. A withdrawn object can reappear only under a fresh ID. Hold the previous sample between observations. The original game clock, where available, is separate.
* `resources.json` identifies local catalog bytes by resref, type and digest. Model references include known supermodel and material dependencies. Tile replacement requests can have no bound resource. The files contain no asset bytes or source paths.

For creatures, `data.modelName` is the character label from the visible in-game name lookup. It can be null. Studio uses it as the object label, retaining the actual model resref and a distinct ID for each lifetime. Identical names never merge two actors. The writer receives no raw game object IDs, login names, chat messages, UI records or network envelopes.

## Maintenance on main

Director capture ships with the normal client. Keep the inspector actions, native bindings and the observer following a successful world presentation together when updating CX. The area sun belongs to the environment channel. Its ambient and diffuse parts must never become additional local lamps. Only changes to NWNAnalog are needed for this integration.

Run the following after changing the inspector, client bindings, scene records, lighting, area lifecycle or capture format. Use the installed base key and staged DensePerf module. The staged DensePerf suite runs this check too.

```powershell
./alloy-host/verify.ps1 -DirectorCapture -Key '<install>/data/nwn_base.key'
```

The check rebuilds the selected host and extension, tests inspector controls at 800×600 and 1280×800, captures one snapshot and one 16-frame take in a fresh private folder, then checks both exports. It refuses stale area commands and overlapping recordings. Test output lives under `.cache/alloy-host/director/`. Keep it local. Check the same recording flow with the updated live client before promoting a new CX version.

## Check the private fixture

The headless script `res://tools/alloy/director_capture_check.gd` uses the installed game catalog and the staged DensePerf module under the local Alloy cache. It runs through the real client terrain, models, actor admission, movement and CX offscreen rendering. Its two equipped characters, labels and movement instructions are controlled test inputs. It does not join a multiplayer server.

After the script seals both folders, run the following from the project root with the private takes directory and the full take ID.

```powershell
node godot-client/tools/alloy/check-director-capture.mjs <directory> <take_id>
```

The check verifies content hashes, initial state, ordered events, lifetime replacement, character labels, movement, terrain rotations, props, lights and resource digests. It also checks for selected prohibited fields. It cannot prove every possible source is safe to share.

## Limits

Observations are sampled at accepted presentations. Starts and stops entirely between samples, unsupported audio sources, authoritative combat outcomes, exact initial effect age, particle seeds, precise death and withdrawal causes and procedural joints can be unavailable. Inspect the manifest before editing. No audio or combat event is invented to fill a gap. The first DensePerf trial covers equipment, movement and ID reuse. It does not exercise the complete spell, impact, door, override and audio scenario.
