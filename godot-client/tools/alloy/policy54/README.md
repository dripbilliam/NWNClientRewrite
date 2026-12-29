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

## Verifying the live client

Use the existing private WSL lab from the common repository root. Keep the
Windows DensePerf instance stopped on port 5135. Run the module generator
from that root, even when the client is in a linked worktree. The generator
uses the staged DensePerf module in that root and the adjacent game install.
With the server stopped, save any existing private module before changing
variants. Never write the server vault, original module or player profiles.

Launch the existing supervisor from its own terminal with the full path
so the client can verify the process and the loopback relay it owns.

```powershell
node (Resolve-Path .cache/cx-policy54/serve55.mjs).Path
```

Wait for admission 1. In a fresh PowerShell process at the client worktree
root, select the matching mode. Run only with an available secondary
monitor and no user game open. Use `retain` with `--retain`, or `release`
with the default module. The private diagnostic uses four light shadows
and no timing. These variables apply only to the disposable client.

```powershell
$mode = 'retain'
$run = 'alloy-join-functional-gui39policy54-' + [guid]::NewGuid().ToString('N').Substring(0,12)
$common = git rev-parse --path-format=absolute --git-common-dir
$env:NWNANALOG_ALLOY_RELAY_READY = Join-Path (Split-Path -Parent $common) '.cache/cx-policy54/ready55.json'
$env:NWNANALOG_ALLOY_POLICY_CHECK = $mode
$env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK = '1'
$env:NWNANALOG_ALLOY_DEVICE_CHECK = '1'
$env:NWNANALOG_ALLOY_SELF_CHECK = '1'
$env:NWNANALOG_ALLOY_SELF_PROFILE = Join-Path (Get-Location) ".cache/alloy-host/trial-profiles/$run"
$env:NWN_DO_NOT_NAT_PUNCH = '1'
$env:NWNANALOG_CATALOG_TEST_INSTALL = (Resolve-Path (Join-Path (Split-Path -Parent $common) '../FullDecomp/NwnRootInstall')).Path
$env:DOTNET_ROOT = Join-Path (Get-Location) '.cache/alloy-toolchain/dotnet'
$profileFolder = New-Item -ItemType Directory -Path $env:NWNANALOG_ALLOY_SELF_PROFILE -ErrorAction Stop
[IO.File]::WriteAllLines((Join-Path $profileFolder.FullName 'cx.cfg'), [string[]]@('post.scale=1','general.commands=1','photo.enabled=1'))
& ./godot-client/join-native.ps1 -AlloyRenderer -AlloyLiveCheck -LocalOnly -Server 127.0.0.1:5135 -ShadowLights 4 -DetailedProfiling off -Run $run
```

Press Enter in the supervisor terminal after the second disconnect. Confirm
clean shutdown and no remaining relay before changing modules. Check the
client report and its `device` receipts alongside the server send total.

| Mode | Successful sends | Messages on entry, travel, rejoin | Holds on entry, travel, rejoin |
| --- | ---: | --- | --- |
| `retain` | 1 | 1, 1, 0 | 1, 1, 0 |
| `release` | 3 | 1, 2, 1 | 1, 0, 0 |

The session must persist across travel and change on rejoin. Both
disconnects must clear every hold. Check for zero public connections,
remaining workers, engine errors and failed sends. Restore the saved
private module after stopping the lab. Keep the game data, player profile
and server binaries local.
