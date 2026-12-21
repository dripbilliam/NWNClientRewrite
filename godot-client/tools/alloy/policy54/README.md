# Private Policy54 trial

Use only on the isolated local NWN:EE 8193.37.17 test server. Set
`NWNX_ADDITIONAL_PLUGINS` to the absolute path of this directory when
configuring the repository's NWNX:EE Unified SDK. The CMake target
`Policy54` produces `NWNX_Policy54.so`.

Include `#include "nwnx_policy54"` in the private module script. Once the
client has advertised CX, call `NWNX_Policy54_Hold(oPC)` and then
`NWNX_Policy54_Release(oPC)` in separate steps. Each call checks the current
non-DM player and the value 1 for `cx_enabled` or `CX_ENABLED`. Conflicting
values are refused.

The two sends use device 54, minor 71, with exactly `free.enabled=0` and
`free.enabled=` respectively. The integer result and aggregate log indicate
server acceptance only. Verify receipt, enforcement and restoration in CX.
The plugin adds no event hooks or automatic commands.

## Repeating the two-login check

Use a disposable profile and a single player on an isolated server. Keep
the Windows stock DensePerf instance and its files separate. From the
repository root, stage the authored fixture with
`node scripts/create-dense-server-fixture.mjs --stage`, then run
`node godot-client/tools/alloy/policy54/module.mjs`. Only the private
`.cache/cx-policy54/modules/DensePerf.mod` copy gains area entry scripts.
Use the project lab's Linux server with the matching NWNX SDK and this
plugin, local characters, no reload when empty and public listing off.

The first entry into dense_a holds free camera off, dense_b releases it,
and returning to dense_a checks the new player's announcement with a
release. The module records the first successful send locally. Run the
generator with `--retain` to leave the hold active across travel instead.
That variant sends nothing on rejoin, whether DensePerf returns the player
to dense_b or starts in dense_a. The client must clear the hold itself.

For the isolated Wizard functional trial on loopback 5135, set
`NWNANALOG_ALLOY_DEVICE_CHECK=1` and `NWNANALOG_ALLOY_POLICY_CHECK` to
`release` or `retain` to match the staged copy. A lab relay that reopens
between logins can provide a readiness file path in
`NWNANALOG_ALLOY_RELAY_READY` with the new admission number. This applies
only to the private trial. Check both server send counts and each visit's
`device` receipt in the client report. Do not export any player profile,
game archive or server binary.
