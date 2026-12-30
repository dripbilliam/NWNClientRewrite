#Requires -Version 7.2
# Called by check-startup.ps1 inside its isolated VS and .NET environment.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BuildRoot,
    [Parameter(Mandatory)][string]$Key,
    [Parameter(Mandatory)][string]$RustLibrary,
    [string]$BarterReceipt,
    [string]$DialogModule,
    [switch]$CheckNuiChild,
    [switch]$CheckPlateInput,
    [string]$PlateActor,
    [string]$CombatReports,
    [string]$CombatWire,
    [string]$AttackWire,
    [switch]$CheckMissingWaterNoise,
    [switch]$CheckMovies,
    [switch]$MenuOnly
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$stage = (Resolve-Path -LiteralPath $BuildRoot).Path
if ($stage -eq $root -or !$IsWindows) { throw 'Expected an isolated Windows build.' }
$source = Join-Path $root 'godot-client'
$native = Join-Path $stage '.cache/alloy-host/native'
$work = Join-Path $stage 'references/cx-standalone-pose'
$fixture = Join-Path $stage '.cache/texture-session'
$project = Join-Path $fixture 'godot-client'
$tools = Join-Path $root '.cache/alloy-toolchain/dotnet'
$bin = Join-Path $fixture '.cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64'
$extension = Join-Path $project '.cache/alloy'
$game = Split-Path -Parent (Split-Path -Parent (Resolve-Path -LiteralPath $Key).Path)
if ((Resolve-Path -LiteralPath "$game/data/nwn_base.key").Path -ne (Resolve-Path -LiteralPath $Key).Path) {
    throw 'Expected the base installation KEY.'
}
# CX's atlas needs the real client's TrueType exports, even when run headless.
$runtime = Get-Content -LiteralPath "$source/tools/alloy/gui-runtime.json" -Raw | ConvertFrom-Json
$godot = Join-Path $source $runtime.relative
if ((Get-FileHash -LiteralPath $godot).Hash -ne $runtime.sha256) {
    throw 'Unexpected Alloy UI runtime.'
}
foreach ($folder in $bin, $extension, "$project/tools/alloy") {
    [void][IO.Directory]::CreateDirectory($folder)
}
# The extension locates its own repo-relative runtime. Keep the regular host and DLL untouched.
foreach ($dir in 'host/fxr/10.0.16', 'shared/Microsoft.NETCore.App/10.0.16') {
    $destination = "$fixture/.cache/alloy-toolchain/dotnet/$dir"
    [void][IO.Directory]::CreateDirectory($destination)
    Get-ChildItem -LiteralPath "$tools/$dir" -File | Copy-Item -Destination $destination -Force
}
# Always pair the managed checks with their own Kiwi and CX exception frames.
& "$root/alloy-host/build-nui.ps1" -OutputDirectory "$fixture/native" -CxRoot $work
$buildLog = Join-Path $fixture 'build.txt'
& "$tools/dotnet.exe" build "$PSScriptRoot/StartupCheck.csproj" -c Release -o $bin `
    -p:AssemblyName=NWNAnalog.AlloyHost "-p:BaseIntermediateOutputPath=$fixture/obj/" `
    "-p:Cx=$work" "-p:NativeFolder=$native" "-p:RustLibrary=$RustLibrary" `
    "-p:RuntimeFolder=$native/runtime" "-p:NuiLibrary=$fixture/native/nwnnui.dll" `
    "-p:RestoreSources=$env:NUGET_PACKAGES" -p:UseSharedCompilation=false -p:NuGetAudit=false --verbosity quiet *> $buildLog
if ($LASTEXITCODE) { Get-Content $buildLog -Tail 14; throw 'Texture session build failed.' }
if ((Get-FileHash "$bin/nwnnui.dll").Hash -ne (Get-FileHash "$fixture/native/nwnnui.dll").Hash) { throw 'Wrong Kiwi library.' }
if ((Get-FileHash "$bin/cxrs.dll").Hash -ne (Get-FileHash $RustLibrary).Hash) { throw 'Wrong Rust library.' }
$storeSource = @()
if ($env:NWNANALOG_CONTENT_SOURCE_ROOT) { $storeSource = @('-SourceRoot', $env:NWNANALOG_CONTENT_SOURCE_ROOT) }
& (Get-Process -Id $PID).Path -NoProfile -File "$root/scripts/build-content-reader.ps1" `
    -IfNeeded -AlloyStore -OutputDirectory "$native/nwsync" @storeSource
if ($LASTEXITCODE) { throw 'NWSync store build failed.' }
foreach ($name in 'nwnsync_store.dll', 'zstd-LICENSE.txt') {
    Copy-Item -LiteralPath "$native/nwsync/$name" -Destination $bin -Force
    if ((Get-FileHash -LiteralPath "$bin/$name").Hash -ne (Get-FileHash -LiteralPath "$native/nwsync/$name").Hash) {
        throw "Texture session dependency differs from NWSync build: $name"
    }
}

$headers = "$tools/packs/Microsoft.NETCore.App.Host.win-x64/10.0.16/runtimes/win-x64/native"
Push-Location -LiteralPath $extension
try {
    & cl.exe /nologo /DNWNANALOG_STANDALONE /DNWNANALOG_TEXTURE_CHECK /O2 /EHsc /W4 /WX /std:c++17 /MD /LD `
        /I "$source/.tools/extension-api" /I $headers "$source/tools/alloy/alloy.cpp" /Fe:alloy.dll /link /INCREMENTAL:NO
    if ($LASTEXITCODE) { throw 'Texture extension build failed.' }
} finally { Pop-Location }
# Stage only the fixture and the scripts it references.
$queue = [Collections.Generic.Queue[string]]::new()
$visited = [Collections.Generic.HashSet[string]]::new()
$queue.Enqueue('tools/alloy/texture_locations_check.gd')
$queue.Enqueue('tools/alloy/cursor_inputs_check.gd')
$queue.Enqueue('tools/alloy/menu_pin_check.gd')
$queue.Enqueue('tools/alloy/spell_catalog_check.gd')
$queue.Enqueue('tools/alloy/chat_clock_check.gd')
$queue.Enqueue('tools/alloy/glow_inputs_check.gd')
$queue.Enqueue('tools/alloy/chat_send_check.gd')
if ($DialogModule) { $queue.Enqueue('tools/alloy/dialog_inputs_check.gd') }
while ($queue.Count) {
    $script = $queue.Dequeue()
    if (!$visited.Add($script)) { continue }
    $path = Join-Path $source $script
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent "$project/$script"))
    Copy-Item -LiteralPath $path -Destination "$project/$script" -Force
    foreach ($match in [regex]::Matches([IO.File]::ReadAllText($path), '(?:(?:preload|load)\(|extends\s+)"res://([a-zA-Z0-9_/-]+\.gd)"')) {
        $queue.Enqueue($match.Groups[1].Value)
    }
}
# The on-demand item labels use the same byte decoder as the live TLK.
[void][IO.Directory]::CreateDirectory("$project/data")
Copy-Item -LiteralPath "$source/systems/native_data/feedback_descriptors.json" -Destination "$project/systems/native_data" -Force
Copy-Item -LiteralPath "$source/data/native_text_codepages.json" -Destination "$project/data" -Force
Copy-Item -LiteralPath "$source/tools/alloy/alloy.gdextension" -Destination "$project/tools/alloy" -Force
[IO.File]::WriteAllText("$project/project.godot", "config_version=5`n[application]`nconfig/name=`"NWNAnalogTextureCheck`"`n")
[void][IO.Directory]::CreateDirectory("$project/.godot")
# This isolated project includes only explicit script loads and has no global classes.
[IO.File]::WriteAllText("$project/.godot/global_script_class_cache.cfg", "list=[]`n")
$env:NWNANALOG_BARTER_RECEIPT = if ($BarterReceipt) { (Resolve-Path -LiteralPath $BarterReceipt).Path } else { $null }
$env:NWNANALOG_ALLOY_VOICE_MENU_CHECK = '1'
$env:NWNANALOG_PLATE_ACTOR = $null
if ($PlateActor) {
    if (!$CheckPlateInput) { throw 'The disclosed actor needs the installed plate inputs.' }
    $env:NWNANALOG_PLATE_ACTOR = (Resolve-Path -LiteralPath $PlateActor).Path
}
$env:NWNANALOG_ATTACK_WIRE = $null
if ($AttackWire) {
    if (!$CombatReports) { throw 'Attack packet checks need the combat tables and packet inputs.' }
    $env:NWNANALOG_ATTACK_WIRE = (Resolve-Path -LiteralPath $AttackWire).Path
}
$env:NWNANALOG_COMBAT_WIRE = $null
if ($CombatWire) {
    if (!$CombatReports) { throw 'Damage packet checks need the combat tables and packet inputs.' }
    $env:NWNANALOG_COMBAT_WIRE = (Resolve-Path -LiteralPath $CombatWire).Path
}
$env:NWNANALOG_COMBAT_REPORTS = $null
if ($CombatReports) {
    if (!$PlateActor) { throw 'Combat packet checks need the independent anchor disclosure.' }
    $env:NWNANALOG_COMBAT_REPORTS = (Resolve-Path -LiteralPath $CombatReports).Path
}
$env:NWNANALOG_PLATE_TLK = $null
$env:NWNANALOG_PLATE_RECEIPTS = $null
if ($CheckPlateInput) {
    $env:NWNANALOG_PLATE_TLK = Join-Path $game 'lang/en/data/dialog.tlk'
    $env:NWNANALOG_PLATE_RECEIPTS = Join-Path $fixture 'plate-receipts.json'
    & node "$source/tools/alloy/plate_input_check.mjs" $game $env:NWNANALOG_PLATE_RECEIPTS $godot
    if ($LASTEXITCODE) { throw 'CX speech receipt check failed.' }
}
$env:NWNANALOG_SPELL_PLAYERS = Join-Path $fixture 'spell-players.json'
& node "$source/tools/alloy/spell_snapshot_inputs.mjs" $game $env:NWNANALOG_SPELL_PLAYERS
if ($LASTEXITCODE) { throw 'Installed Chapter 1 spell pools unavailable.' }
$clockLog = Join-Path $fixture 'chat-clock.txt'
& $godot --headless --audio-driver Dummy --path $project --no-header --quit-after 150 --script res://tools/alloy/chat_clock_check.gd -- $env:NWNANALOG_SPELL_PLAYERS $game 2>&1 |
    Out-File -LiteralPath $clockLog -Encoding utf8
if ($LASTEXITCODE -or (Select-String -LiteralPath $clockLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
    !(Select-String -LiteralPath $clockLog -SimpleMatch 'CX target party full=1 add=2 remove=1 empty=0 hud=absent' -Quiet) -or
    !(Select-String -LiteralPath $clockLog -SimpleMatch 'CX target fields constructor=withheld publication=kept whitespace=raw stale=refused' -Quiet) -or
    !(Select-String -LiteralPath $clockLog -SimpleMatch 'CX chat module readings ' -Quiet)) {
    Get-Content -LiteralPath $clockLog -Tail 12
    throw 'Chat did not receive the module clock.'
}
$glowLog = Join-Path $fixture 'glow-inputs.txt'
& $godot --headless --audio-driver Dummy --path $project --no-header --quit-after 150 --script res://tools/alloy/glow_inputs_check.gd -- $env:NWNANALOG_SPELL_PLAYERS 2>&1 |
    Out-File -LiteralPath $glowLog -Encoding utf8
if ($LASTEXITCODE -or (Select-String -LiteralPath $glowLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
    !(Select-String -LiteralPath $glowLog -SimpleMatch 'CX glow writers lazy=observed early=observed overlap=raw hidden=latched multipart=root retired=clean' -Quiet)) {
    Get-Content -LiteralPath $glowLog -Tail 12
    throw 'CX highlight inputs failed.'
}
$spellLog = Join-Path $fixture 'spell-inputs.txt'
$env:NWNANALOG_SPELL_INPUTS = Join-Path $fixture 'spell-inputs.json'
& $godot --headless --audio-driver Dummy --path $project --no-header --quit-after 12000 --script res://tools/alloy/spell_catalog_check.gd -- $game $env:NWNANALOG_SPELL_INPUTS 2>&1 |
    Out-File -LiteralPath $spellLog -Encoding utf8
if ($LASTEXITCODE -or (Select-String -LiteralPath $spellLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
    !(Select-String -LiteralPath $spellLog -Pattern '^CX mouse prompts examine=5 script=2 attack=3 withdrawn=0 spells=[1-9]' -Quiet) -or
    !(Select-String -LiteralPath $spellLog -SimpleMatch 'Installed CX spell rows ' -Quiet)) {
    Get-Content -LiteralPath $spellLog -Tail 12
    throw "Failed installed spell inputs. See $spellLog"
}
$pinLog = Join-Path $fixture 'menu-pins.txt'
$beforeChecks = $env:CX_SELFCHECK
$beforeMenu = $env:NWNANALOG_MENU_CHECK
try {
    $env:CX_SELFCHECK = '1'
    $env:NWNANALOG_MENU_CHECK = '1'
    & $godot --headless --audio-driver Dummy --path $project --no-header --quit-after 150 --script res://tools/alloy/menu_pin_check.gd -- $game 2>&1 |
        Out-File -LiteralPath $pinLog -Encoding utf8
    if ($LASTEXITCODE -or (Select-String -LiteralPath $pinLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
        @(Select-String -LiteralPath $pinLog -Pattern '^CX pin slot=\d token=creature:chat self=self:chat stored=True validated=True$').Count -ne 5 -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX pin rejection=clean withdrawn=clean rebound=fresh' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -Pattern '^CX pin spell=\d+ self=True receipt=True$' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -Pattern '^CX pin spell=\d+ self=False receipt=False$' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory receipt box=True resolved=True unknown=kept rejected=clean release=clean' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory receipt box=False resolved=False unknown=kept rejected=clean release=clean' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory original windows=0 player=missing equipment=empty' -Quiet) -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory action hits=9 radial=9 flags=matched override=clean withdrawn=clean slots=private output=wire').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory withdrawal held=clear unrelated=kept reuse=clean sticky=clear release=clean').Count -ne 3 -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory detached clientKeys=22 unbound=6' -Quiet) -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory keys=6 pages=1,0 search=utf8 modal=blocked foreign=blocked close=once').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory routed wheel=1,0 focus=clear modifiers=matched ctrl=unequip deny=clean server=once placed=matched outbound=2').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory interrupt mixed=kept order=kept late=clear sticky=clear').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory toggle player=open familiar=refused,permitted show=kept key=close disabled=blocked retired=blocked').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory level close=first popup=blocked key=blocked revision=once retry=clean callbacks=released').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory possess open=closed repeat=quiet reopen=allowed').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory loot installed=2 cells=matched steps=2 close=1 pending=quiet empty=fresh reuse=clean withdrawal=clean').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory merchant placed=matched auto=matched policy=server+deny cancelled=quiet target=equipped').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory sale policy=server+deny cancelled=quiet covered=quiet retired=quiet worn=quiet sender=once pending=live').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory world self=quiet gold=feet cancelled=quiet miss=quiet policy=matched ground=pending').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -Pattern '^CX inventory warmup (equipment|bag|timeout) status=pair pages=0 container=quiet familiar=closed hud=retry module=retry$').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory shared hidden=blocked behind=once hud-grab=clear reveal-grab=clear').Count -ne 3 -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory roll call hidden=dormant reveal=layout hud=restored module=closed status=unchanged' -Quiet) -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory modal native=matched hit=blocked click=blocked wheel=blocked reopened=once').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory revealed hud=exclusive hidden=blocked modal=blocked shown=once retired=clear').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory second press replacement=fresh ordinary=matched').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory queued font release=clean replacement=preserved late=ignored').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory search labels=9/9').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory associate search shortcut=own click=own utf8=kept swap=both modal=clean reveal=clean foreign=blocked focus=clean').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory covered drag=blocked sticky=blocked double=blocked native=3').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory gold purse=matched labels=matched keys=matched popup=first carry=cancelled feet=once balance=unchanged empty=closed denied=closed').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory gold modal suppression=False captured=False carry=1').Count -ne 3 -or
        @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory gold font live=both stale=ignored replacement=preserved cancel=clean').Count -ne 3 -or
        ($BarterReceipt -and @(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory offer source=1x3 placed=2x7 occupied=auto pending=matched returned=clean policy=matched').Count -ne 3) -or
        ($BarterReceipt -and !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory reclaim held=2x2 response=once page=matched auto=matched policy=matched covered=clean unlock=retired' -Quiet)) -or
    ($BarterReceipt -and !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory barter receipts=2 bag=closed offers=2 callback=matched regular=kept balance=unchanged lock=clean close=clean policy=clean stale=clean' -Quiet)) -or
    !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory lifecycle owners=3 windows=3 callbacks=1 status=matched pages=1,0 repository=9 search=clean grab=clean released=clean' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory original bag=2 admitted=0 seq=unchanged' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory window items=9 words=13 right=matched hidden=clear reopen=clean grab=released' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory repository bag=2 worn=7 properties=checked barter=returned prune=clean reuse=fresh restart=clean' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory head box=True itemSlot=1 creature=True raw=True' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX inventory head box=False itemSlot=4294967295 creature=True raw=True' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX original menu art header=False named=False' -Quiet) -or
        @(Select-String -LiteralPath $pinLog -Pattern '^CX trade frames owner=[12] headers=9 actions=[1-9]\d* missing=refused cache=clean$').Count -ne 2 -or
        !(Select-String -LiteralPath $pinLog -SimpleMatch 'CX trade checks roots=9 worn=2 detachedHead=clean pending=2 sameSlot=refused withdrawal=clean' -Quiet) -or
        !(Select-String -LiteralPath $pinLog -Pattern '^CX commands player=[1-9]\d* probes=17 receipts=5$' -Quiet)) {
        Get-Content -LiteralPath $pinLog -Tail 24
        throw 'Missing installed menu pin input checks.'
    }
    Get-Content -LiteralPath $pinLog | Select-String '^CX pin |^CX commands |^CX trade |^CX inventory |^CX original menu art '
} finally {
    $env:CX_SELFCHECK = $beforeChecks
    $env:NWNANALOG_MENU_CHECK = $beforeMenu
}
& node "$source/tools/alloy/spell_snapshot_inputs.mjs" $game $env:NWNANALOG_SPELL_PLAYERS --verify-unequip
if ($LASTEXITCODE) { throw 'CX inventory command or packet did not match the installed equipment.' }
if ($CheckMovies) {
    $movieLog = Join-Path $fixture 'movie-window.txt'
    try {
        $env:CX_SELFCHECK = $null
        & "$tools/dotnet.exe" "$bin/NWNAnalog.AlloyHost.dll" --movie-window "$root/node_modules/electron/dist/electron.exe" "$source/tools/native-movie-worker.cjs" $game *> $movieLog
        if ($LASTEXITCODE -or
            !(Select-String -LiteralPath $movieLog -SimpleMatch '720x480 from the decode, letterboxed at 533x400 into the 640x400 screen' -Quiet) -or
            !(Select-String -LiteralPath $movieLog -SimpleMatch 'CX movie decoder=closed audio=decoded,muted cancel=withdrawn native=retired' -Quiet)) {
            Get-Content $movieLog -Tail 12
            throw 'CX installed movie startup, presentation or withdrawal failed.'
        }
        Select-String -LiteralPath $movieLog -Pattern '^CX movie ' | ForEach-Object { $_.Line }
    }
    finally { $env:CX_SELFCHECK = $beforeChecks }
}
if ($MenuOnly) { return }
# Only the gameplay producer runs here. Its admitted physical records are
# consumed below by the isolated v0.18.6 player window on both catalogs.
$sourceLog = Join-Path $fixture 'physical.txt'
$catalogBefore = $env:NWNANALOG_CATALOG_TEST_INSTALL
try {
    $env:NWNANALOG_CATALOG_TEST_INSTALL = $game
    $cursorLog = Join-Path $fixture 'cursor-inputs.txt'
    & $godot --headless --audio-driver Dummy --path $project --no-header --quit-after 12000 --script res://tools/alloy/cursor_inputs_check.gd 2>&1 |
        Out-File -LiteralPath $cursorLog -Encoding utf8
    if ($LASTEXITCODE -or (Select-String -LiteralPath $cursorLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
        !(Select-String -LiteralPath $cursorLog -Pattern '^CX cursor window hardware=48 software=pickup hidden=held deferred=restored reentry=clean stale=refused$' -Quiet) -or
        !(Select-String -LiteralPath $cursorLog -Pattern '^CX installed cursor inputs and release verified$' -Quiet)) {
        throw "Failed installed CX cursor input. See $cursorLog"
    }
    & $godot --headless --path $source --no-header --quit-after 12000 --script res://tools/alloy/preview_sources_check.gd 2>&1 |
        Out-File -LiteralPath $sourceLog -Encoding utf8
    if ($LASTEXITCODE -or (Select-String -LiteralPath $sourceLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
        !(Select-String -LiteralPath $sourceLog -SimpleMatch 'Installed actor pose gameplay verified' -Quiet)) {
        throw "Failed physical source admission. See $sourceLog"
    }
} finally { $env:NWNANALOG_CATALOG_TEST_INSTALL = $catalogBefore }
$physical = @(Select-String -LiteralPath $sourceLog -Pattern '^CX physical sources (.+)$')
if ($physical.Count -ne 1) { throw 'No installed actor effect sequence.' }
$env:NWNANALOG_CHECK_SOURCES = Join-Path $fixture 'preview-sources.json'
$env:NWNANALOG_CHECK_CHILD = $null
$env:NWNANALOG_NUI_MODULE = $null
if ($CheckNuiChild) {
    $nuiCheck = Join-Path $root '.cache/alloy-host/nui56/isolated'
    [void][IO.Directory]::CreateDirectory($nuiCheck)
    $configInputs = Join-Path $nuiCheck 'config.json'
    & $godot --headless --audio-driver Dummy --path $source --no-header --quit-after 600 --script res://tools/alloy/config_options_check.gd -- "--nui-config=$configInputs" 2>&1 |
        Out-File -FilePath "$fixture/config-options.log" -Encoding utf8
    if ($LASTEXITCODE -or !(Test-Path -LiteralPath $configInputs) -or
        !(Select-String -LiteralPath "$fixture/config-options.log" -Pattern '^Local settings verified [1-9]\d* declarations, cancel, stale identity, reject and commit$' -Quiet)) {
        throw 'Failed the local NUI settings transaction.'
    }
    $env:NWNANALOG_CHECK_CHILD = Join-Path $nuiCheck 'child.json'
    & node "$root/alloy-host/nui/check-child.mjs" $env:NWNANALOG_CHECK_CHILD
    if ($LASTEXITCODE) { throw 'Failed the installed NUI child input check.' }
    & node "$root/alloy-host/nui/check-session.mjs" (Join-Path $nuiCheck 'session.json')
    if ($LASTEXITCODE) { throw 'Failed the installed NUI session input check.' }
    $env:NWNANALOG_NUI_MODULE = Join-Path $root 'runtime-logs/local-multiplayer-server/modules/GodotNui6.mod'
    $env:NWNANALOG_NUI_TLK_42 = node --input-type=module -e '
        import {pathToFileURL} from "node:url";
        import {readFileSync} from "node:fs";
        const {parseTalkTable} = await import(pathToFileURL(process.argv[1]));
        const text = parseTalkTable(readFileSync(process.argv[2])).get(42);
        if (!text) throw new Error("Missing NUI reference 42");
        process.stdout.write(text);
    ' "$root/src/talk_table.js" "$game/lang/en/data/dialog.tlk"
    if ($LASTEXITCODE -or !$env:NWNANALOG_NUI_TLK_42) { throw 'Missing installed NUI label.' }
}
[IO.File]::WriteAllText($env:NWNANALOG_CHECK_SOURCES, $physical[0].Matches[0].Groups[1].Value)
$env:NWNANALOG_WEATHER_INPUTS = Join-Path $fixture 'daynight-area-check.json'
& node "$source/tools/alloy/weather_inputs.mjs" --install $game --output $env:NWNANALOG_WEATHER_INPUTS --lightning
if ($LASTEXITCODE) { throw 'Installed Chapter 1 lighting inputs unavailable.' }
$noteLog = Join-Path $fixture 'note-inputs.txt'
$env:NWNANALOG_NOTE_INPUTS = Join-Path $fixture 'note-inputs.json'
& $godot --headless --path $source --no-header --quit-after 12000 --script res://tools/alloy/map_shortcut_check.gd -- "--install=$game" "--note-inputs=$env:NWNANALOG_NOTE_INPUTS" 2>&1 |
    Out-File -LiteralPath $noteLog -Encoding utf8
if ($LASTEXITCODE -or (Select-String -LiteralPath $noteLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
    !(Select-String -LiteralPath $noteLog -SimpleMatch 'Map shortcut lifetime PASS' -Quiet)) {
    Get-Content -LiteralPath $noteLog -Tail 12
    throw "Failed installed editor inputs. See $noteLog"
}
function Test-AlloyWaterInputs([string]$waterLog, [string]$edits) {
    $arguments = @()
    if ($edits) { $arguments = @('--', $edits) }
    & $godot --headless --audio-driver Dummy --path $source --no-header --quit-after 150 --script res://tools/alloy/shiny_water_options_check.gd @arguments 2>&1 |
        Out-File -LiteralPath $waterLog -Encoding utf8
    $waterInputs = @(Select-String -LiteralPath $waterLog -Pattern '^CX Shiny Water inputs (.+)$')
    if ($LASTEXITCODE -or $waterInputs.Count -ne 1 -or (Select-String -LiteralPath $waterLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
        !(Select-String -LiteralPath $waterLog -SimpleMatch 'Shiny Water options verified' -Quiet)) {
        throw "Missing Shiny Water preference events. See $waterLog"
    }
    $env:NWNANALOG_WATER_INPUTS = $waterInputs[0].Matches[0].Groups[1].Value
    if ($edits -and !(Select-String -LiteralPath $waterLog -SimpleMatch 'CX water previews pregame=rolled-back server=rolled-back' -Quiet)) {
        throw "Missing Shiny Water rollback. See $waterLog"
    }
}
Test-AlloyWaterInputs (Join-Path $fixture 'shiny-inputs.txt')
if ($CheckNuiChild) {
    $waterEdits = Join-Path $nuiCheck 'water-edits.json'
    [IO.File]::WriteAllText($waterEdits, '')
}
# Use the installed window's actual key names with the native policy receiver.
$env:NWNANALOG_CHECK_PRISMS = $null
$priorExits = $env:NWNANALOG_INTERACT_EXITS
$priorInstall = $env:NWNANALOG_CATALOG_TEST_INSTALL
try {
    $env:NWNANALOG_INTERACT_EXITS = $null
    if (Test-Path -LiteralPath "$root/.cache/alloy-host/denseperf/modules/DensePerf.mod") {
        $env:NWNANALOG_CATALOG_TEST_INSTALL = $game
        & node "$source/tools/alloy/transition_inputs.mjs"
        if ($LASTEXITCODE) { throw 'Failed to decode DensePerf exits.' }
        $env:NWNANALOG_INTERACT_EXITS = Join-Path $fixture 'interact-exits.json'
        $exitLog = Join-Path $fixture 'interact-exits.txt'
        & $godot --headless --audio-driver Dummy --path $source --no-header --quit-after 150 --script res://tools/alloy/interact_objects_check.gd 2>&1 |
            Out-File -LiteralPath $exitLog -Encoding utf8
        if ($LASTEXITCODE -or (Select-String -LiteralPath $exitLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
            !(Select-String -LiteralPath $exitLog -SimpleMatch 'CX Interact DensePerf exit rows=10 reveal=hidden,shown' -Quiet)) {
            throw "Failed Interact input delivery. See $exitLog"
        }
        $env:NWNANALOG_CHECK_PRISMS = $env:NWNANALOG_INTERACT_EXITS
    } else { Write-Output 'DensePerf Interact exits skipped. No local module installed.' }
    $env:CX_SELFCHECK = '1'
    & "$tools/dotnet.exe" "$bin/NWNAnalog.AlloyHost.dll" --trigger-original
    if ($LASTEXITCODE) { throw 'Unexpected original trigger source.' }
    if ($env:NWNANALOG_CHECK_PRISMS) {
        & "$tools/dotnet.exe" "$bin/NWNAnalog.AlloyHost.dll" --trigger-picks $env:NWNANALOG_CHECK_PRISMS
        if ($LASTEXITCODE) { throw 'Failed native transition picks.' }
    }
    & "$tools/dotnet.exe" "$bin/NWNAnalog.AlloyHost.dll" --water-original
    if ($LASTEXITCODE) { throw 'Unexpected original water input.' }
    $interactQueue = Join-Path $fixture 'interact-queue.json'
    & node "$source/tools/alloy/interact46/queue-inputs.mjs" $interactQueue
    if ($LASTEXITCODE) { throw 'Failed Interact queue decode.' }
    & "$tools/dotnet.exe" "$bin/NWNAnalog.AlloyHost.dll" --interact-original $env:NWNANALOG_NOTE_INPUTS $interactQueue
    if ($LASTEXITCODE) { throw 'CX Interact window, object and policy checks failed.' }
} finally {
    $env:CX_SELFCHECK = $beforeChecks
    $env:NWNANALOG_INTERACT_EXITS = $priorExits
    $env:NWNANALOG_CATALOG_TEST_INSTALL = $priorInstall
}
$env:NWNANALOG_DIALOG_PAGES = $null
if ($DialogModule) {
    $env:NWNANALOG_DIALOG_PAGES = Join-Path $fixture 'dialog-pages.json'
    & node "$source/tools/alloy/dialog_session_inputs.mjs" $game $DialogModule $env:NWNANALOG_DIALOG_PAGES
    if ($LASTEXITCODE) { throw 'Local conversation did not produce the expected pages.' }
    $dialogLog = Join-Path $fixture 'dialog-inputs.txt'
    & $godot --headless --audio-driver Dummy --path $project --no-header --quit-after 12000 --script res://tools/alloy/dialog_inputs_check.gd -- $game $env:NWNANALOG_DIALOG_PAGES 2>&1 |
        Out-File -LiteralPath $dialogLog -Encoding utf8
    if ($LASTEXITCODE -or (Select-String -LiteralPath $dialogLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
        !(Select-String -LiteralPath $dialogLog -SimpleMatch 'Installed dialog portrait ' -Quiet)) {
        Get-Content -LiteralPath $dialogLog -Tail 16
        throw 'Local conversation portrait unavailable.'
    }
}
# NuiFlush announces its first draw once per context, not once per session.
# Require each announcement between the actual bind and release landmarks.
function Test-NuiRecorderOrder([string]$Path, [bool]$WithChild) {
    $draw = 'NuiFlush: LIVE -- [1-9]\d* nuklear draw command'
    $expected = @(
        '^CX window queue cleared under the real loading control'
        $draw
        '^CX viewport lit texture='
        '^CX window portrait='
        if ($WithChild) {
            $draw
            '^CX widget child opens='
            '^CX status child '
            '^CX status repeat '
            '^CX placement child='
            '^CX placement drag='
            '^CX placement withdrawal='
            '^CX feedback live '
            '^CX feedback cues='
            '^CX hydration root '
            '^CX hydration pending='
            '^CX hydration fade '
            '^CX status loading '
            '^CX solver boot='
            '^CX solver native fixed='
            '^CX solver policy retained='
            '^CX solver nested height='
            '^CX solver resize='
            '^CX solver layout error id=(image|row) disabled=plain explained=1 repeated=plain missed=0 recovered=True$'
            '^CX color module=GodotNui6 codepage=live edit=literal label=colored disabled=raw wrap=carried$'
            '^CX solver list dynamic='
            '^CX scrollbar rows='
            '^CX scrollbar drag='
            '^CX visibility list '
            '^CX visibility fade-in='
            '^CX visibility horizontal='
            '^CX scrollbar growth='
            '^CX status settled '
            '^CX solver disposed groups='
            '^CX hydration overlay='
            '^CX hydration name-only '
            '^CX hydration ordinary '
            '^CX hydration oversized '
            '^CX color detached=clean$'
            '^CX status detached=unhooked command=single$'
            '^CX feedback detached='
            '^CX widget current='
            $draw
            '^CX config pregame fields=[1-9]\d* notices=[1-9]\d* edit=local cover=clean detached=true$'
            $draw
            '^CX config server editor=focused covered=quiet before-resume=quiet binding=unchanged$'
            '^CX config loan=shared server=1->3 edit=preserved stale=refused click=1 detached=true$'
            $draw
            '^CX JUI module=GodotNui6 resources=1 drag=retained replacement=cancelled escape=once drops=2$'
            '^CX JUI deferred=3 bindings=17 unknown=0 artwork=2->0->2 toolbar=retired root=retired$'
            '^Debug Nui disabled, enabled, CX policy, replace, detach, duplicate, reuse and release passed with no extra replies\.$'
            '^CX JUI missing=refused events=0$'
            '^CX JUI click=once hidden=quiet resume=live close=local stale=refused detached=true$'
        }
        '^CX NUI capabilities owner=3 '
        $draw
        '^CX icon look helmet='
    )
    $markers = @($expected | Where-Object { $_ -ne $draw }) + 'NuiFlush: LIVE --'
    $events = @(Select-String -LiteralPath $Path -Pattern $markers)
    if ($events.Count -ne $expected.Count) {
        Write-Warning "NUI owner trace in $Path had $($events.Count) events, expected $($expected.Count)."
        return $false
    }
    for ($i = 0; $i -lt $expected.Count; $i++) {
        if ($events[$i].Line -notmatch $expected[$i]) {
            Write-Warning "NUI owner trace in $Path at line $($events[$i].LineNumber) expected $($expected[$i])."
            return $false
        }
    }
    return $true
}

$env:NWNANALOG_CHAT_FEEDBACK = $null
function Test-AlloyDeviceEvents {
    & node --test --test-name-pattern="CX menu policy event|CX installed NUI login" "$source/tools/alloy/cx_device_check.mjs"
    if ($LASTEXITCODE) { throw 'CX login or menu event did not survive device transport.' }
    [IO.File]::WriteAllBytes($menuReceipt, [byte[]]@())
    if ($CheckNuiChild) { [IO.File]::WriteAllBytes($loginReceipt, [byte[]]@()) }
}
function Test-AlloyTabAttack {
    & node "$source/tools/alloy/tab_attack_check.mjs" $env:NWNANALOG_SPELL_PLAYERS
    if ($LASTEXITCODE) { throw 'The CX attack did not reach the native packet with the current disclosure.' }
    & node "$source/tools/alloy/spell_snapshot_inputs.mjs" $game $env:NWNANALOG_SPELL_PLAYERS --verify-tab-cancel
    if ($LASTEXITCODE) { throw 'CX tracked-target cancellation failed on the local server.' }
}

if ($CheckNuiChild) {
    $loginReceipt = "$env:NWNANALOG_CHECK_CHILD.login.json"
    [IO.File]::WriteAllBytes($loginReceipt, [byte[]]@())
}
$menuReceipt = "$env:NWNANALOG_SPELL_PLAYERS.menu-event"
[IO.File]::WriteAllBytes($menuReceipt, [byte[]]@())
$attackReceipt = "$env:NWNANALOG_SPELL_PLAYERS.tab-attack"
$cancelReceipt = "$env:NWNANALOG_SPELL_PLAYERS.tab-cancel"
[IO.File]::WriteAllText($cancelReceipt, '')
[IO.File]::WriteAllText($attackReceipt, '')
$log = Join-Path $fixture 'session.txt'
$previousSolverProfile = $env:NWNANALOG_NUI_SOLVE_PROFILE
try {
    if ($CheckNuiChild) { $env:NWNANALOG_NUI_SOLVE_PROFILE = '0' }
    & $godot --headless --path $project --no-header --quit-after 150 --script res://tools/alloy/texture_locations_check.gd -- $game session 2>&1 | Out-File -FilePath $log -Encoding utf8
    $rc = $LASTEXITCODE
} finally { $env:NWNANALOG_NUI_SOLVE_PROFILE = $previousSolverProfile }
Get-Content $log | Select-String 'CX vision |CX lamp |CX storm resolved|CX lightning|CX area turns|CX area fold|CX fog rejected|LIVE \(Rust\) for the (grass|additive particles|particle|light shafts)|the Vulkan light shafts are LIVE|CX day/night |CX installed day/night |CX shaft uniform |CX light shaft |CX emitter |CX pose |CX wind |CX weather |CX grass |CX world check failed|CX loading drive|CX loading late hold|CX loading bake sample|CX loading final sample|CX loading art|CX loading input|CX loading click|CX installed LOAD_SCREEN|CX loading panel attached|CX loading bar released|CX cube trace|CX area acknowledgement|CX load cover|CX departure during loading hold|CX lightmap reentry|CX stock shader misses|CX installed shader|CX shader catalog|CX shadow |CX module retired|CX next menu retained|CX populated view|CX populated presentation verified|CX shiny |CX noise lifetime verified|CX model generation verified|CX palette upload verified|CX PLT upload|CX catalog lanes|CX live catalog upload|CX native catalog release|CX file facts' | ForEach-Object { $_.Line }
if ($rc -or !(Select-String -LiteralPath $log -SimpleMatch 'CX native catalog release verified' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX file facts passed' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX area turns verified across midnight with legacy color inputs disconnected' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX fog rejected stale, GUI, missing and conflicting sources and unwound failed presentation').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern 'LIVE \(Rust\) for the storm flash and bolts -- its first drawing record drew [1-9]').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX storm panel released before catalog retirement').Count -ne 1 -or
    @(Select-String -LiteralPath $log -Pattern '^CX thunder delivered once after deadline rolling=[01]$').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX thunder disabled while pending, no playback').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX thunder pending on departure').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX thunder banks=8 played=3 dummy released, duplicate and stale inputs refused').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX thunder player and stream owners released, weak references cleared=').Count -ne 1 -or
    (Select-String -LiteralPath $log -SimpleMatch 'ObjectDB instances were leaked at exit' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX storm resolved snow=False source=gui_lightning').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX storm resolved snow=True source=default').Count -ne 3 -or
    @(Select-String -LiteralPath $log -Pattern '^CX lamp phase=[123] faces=\d+ moving=\d+ found=1 .*slot=\d+ bound=[1-9]').Count -ne 9 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX lamp withdrawn from live lighting and local casters').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX parent movement and attached lamp retirement verified').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX vision selection, detach, reattach, stale rejection and release verified').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX NuiModelTarget.NewModel admitted pmh0, absent model and unbound factory refused').Count -ne 3 -or
    @(Select-String -LiteralPath $log -Pattern '^CX preview phase=[12] clip=White_15m world=False').Count -ne 12 -or
    @(Select-String -LiteralPath $log -Pattern '^CX preview phase=3 clip=Blue_5m world=False').Count -ne 6 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX preview light objects released').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX ambient scene isolated, gidy_sun one ambient and one diffuse, no tile rows').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern '^CX sun palette phase=[0-3] ').Count -ne 16 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX sun object and parts retired').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern '^CX screen clear managed and Rust agree .*foreign scene refused$').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX area clear released to black on retirement').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern '^CX menu clear exposed black on view [12]$').Count -ne 2 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX loading camera replaced area fog before the next world').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX viewport control installed=plc_x0_jar box=True ready=False ctor=False camera=False image=0 size=0x0').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX viewport window control queued=True layers=0 draws=0 nui: engine (not armed)').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX server escape order=matched hidden=skipped collapsed=restored current=skipped release=clean').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX window style image=255->128 hidden=255 ghost=linked rebound=clean').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX window restart retained one recorder.').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX server model document parsed target and size, original hooks unarmed, no policy acquired.').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX server window jar=64x64 replacement=clean stale=rejected tint=ordered refusal=1 headless=released').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX rejected recursive document close and returned the original callback failure.').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX refused the unsupported target back to its owning window.').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX model light binds reached the installed preview through three document owners.').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX window queue cleared under the real loading control, released before drawing').Count -ne 1 -or
    @(Select-String -LiteralPath $log -Pattern '^CX window recorder commands=[1-9][0-9]* frames=5 rebound=1 atlas released after each owner$').Count -ne 1 -or
    !(Test-NuiRecorderOrder $log $CheckNuiChild) -or
    @(Select-String -LiteralPath $log -Pattern '^CX viewport engine pixels=[1-9][0-9]* direct red=[1-9][0-9]* restored on same model$').Count -ne 1 -or
    @(Select-String -LiteralPath $log -Pattern '^CX viewport lit texture=[1-9][0-9]* red=[1-9][0-9]* green=[1-9][0-9]* submitted on same owner$').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX viewport refused unbound appearance and absent resource, restored model and released all owners').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX exterior lightmap ready before interior check tiles=11 landed=30 cached=30 faces=0').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX lightmap reentry=True faces=0 pages=2 landed=30 cached=30 receivers=15 ready=True').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX lightning flash sky=True sheet=True aerial=True color=knob').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern 'CX lightning bolt active=True sheet=False segments=[1-9][0-9]* generations=1$').Count -ne 4 -or
    (Select-String -LiteralPath $log -Pattern 'Vulkan storm .* REFUSED' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX lightning raw=80 interior=0 override=65 restored=80').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX lightning raw=0 interior=0 override=65 restored=0').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'the Vulkan thunderstorm pass is LIVE (chance 80%').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX lightning storm=True').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX lightning storm=False strength=0 sun=1').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX area fold phase=0 path=1 amount=15 authored=15 range=10/45 far=48 mixed=True interior=False see=0 light=<0, 0, 0>').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX area fold phase=1 path=1 amount=30 authored=15 range=0/20 far=45 mixed=True interior=False see=20 light=<0, 0.09, 0>').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX area fold phase=2 path=1 amount=15 authored=15 range=10/45 far=48 mixed=True interior=True see=0 light=<0, 0, 0>').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX area fold phase=3 path=1 amount=15 authored=15 range=10/45 far=48 mixed=True interior=False see=0 light=<0, 0, 0>').Count -ne 4 -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX loading art ready=True issued=' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'app=False panel=True backdrop=False' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX palette upload verified' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX model generation verified' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX module retired once').Count -ne 2 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX installed day/night input and failed presentation release verified').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX shaft uniform phase=0 projection=0.05 alpha=0.05').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX shaft uniform phase=1 projection=-0.0375 alpha=0.0375').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX shaft uniform phase=2 projection=0 alpha=0').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX shaft uniform phase=3 projection=0.025 alpha=0.025').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX day/night original service=False gameAlpha=False').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX day/night palettes, direction, policy, rewind and release verified').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX area acknowledgement hold=True hooked=True').Count -ne 8 -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX load cover observed=True active=False skip=False held=False' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX loading bake sample verified' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'sparse=true early=true missing=true').Count -ne 8 -or
    @(Select-String -LiteralPath $log -Pattern 'CX light shaft trm02_s10_02 .*range=\d+ sun=True enabled=True staged=1 beams 1 captured').Count -ne 8 -or
    @(Select-String -LiteralPath $log -Pattern 'CX light shaft trm02_s10_02 .*range=\d+ sun=True enabled=False staged=0 beams off').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern 'CX light shaft toggle verified').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern 'CX light shaft withdrawal verified').Count -ne 3 -or
    @(Select-String -LiteralPath $log -Pattern 'CX light shaft module release verified').Count -ne 2 -or
    @(Select-String -LiteralPath $log -Pattern 'the Vulkan light shafts are LIVE -- 1 of 1 staged volume').Count -ne 1 -or
    @(Select-String -LiteralPath $log -Pattern 'LIVE \(Rust\) for the light shafts -- its first drawing record drew 1 of its 1 batches').Count -ne 1 -or
    (Select-String -LiteralPath $log -SimpleMatch 'Beams: prim table unresolved' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'the Vulkan particle pass is LIVE' -Quiet) -or
    !(Select-String -LiteralPath $log -Pattern 'LIVE \(Rust\) for the particles -- its first drawing record drew [1-9]' -Quiet) -or
    !(Select-String -LiteralPath $log -Pattern 'LIVE \(Rust\) for the additive particles -- its first drawing record drew [1-9]' -Quiet) -or
    !(Select-String -LiteralPath $log -Pattern 'LIVE \(Rust\) for the particle velocity -- its first drawing record drew [1-9]' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX emitter clock scope verified including first owner').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX emitter live preview verified').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX emitter draw toggle and atlas lifetime verified').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX emitter area release verified').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX wind original moved=True strength=2.5 owned=False sources=0').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX wind movement=1 panel=unchanged lifetime=0.25 zero=live expired=True tuning=True').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX wind present stepped=0.25 unticked=0.234 nextStep=0.218 calm=True').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX wind released, late tuning refused.').Count -ne 8 -or
    @(Select-String -LiteralPath $log -Pattern 'CX weather world wet=1 snow=0 cover=True .*Rain .*count [1-9]').Count -ne 1 -or
    @(Select-String -LiteralPath $log -Pattern 'CX weather world wet=0 snow=1 cover=True .*Snow .*count [1-9]').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX weather map live=True weather Rain').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX weather map live=False weather Snow').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX weather held surface until area-ready.').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX weather scene released.').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX pose ray armed=True current=True renderer=True scene=True').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX pose floor hit=True').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX pose original DB=True ray=True armed=False before=False after=False').Count -ne 1 -or
    @(Select-String -LiteralPath $log -Pattern 'CX pose actor model=pmh0 .*ik=True steps=8 rays=[1-9][0-9]* tile=[1-9]').Count -ne 8 -or
    @(Select-String -LiteralPath $log -Pattern 'CX pose walk .*steps=24 rays=[1-9][0-9]* tile=[1-9][0-9]* strided=[1-9]').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX pose callback failure surfaced after the native step.').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX pose detached with no live actor or callbacks.').Count -ne 8 -or
    @(Select-String -LiteralPath $log -Pattern 'CX pose c_curst crun steps=132 .*unvoiced=[1-9][0-9]*').Count -ne 16 -or
    @(Select-String -LiteralPath $log -Pattern 'CX pose per-foot queries=[1-9]').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern 'CX pose custom surface=Snow released=None failed=False lookups=[1-9]').Count -ne 1 -or
    @(Select-String -LiteralPath $log -Pattern 'CX pose custom surface=Snow released=None failed=True lookups=[1-9]').Count -ne 3 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX pose voice skip, unset and unavailable weather sound verified.').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern 'CX pose contacts=[1-9][0-9]* .* wet=[1-9][0-9]* snow=0').Count -ne 1 -or
    @(Select-String -LiteralPath $log -Pattern 'CX pose contacts=[1-9][0-9]* .* wet=0 snow=[1-9][0-9]* prints=[1-9]').Count -ne 3 -or
    @(Select-String -LiteralPath $log -Pattern 'CX pose splash submission=[1-9][0-9]* snow=False').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX pose splash submission=0 snow=True').Count -ne 3 -or
    @(Select-String -LiteralPath $log -Pattern 'CX grass tile ttr01_g01_01 eligible=[1-9][0-9]* surface3=[1-9]').Count -ne 8 -or
    @(Select-String -LiteralPath $log -Pattern 'CX grass atlas resident=[1-9][0-9]* full=True handle=True active=True name=grass references=1').Count -ne 4 -or
    @(Select-String -LiteralPath $log -Pattern 'CX grass submission blades=False card=True ').Count -ne 1 -or
    @(Select-String -LiteralPath $log -Pattern 'CX grass submission blades=True .*classified=True kinds=[1-9]').Count -ne 3 -or
    # CX emits these per-kind lines only when Rust has both recorded the pass
    # and accepted at least one draw. The material plan alone can have zero batches.
    !(Select-String -LiteralPath $log -Pattern 'LIVE \(Rust\) for the grass -- its first drawing record drew ([1-9][0-9]*) of its \1 batches' -Quiet) -or
    !(Select-String -LiteralPath $log -Pattern 'LIVE \(Rust\) for the grass velocity -- its first drawing record drew [1-9]' -Quiet) -or
    !(Select-String -LiteralPath $log -Pattern 'LIVE \(Rust\) for the grass cascade casts -- its first drawing record drew [1-9]' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX grass departing with submitted read material=3').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX loading final sample verified').Count -ne 7 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX loading late hold pushed=').Count -ne 7 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX installed LOAD_SCREEN control=ctl_loadstatus').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX loading panel attached=pnl_loadscreen').Count -ne 8 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX loading bar released before destruction, stale owner rejected.').Count -ne 8 -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX loading drive scope released on cancellation' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX loading panel presented before strafe with hold active').Count -ne 1 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX loading panel presented before walk with hold active').Count -ne 1 -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX loading drive strafe held=False app=False' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX loading drive walk held=False app=False' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch '(the player is moving)').Count -ne 2 -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX loading input key spent=False held=False grab=False' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX loading input Escape spent=True held=False grab=False' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX loading input click spent=True held=False grab=True' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX loading click release consumed after panel retirement.' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX departure during loading hold verified.' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX cube trace' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX lightmap reentry=False' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX lightmap reentry=True faces=0' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX shader catalog up=True').Count -ne 2 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX installed shader fsfbpostpr matched').Count -ne 2 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX installed shader inc_standard matched').Count -ne 2 -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX stock shader misses []' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX shadow reentry and retirement verified' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX next menu retained' -Quiet) -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX populated presentation verified' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'enabled=True masked=False draws=').Count -ne 4 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX shiny unbound steps=4 retired=true').Count -ne 2 -or
    !(Select-String -LiteralPath $log -SimpleMatch 'CX noise lifetime verified' -Quiet) -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX PLT upload').Count -ne 2 -or
    @(Select-String -LiteralPath $log -SimpleMatch 'CX live catalog upload').Count -ne 3 -or
    (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR|^ERROR' -Quiet)) {
    Get-Content $log -Tail 20
    throw 'CX texture session failed.'
}

function Test-AlloyChatOutput {
    $chatLog = Join-Path $fixture 'chat-send.txt'
    & $godot --headless --audio-driver Dummy --path $project --no-header --quit-after 150 --script res://tools/alloy/chat_send_check.gd -- $env:NWNANALOG_SPELL_PLAYERS $game 2>&1 |
        Out-File -LiteralPath $chatLog -Encoding utf8
    if ($LASTEXITCODE -or (Select-String -LiteralPath $chatLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
        !(Select-String -LiteralPath $chatLog -SimpleMatch 'CX chat desktop requests=41 party=19 feedback=6 stale=refused reply=1 focus=4' -Quiet)) {
        Get-Content -LiteralPath $chatLog -Tail 14
        throw 'Outgoing CX desktop requests failed.'
    }
    & node "$source/tools/alloy/spell_snapshot_inputs.mjs" $game $env:NWNANALOG_SPELL_PLAYERS --verify-chat
    if ($LASTEXITCODE) { throw 'CX outgoing chat packets failed.' }
}

Test-AlloyChatOutput
Test-AlloyTabAttack
Test-AlloyDeviceEvents
if ($CheckNuiChild) {
    # Feed the actual draft preview and rollback into the next installed world.
    Test-AlloyWaterInputs (Join-Path $fixture 'shiny-nui.txt') $waterEdits
    [IO.File]::WriteAllText($waterEdits, '')
}
[IO.File]::WriteAllText($cancelReceipt, '')
[IO.File]::WriteAllText($attackReceipt, '')
$env:NWNANALOG_CHAT_FEEDBACK = "$env:NWNANALOG_SPELL_PLAYERS.feedback"

# A second isolated catalog keeps the panel neutral and supplies a different
# physical ModelLightning cell. Only CX can choose the installed model's tint.
$modelLog = Join-Path $fixture 'storm-model.txt'
$previousSolverProfile = $env:NWNANALOG_NUI_SOLVE_PROFILE
try {
    if ($CheckNuiChild) { $env:NWNANALOG_NUI_SOLVE_PROFILE = '1' }
    & $godot --headless --path $project --no-header --quit-after 150 --script res://tools/alloy/texture_locations_check.gd -- $game session-model 2>&1 | Out-File -FilePath $modelLog -Encoding utf8
    $rc = $LASTEXITCODE
} finally { $env:NWNANALOG_NUI_SOLVE_PROFILE = $previousSolverProfile }
$env:NWNANALOG_CHAT_FEEDBACK = $null
if (@(Select-String -LiteralPath $modelLog -SimpleMatch 'CX feedback ring installed=1 override=1 category=128 borrowed=released').Count -ne 2) {
    throw 'CX did not receive formatted feedback on both visits.'
}
Get-Content $modelLog | Select-String '^CX storm resolved|^CX world check failed|^ERROR' | ForEach-Object { $_.Line }
if ($rc -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'enabled=True masked=False draws=').Count -ne 4 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX shiny unbound steps=4 retired=true').Count -ne 2 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX storm panel released before catalog retirement').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX thunder delivered once after deadline rolling=[01]$').Count -ne 3 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX thunder disabled while pending, no playback').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX thunder pending on departure').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX thunder banks=8 played=3 dummy released, duplicate and stale inputs refused').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX thunder player and stream owners released, weak references cleared=').Count -ne 1 -or
    (Select-String -LiteralPath $modelLog -SimpleMatch 'ObjectDB instances were leaked at exit' -Quiet) -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX storm resolved snow=False source=plc_i05').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX storm resolved snow=True source=default').Count -ne 3 -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX lamp phase=[123] faces=\d+ moving=\d+ found=1 .*slot=\d+ bound=[1-9]').Count -ne 9 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX lamp withdrawn from live lighting and local casters').Count -ne 3 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX parent movement and attached lamp retirement verified').Count -ne 3 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX vision selection, detach, reattach, stale rejection and release verified').Count -ne 3 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX NuiModelTarget.NewModel admitted pmh0, absent model and unbound factory refused').Count -ne 3 -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX preview phase=[12] clip=White_15m world=False').Count -ne 12 -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX preview phase=3 clip=Blue_5m world=False').Count -ne 6 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX preview light objects released').Count -ne 3 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX ambient scene isolated, gidy_sun one ambient and one diffuse, no tile rows').Count -ne 4 -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX sun palette phase=[0-3] ').Count -ne 16 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX sun object and parts retired').Count -ne 4 -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX screen clear managed and Rust agree .*foreign scene refused$').Count -ne 4 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX area clear released to black on retirement').Count -ne 4 -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX menu clear exposed black on view [12]$').Count -ne 2 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX loading camera replaced area fog before the next world').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX viewport control installed=plc_x0_jar box=True ready=False ctor=False camera=False image=0 size=0x0').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX viewport window control queued=True layers=0 draws=0 nui: engine (not armed)').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX server escape order=matched hidden=skipped collapsed=restored current=skipped release=clean').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX window style image=255->128 hidden=255 ghost=linked rebound=clean').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX window restart retained one recorder.').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX server model document parsed target and size, original hooks unarmed, no policy acquired.').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX server window jar=64x64 replacement=clean stale=rejected tint=ordered refusal=1 headless=released').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX rejected recursive document close and returned the original callback failure.').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX refused the unsupported target back to its owning window.').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX model light binds reached the installed preview through three document owners.').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX window queue cleared under the real loading control, released before drawing').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX window recorder commands=[1-9][0-9]* frames=5 rebound=1 atlas released after each owner$').Count -ne 1 -or
    !(Test-NuiRecorderOrder $modelLog $CheckNuiChild) -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX viewport engine pixels=[1-9][0-9]* direct red=[1-9][0-9]* restored on same model$').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -Pattern '^CX viewport lit texture=[1-9][0-9]* red=[1-9][0-9]* green=[1-9][0-9]* submitted on same owner$').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX viewport refused unbound appearance and absent resource, restored model and released all owners').Count -ne 1 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX exterior lightmap ready before interior check tiles=11 landed=30 cached=30 faces=0').Count -ne 3 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX lightmap reentry=True faces=0 pages=2 landed=30 cached=30 receivers=15 ready=True').Count -ne 3 -or
    @(Select-String -LiteralPath $modelLog -SimpleMatch 'CX native catalog release verified').Count -ne 1 -or
    (Select-String -LiteralPath $modelLog -Pattern 'SCRIPT ERROR|^ERROR|CX world check failed|Vulkan storm .* REFUSED' -Quiet)) {
    Get-Content $modelLog -Tail 20
    throw 'CX storm model session failed.'
}

Test-AlloyChatOutput
Test-AlloyTabAttack
Test-AlloyDeviceEvents
if ($CheckNuiChild) { Test-AlloyWaterInputs (Join-Path $fixture 'shiny-nui-storm.txt') $waterEdits }

& node "$source/tools/alloy/spell_snapshot_inputs.mjs" $game $env:NWNANALOG_SPELL_PLAYERS --verify-preparation
if ($LASTEXITCODE) { throw 'CX spell preparation failed in the installed Chapter 1 server session.' }
if ($DialogModule) {
    & node "$source/tools/alloy/dialog_session_inputs.mjs" $game $DialogModule $env:NWNANALOG_DIALOG_PAGES $log $modelLog
    if ($LASTEXITCODE) { throw 'CX reply receipts failed local module verification.' }
}

$driveLog = Join-Path $fixture 'drive-receipts.txt'
& $godot --headless --audio-driver Dummy --path $source --no-header --quit-after 100 --script res://tools/alloy/drive_receipt_check.gd 2>&1 |
    Out-File -LiteralPath $driveLog -Encoding utf8
if ($LASTEXITCODE -or (Select-String -LiteralPath $driveLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
    !(Select-String -LiteralPath $driveLog -SimpleMatch 'CX drive receipts waypoint=false heading=true preview=false moved=true requests=2' -Quiet)) {
    Get-Content -LiteralPath $driveLog -Tail 16
    throw 'Camera drive receipt disagreed with the outgoing commands.'
}
Get-Content -LiteralPath $driveLog | Select-String '^CX drive receipts' | ForEach-Object { $_.Line }
$moveLog = Join-Path $fixture 'quickbar-moves.txt'
& $godot --headless --path $source --no-header --quit-after 600 --script res://tools/alloy/quickbar_move_check.gd -- $log $modelLog 2>&1 |
    Out-File -LiteralPath $moveLog -Encoding utf8
if ($LASTEXITCODE -or (Select-String -LiteralPath $moveLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
    !(Select-String -LiteralPath $moveLog -SimpleMatch 'CX quickbar commands visits=4 assignments=8 stale=0' -Quiet)) {
    Get-Content -LiteralPath $moveLog -Tail 16
    throw 'Quickbar move emission or pre-send validation failed.'
}
Get-Content -LiteralPath $moveLog | Select-String '^CX quickbar commands' | ForEach-Object { $_.Line }
$priorMoves = $env:NWNANALOG_CHECK_QUICKBAR_MOVES
$priorRuntime = $env:NWNANALOG_CHECK_SHORTCUT_RUNTIME
try {
    $env:NWNANALOG_CHECK_SHORTCUT_RUNTIME = $godot
    $env:NWNANALOG_CATALOG_TEST_INSTALL = $game
    $env:NWNANALOG_CHECK_QUICKBAR_MOVES = $moveLog
    $packets = & node --test --test-name-pattern="CX installed (quickbar (moves|releases)|bag sale)" "$source/tools/alloy/inventory_inputs.test.mjs"
    if ($LASTEXITCODE -or !($packets -match 'CX move packets verified across four visits') -or
        !($packets -match 'CX bag sale visits=4 packet=matched foreign=quiet changed=4 replaced=quiet closed=quiet') -or
        !($packets -match 'CX inventory shortcut packets=48 stale=48 enchanted=3 owned=16 saved=matched equipped=16 pairs=8 child=8 unidentified=4 cues=48 retired=4')) {
        $packets | Write-Output
        throw 'CX quickbar assignment packet check failed.'
    }
    $packets | Select-String 'CX move packets verified|CX inventory shortcut packets=|CX bag sale visits=' | ForEach-Object { $_.Line }
} finally {
    $env:NWNANALOG_CHECK_QUICKBAR_MOVES = $priorMoves
    $env:NWNANALOG_CHECK_SHORTCUT_RUNTIME = $priorRuntime
    $env:NWNANALOG_CATALOG_TEST_INSTALL = $catalogBefore
}
if ($CheckNuiChild) {
    foreach ($case in @(
        @($log, '^CX solver boot=False groups=\d+ calls=[1-9]\d* visited=\d+/[1-9]\d* off=0 active=0 constraints=0 suggests=0$', '-1'),
        @($modelLog, '^CX solver boot=True groups=\d+ calls=0 visited=0/0 off=0 active=1 constraints=[1-9]\d* suggests=[1-9]\d*$', '0')
    )) {
        if (@(Select-String -LiteralPath $case[0] -Pattern $case[1]).Count -ne 1 -or
            @(Select-String -LiteralPath $case[0] -SimpleMatch 'NuiLayoutErrors: a server window could not lay out').Count -ne 1 -or
            @(Select-String -LiteralPath $case[0] -SimpleMatch '[notice] A server window could not lay out: 3 of its rules').Count -ne 1 -or
            @(Select-String -LiteralPath $case[0] -SimpleMatch "CX solver disposed groups=0 tracked=$($case[2])").Count -ne 1) {
            throw "Missing CX layout execution or teardown in $($case[0])."
        }
    }
}
foreach ($sessionLog in $log,$modelLog) {
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX cold notice unsized=refused deviceSubmits=[1-9]\d* presented=1 frame=unchanged gui vk: 0 submits, 1 draws$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'GuiPassVk: LIVE -- Vulkan draws the GUI').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX released frame rect 0x0, scale 1, target 0x0').Count -ne 1 -or
        (Select-String -LiteralPath $sessionLog -SimpleMatch 'REFUSED UpdateBuffer: stale buffer' -Quiet)) {
        throw "Missing cold GUI draw, normal flush or window release in $sessionLog."
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX pregame hint control=NewButton skin=before-text vertices=[1-9]\d* notice=separate cut=clean withdrawn=quiet released=clean$').Count -ne 1) {
        throw "Missing CX pregame popup artwork, foreground or lifetime in $sessionLog."
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX ground click mask=[0-9a-f]+ surface=\d+ face=\d+ below=True excluded=miss short=miss outside=miss plane=0 tile=retired scene=retired$').Count -ne 2) {
        throw "Missing ground click or retired walkmesh checks in $sessionLog."
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX model reload swaps=\d+ tile=ttr01_g01_01 static=plc_x0_jar mobile=.+ gate=disabled old=unheld rejected=quiet ground=retained$').Count -ne 2) {
        throw "Missing installed model reload or subtree restoration in $sessionLog."
    }
    if ($env:NWNANALOG_CHECK_PRISMS) {
        $exitIds = Get-Content -Raw -LiteralPath $env:NWNANALOG_CHECK_PRISMS | ConvertFrom-Json
        $seen = @(Select-String -LiteralPath $sessionLog -Pattern '^CX trigger id=(\d+) outline=4 faces=2 rejected=7 duplicate=quiet readd=owned revoke=clean rust=clean$' |
            ForEach-Object { $_.Matches[0].Groups[1].Value })
        $a = $exitIds.dense_a.initial[0]
        $b = $exitIds.dense_b.initial[0]
        if ($a -eq $b -or ($seen -join ',') -ne "$a,$b,$a,$a") {
            throw "Missing DensePerf trigger admission or release in $sessionLog."
        }
        $highlighted = @(Select-String -LiteralPath $sessionLog -Pattern '^CX trigger highlight id=(\d+) authored=0 signed=-2/2 half=independent foreign=quiet restored=on retired=quiet$' |
            ForEach-Object { $_.Matches[0].Groups[1].Value })
        if (($highlighted -join ',') -ne "$a,$b,$a,$a") {
            throw "Missing native trigger highlight or withdrawal in $sessionLog."
        }
        $colors = @(Select-String -LiteralPath $sessionLog -Pattern '^CX trigger params id=(\d+) default=blue hover=held preference=changed reset=blue blocked=clear enrolled=4 drawn=4 suppressed=([1-9]\d*) retired=quiet$' |
            ForEach-Object { $_.Matches[0].Groups[1].Value })
        if (($colors -join ',') -ne "$a,$b,$a,$a" -or
            !(Select-String -LiteralPath $sessionLog -SimpleMatch 'TriggerHighlight: the Vulkan area-transition highlight is LIVE -- 1 trigger(s), 4 outline point(s)' -Quiet) -or
            (Select-String -LiteralPath $sessionLog -SimpleMatch 'TriggerHighlight: the Vulkan area-transition highlight NOT DRAWN' -Quiet)) {
            throw "Missing native trigger colors or draw in $sessionLog."
        }
        $picks = @(Select-String -LiteralPath $sessionLog -Pattern '^CX trigger submitted pick id=(\d+) surface=30 excluded=miss$' |
            ForEach-Object { $_.Matches[0].Groups[1].Value })
        if (($picks -join ',') -ne "$a,$b,$a,$a") {
            throw "Missing submitted world trigger pick in $sessionLog."
        }
    }
    $expectedMaps = @(
        "^CX tileset source='tdc01__ref01' texture=\d+ label='tex tdc01__ref01' stable=True on, tdc01__ref01, 1 area adopts$"
        "^CX tileset source='tin01__ref01' texture=\d+ label='tex tin01__ref01' stable=True on, tin01__ref01, 2 area adopts$"
    )
    if ($sessionLog -eq $modelLog) {
        $expectedMaps += @(
            "^CX tileset source='' texture=0 label='' stable=True on, chrome1 \(fallback\) NOT RESOLVED, 3 area adopts, 1 fallbacks, 1 FAILURES$"
            "^CX tileset source='absent_map_025' texture=0 label='' stable=True on, chrome1 \(fallback\) NOT RESOLVED, 4 area adopts, 2 fallbacks, 2 FAILURES$"
        )
    } else {
        $expectedMaps += @(
            "^CX tileset source='' texture=\d+ label='tex chrome1' stable=True on, chrome1 \(fallback\), 3 area adopts, 1 fallbacks$"
            "^CX tileset source='absent_map_025' texture=\d+ label='tex chrome1' stable=True on, chrome1 \(fallback\), 4 area adopts, 2 fallbacks$"
        )
    }
    foreach ($binding in $expectedMaps) {
        if (@(Select-String -LiteralPath $sessionLog -Pattern $binding).Count -ne 1) {
            throw "Missing CX tileset binding $binding in $sessionLog."
        }
    }
    foreach ($cancelled in 'False','True') {
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX tileset cancelled=$cancelled released=True frame=unchanged$").Count -ne 4) {
            throw "Missing CX tileset retirement cancelled=$cancelled in $sessionLog."
        }
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX player LOD controlled=stable attachment=separate return=clean$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX character shared=isolated jar=static,dynamic,static lod=matched foreign=refused retired=clean$').Count -ne 2) {
        throw "Missing CX character designation or carried light evidence in $sessionLog."
    }
    # One initial visit, one reentry and four departures during loading.
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX kind static=9 creature=none$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX robe churn=False frames=44 followed=44 matches=440 retired=clean$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX robe churn=True frames=44 followed=44 matches=440 retired=clean$').Count -ne 5 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX kind wearer=1 armor=15 cloak=1 sword=3 receivers=19 turn=stable$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX kind loose=0 chest=9 door=10 creature=none retired=clean$').Count -ne 2) {
        throw "Missing CX placement kind, receiver ownership or garment lifetime in $sessionLog."
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX area clock raw=seconds boundaries=14 steady=night held=45 terminal=owned ended=clean').Count -ne 4) {
        throw 'Missing raw area clock, terminal frame or rewind coverage.'
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX spell drop released, old hit and assignment refused$').Count -ne 2) {
        throw 'Retained stock spell drop output.'
    }
    foreach ($icon in 'is_resurrec','is_flmstrike') {
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX quickbar artwork $icon [1-9][0-9]*x[1-9][0-9]* original-lookup=0 quickbar=6$").Count -ne 4) {
            throw "Missing CX quickbar icon on button or shared owner: $icon."
        }
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX quickbar artwork replacement, sharing, invalid index, malformed name and release passed').Count -ne 2) {
        throw 'Missing CX quickbar artwork lifetime checks.'
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX radial original windows=0 callbacks=0$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX radial lifecycle windows=1 duplicate=refused restart=fresh callbacks=1 released=True').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX item source is_protcircl children=is_circevil,is_circgood activated=0$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX trade window promoted=4 ordinary=5 disabled=9 headers=18 released=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX radial cascade empty=refused escape=clean outside=clean stale=refused calls=1 leaf=1 receipt=[1-9]\d*$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX radial tree root=3 child=0,1 retained=True duplicate=refused retired=clean').Count -ne 2) {
        throw 'Missing item menu source or original startup control.'
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX armor installed candidates=5 held=5 quads=4/4 pending=\d+$').Count -ne 2 -or
        !(Select-String -LiteralPath $sessionLog -Pattern '^CX armor installed .* pending=[1-9]\d*$' -Quiet) -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX armor tinted candidates=5 held=5 quads=4/4 pending=\d+$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX armor missing candidates=5 held=11 quads=1/1 pending=\d+$').Count -ne 2) {
        throw 'Missing CX armor loading, compacted dyes or terminal default checks.'
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX quickbar pair drag layers=4 release=outside assignments=0').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX quickbar item shared=held withdrawn=gone palette=changed composite=restored').Count -ne 2) {
        throw 'Missing item drag, withdrawal or palette replacement.'
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX quickbar cursor icon=\S+ at=\d+,\d+ visible=\d+ changed=\d+ onTop=[1-9]\d* restored=True$').Count -ne 2) {
        throw 'Missing independent sheet overlay over an installed quickbar.'
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX quickbar service visits=2 models=1 stale=refused late=refused snap=released').Count -ne 1) {
        throw 'Missing CX quickbar service lifetime checks.'
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX quickbar settings F2=warn-cancel F12=warn-confirm writes=0').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX quickbar bind slot=[0-9]+ modifier=ignored clear=both restored=True holder=quickbar\.keys scoped=True policy=preserved$').Count -ne 2) {
        throw 'Missing quickbar key conflict, confirmation or policy checks.'
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX quickbar pointer slot=[0-9]+ held=1,2,0 tips=1,2 nui=True gui=True modal=True unfocused=True drag=True type=True swap=True$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX quickbar swap from=[0-9]+ to=[0-9]+ icons=1 emitted=1 activated=0 covered=blocked locked=blocked protected=blocked withdrawn=clean slots=unchanged$').Count -ne 2) {
        throw 'Missing CX quickbar pointer, layer, modifier or slot drag checks.'
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX quickbar viewport=640x360 active=False stock=False rects=0').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX quickbar grid 640x360 centre=320,180 vertices=[1-9][0-9]* released=True$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX quickbar group grip=live anchor=saved relayout=retained restore=matched commands=0 writes=0').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX quickbar binding focus lost=retained keys=refused reentry=').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX compass reentry=(True|False) stock=live hidden=live custom=live master=stock held=honored released=restored$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX compass detached=refused').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX quickbar stock slot=[0-9]+ snap=matched released=True$').Count -ne 7 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX inventory quickbar custom=False item=[0-9a-f]+ button=[0-9]+ policy=matched blocked=clean held=1 sticky=1$').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX inventory quickbar custom=True item=[0-9a-f]+ button=[0-9]+ policy=matched blocked=clean held=1 sticky=1$').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX stock items reentry=(False|True) pair=2 spells=2 children=2 parent=1 cleared=True$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog window reentry=(False|True) duplicate=refused hidden=admitted released=clean$').Count -ne 2 -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX stock panel page=0 rows=2 draws=[1-9]\d* vertices=[1-9]\d*(,[1-9]\d*){3} picks=matched$').Count -ne 2) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX stock panel page=1 rows=1 draws=[1-9]\d* vertices=[1-9]\d*(,[1-9]\d*){3} picks=matched$').Count -ne 2) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX stock handoff page=0 rows=2 current=True overlay=False$').Count -ne 2) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX stock handoff page=1 rows=1 current=True overlay=False$').Count -ne 2) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog retry stock page=[01] receipt=\d+ stale=refused cleared=True$').Count -ne 4) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog retry overlay page=0 receipt=\d+ stale=refused cleared=True$').Count -ne 2) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX ending stock=(True|False) offered=False local=True retired=True$').Count -ne 4) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX ending stock=(True|False) offered=True local=False retired=True$').Count -ne 4) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog report observed=True vertices=[1-9]\d* stale=refused pick=matched$').Count -ne 1) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog report observed=False vertices=[1-9]\d* stale=refused pick=matched$').Count -ne 1) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX chat overlap stock=(True|False) first=typing second=abort$').Count -ne 4) -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat module hours=3 early=3 drawn=3 midnight=retained stale=refused invalid=2 history=stable').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat incoming installed=2 dm=2 bytes=1 clipped=1 rejected=5 stale=refused borrowed=released').Count -ne 2 -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX status chat gate=honored reply=local sent=0$').Count -ne 2) -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX rejected duplicate Quick Chat before dialog and retained the active area, window and W/D selections.').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX rejected the compiler after failed dialog admission and retained the chat session.').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX model console verified syntax, installed model, two local replies and no server send.').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat outgoing sends=11 focus=30 channels=6 tells=5 suppressed=4 echo=bytes identity=retained prefill=3 feedback=3').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX chat portrait image=po_hu_m_28_t medium=[1-9]\d*x[1-9]\d* clipped=1 hit=matched$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat portrait click current=1 offline=0 prefill=2 messages=0').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat portrait missing=absent release=clean').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX chat native frame draws=[1-9]\d* catalog=owned$').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX chat draw range frames=[1-9]\d* foreign=refused text=[1-9]\d* skin=[1-9]\d*$').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat skin release=clean').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat party invite=2 accept=1 suppressed=4 cancel=clean feedback=3').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX delayed speaker old=7 live=57 replacement=isolated rejected=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat roster snapshots=8 player0=valid control=2 plate=peer guest=unselected duplicate=atomic delete=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat completion reads=8 loss=1 order=reversed cycle=stable duplicates=collapsed hidden=excluded self=excluded tell=closed travel=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat keys enter=2 scalar=1 erase=2 copy=1 cut=1 paste=1 slash=2 cancel=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target stock mouse=refused assist=off tab=refused lock=0 callbacks=0').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target stock mouse=live aim=live tab=refused lock=0').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target postPresent=1 afterAim=true duplicate=refused').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target action spell=14 hover=door tab=unbound activation=refused fires=0').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target prompt spell=14 owner=exact tap=release repeat=held keyboard=blocked dialog=blocked inactive=retired stale=refused malformed=retired withdrawal=quiet focus=quiet cursor=once pending=retired').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target area objects=required hidden=excluded highlight=required lock=door aim=once interact=matched fire=lock renewed=cleared reacquired=door clear=key').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target renewal during=lock inherited=false').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target renewal during=acquisition inherited=false').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target frame door=retained palette=door+placeable actor=followed repeat=stable clear=preserved withdrawal=once').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target click verdict=LockOnly lock=0 clicks=unchanged').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target world self=pass objects=required stale=refused first=lock second=pass').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target attack key=consumed refused=uncounted current=once repeat=quiet friendly=quiet empty=quiet').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX glow inputs lock=claimed held=claimed pointer=claimed suppressed=retained empty=removed effect=unclaimed').Count -ne 8 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX glow submitted pulse=advanced texture=resident withdrawn=clean').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX glow retired binding=clear claims=0 texture=clear').Count -ne 8 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target spell current=lock latch=self owner=required release=immediate').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target guard=5340 portrait=po_el_m_10_m quads=1 name=present hit=current').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target enemy neutral=quiet attack=acquired palette=enemy cleared=once unrelated=retained').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target selection tab=manual ally=quick focus=retired shift=reverse lock=toggle').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target window door=renewed name=drawn hit=current withdrawal=immediate released=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target window close=owned lock=cleared grab=released').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target queue dismissal=quiet withdrawal=once repeat=quiet refused=1').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target queue dismissal=quiet withdrawal=once repeat=quiet accepted=1').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target portrait self=pass ctrl=pass disabled=pass associate=locked removed=cleared').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target stop pending=retired lock=retired mouse=off highlight=released').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target replacement old=placeable next=renewed-door off=once inherited=false').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX Interact feedback live empty=0,0 duplicate=refused faces=reacquired release=clean shown=[1-9]\d*,[1-9]\d*$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX Interact policy before-area=19 refused=escape,range corrected=true disconnect=restored writes=0').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX device departure first=area clears=1 sessionDelta=1 camera=released sender=released interact=restored').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX device departure first=disconnect clears=1 sessionDelta=1 camera=released sender=released interact=restored').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX Interact photo active=refused keyboard=free chord=resolved owner=KeysFree').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX Interact gate gameplay=required focus=required typing=blocked edit=blocked modal=blocked owner=blocked suppress=blocked options=blocked hidden=live F9=once Mouse4=passed resumed=live').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target inputs camera=matched stale=refused keys=3 original=unavailable').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse actions rows=[1-9]\d* duplicate=[1-9]\d* hostile=[1-9]\d* ground=[1-9]\d* rejected=7$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse queue counts=0,1,2,0 target=matched no-panel=empty failure=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse HUD hidden=attack options=cancel resumed=attack stale=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse service owners=2 crosshair=reused toggle=F,Mouse4,F5 cursors=3 rollback=clean stale=refused writes=0$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse pointer walk=allowed self=visible door=visible hidden=live owner=checked stale=refused released=2$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse capture windows=2 idle=clean retired=clean$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse window streams=2 events=32 idle=forward cursor=matched invalid=refused stale=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX target camera model=\w+ player=[1-9]\d* target=[1-9]\d* mode=once yaw=turned pitch=tilted chase=suppressed stale=refused release=clean$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX target camera model=\w+ player=[1-9]\d* target=[1-9]\d* mode=locked yaw=turned pitch=tilted chase=suppressed stale=refused release=clean$').Count -ne 2 -or

        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target drive locked=False turn=1 run=0 strafe=1 abort=0 denied=8 preview=unsent').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target drive locked=True turn=0 run=1 strafe=0 abort=1 denied=8 preview=unsent').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX stock drive permission off=4/4 keys=1/1 active=0/0').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX grafts owned=15 riders=1 missing=refused duplicate=retired nested=owned$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX outfit outside=0 arrived=([1-9]\d*)/\1 stale=0 cloak=[1-9]\d* carried,travel,turn$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX outfit retired=[1-9]\d* stale=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX streaming enabled=True textures=[1-9]\d* resident=1024 held=0 busy=[1-9]\d* full=[1-9]\d* cleared=True retired=clean$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX streaming enabled=False textures=[1-9]\d* resident=1024 held=0 busy=0 full=0 cleared=False retired=clean$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX readout native=frame,text above=text drag=moved probe=sent reentry=True retired=clean$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX readout native=frame,text above=text drag=moved probe=sent reentry=False retired=clean$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX drive wire locked=(True|False) permission=0,1 ai=denied kind=denied range=refused roundtrip=3600 side=matched$').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX drive binding player=[1-9]\d* allowed=0,1 overflow=refused heading=0$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse camera hidden=aim,fire-gated self=excluded dialogue=allowed,suppressed,alt,close fractional=clear,pass stale=refused photo=handoff$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse active mode=1 hold=relative walk=refused self=hidden alt=release,return focus=release middle=relative right=click,drag restore=once$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse hudCursor frames=10 beforeDraw=matched hidden=held focus=release options=release dialog=release cutscene=release visible=release stale=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX camera service active=1 gates=dialog,cutscene,clear,attached,lock mode=1 fov=53 release=clean thread=refused stale=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX device held-drag capture=released origin=restored warp=once hud=restored').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX photo input keys=window remap=live layout=physical editing=guarded repeat=held drive=installed,modified wheel=roundtrip look=relative warp=once,close rebind=clean entries=retained focus=released stale=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX fog pick phase=[023] clip=45 rendered=48 endpoints=matched$').Count -ne 12 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX fog pick phase=1 clip=45 rendered=45 endpoints=matched$').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX photo cut jump=\S+ reset=consumed steady=clear$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX photo path panel=drawn points=2 samples=16 edit=replace,undo,redo walk=blocked,allowed,paused stale=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX photo editor pointer=owned escape=field paste=61 nudge=62 tab=57 focus=released chat=inactive$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX photo subject idle=true evicted=true recipes=retired$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX photo frame shown=[1-9]\d* restored=[1-9]\d* hidden=resident camera=refused stale=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX photo skin release=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX photo catalog admission=rolled-back refresh=retained').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX photo reentry retained=2 playing=false clear=accepted$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX photo commands=both motion=scene walk=1 drive=blocked server=clamped combat=refused,exit fov=restored hud=preserved rebind=clean thread=refused$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX camera drive keys=6 walk=1 turn=scene abort=held gated=dialog preview=unsent interrupted=cleared pending=retired thread=refused invalid=unchanged off=stock$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX camera follow owners=2 reader=matched solves=2 clamp=held sameScene=required release=clean$').Count -ne 2 -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX widget child opens=1 third=1 widgets=28 armed=True hit=True row=-1 frames=7 commands=[1-9]\d*$').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX placement child=420x180 rects=1 screen=640x360 before=680x390 after=640x360 active=False').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX placement drag=True edge=0 shift=4 released=True').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX placement withdrawal=clean resumed=live').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX feedback live hit=third press=30 motion=outside release=clean bottom=').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX feedback cues=button,close,open settings=live cancel=clean').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX hydration root before=0 opened=1 tick=1 held=1 open=1').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX hydration pending=1 shown=1 framed=True rects=1 widgets=0').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern 'NuiHydration: win="root" -> all_binds .*declared=16, overflow=false, groups=2, hud=false, binds=17, matched=16/16, overlay_frames=2\)').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX hydration overlay=[1-9]\d* binds=17 ready=0 widgets=[1-9]\d* opened=1 stale=refused$').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX hydration name-only rows=12000 bytes=\d+ held=True$').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX hydration oversized name=skipped valid=17 ready=immediate').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX hydration ordinary duplicate=refused withdrawn=clean disabled=released,skipped').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX scrollbar original installed=False native=2 ').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX visibility original installed=False native=2 ').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX visibility list active=255 away=0 dwell=0 row=\d+ hover=True$').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX visibility fade-in=[1-9]\d* fade-out=[1-9]\d* held=visible released=hidden motion=instant setting=live$').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX visibility horizontal=shown,hidden,shown fitted=absent withdrawing=[1-9]\d*$').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX scrollbar growth=live drag=paired page=3 audio=local,global,on foreign=refused').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX feedback detached=clean').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX widget current=nested rollback=parent,empty occlusion=front image=released cull=1 busy=refused withdrawal=once released=true').Count -ne 1) -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX recorder policy=paired binds=2 settings=gui,nui callbacks=bind,release rejoin=bound disconnect=silent').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX NUI capabilities owner=[12] record=1 policy=1 item=1 look=0 models=0$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX NUI capabilities owner=3 record=1 policy=1 item=1 look=1 models=1$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX model capability shutdown=clean').Count -ne 1 -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX card model name=plc_x0_jar request=popup image=6 reused=live toggle=restored area=clean version=9').Count -ne 2) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX card model login=[01] modelview=9 master=once setting=once itemicons=independent$').Count -ne 2) -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX icon look helmet=identical armor=dyed default=installed malformed=refused palette=recovered reuse=exact').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX window visibility hides=12 restores=12 released=true$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse window concurrent reports=64 admissions=64 releases=64$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse requests packets=13 cancellation=cleared stale=refused thread=checked retired=clean$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse feedback sessions=2 labels=13 malformed=refused unchanged=1$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse aim scan=door hidden=excluded highlight=required withdrawn=excluded self=excluded idle=quiet release=clean$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX mouse rules door=[1-9]\d* self=[1-9]\d* manual=[1-9]\d* mask=[1-9]\d* kit=distinct unready=refused fires=0$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target keys policy=5 duplicate=refused rollback=clean stale=refused retired=0 writes=0').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target source current=matched stale=5 metadata=3 zero=2 original=absent').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target names original=unavailable creature=matched placeable=matched override=bounded').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX target frame admissions=2 duplicate=refused unlocked=hidden chat-grabs=preserved release=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX voice root=5 combat=9 missing=8 indices=preserved stale=refused grab=retired').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat channels settings=6 notifications=6 mask=63 replacement=read restored=clean').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX chat surfaces=2 text=owned focus=released travel=retained disconnect=clean').Count -ne 2 -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog server stock=(True|False) gates=5 closed=1 dialog=open binding=released$').Count -ne 4) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog order stock=(True|False) top=(menu|bag|dialog) dialogFirst=(True|False) abort=1 other=unchanged$').Count -ne 12) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog keys stock=(True|False) digits=2 abort=1 continue=1 copy=queued selection=(True|False) focus=matched$').Count -ne 4) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX stock restart empty=True stale=refused$').Count -ne 2) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog resident disconnect hardClose=(False|True) released=clean$').Count -ne 2) -or
        ($DialogModule -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX dialog pages rows=2,1 ordinal=0 hidden=drawn portrait=matched missing=empty released=clean$').Count -ne 2) -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX inventory circle reentry=(False|True) child=is_circevil next=is_circgood parent=is_protcircl$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX inventory owned bag reentry=(False|True) child=[0-9a-f]+ closed=clean$').Count -ne 2) {
        throw 'Missing stock or custom quickbar snapping, grid or withdrawal.'
    }
    foreach ($visit in 'False','True') {
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX inventory gold frame reentry=$visit text=[1-9]\d* clamped=matched icons=6 carry=[1-9]\d* move=matched cancel=clean$").Count -ne 1) {
            throw "Missing drawn gold controls or cursor on reentry=$visit"
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX inventory release reentry=$visit ownerHits=matched close=independent windows=clean faces=clean$").Count -ne 1) {
            throw 'Missing owner-specific inventory submissions or release.'
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX inventory search reentry=$visit player=filtered associate=filtered other=unchanged solo=matched restored=all$").Count -ne 1) {
            throw 'Missing native inventory search or cross-owner isolation.'
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX quickbar keys reentry=$visit slot=[0-9]+ visible=1 hidden=1 blocked=clean escape=released stale=refused$").Count -ne 1) {
            throw 'Missing CX quickbar keyboard activation, refusal or release.'
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX custom quickbar reentry=$visit slot=[0-9]+ icon=\S+ loose=$visit grip=cancelled quads=1 covered=refused hidden=keys released=clean$").Count -ne 1) {
            throw 'Missing CX window, spell icon, slot or keyboard release.'
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX quickbar foreground loose=$visit cells=4 rotate=3 layers=10/10 backgrounds=2$").Count -ne 1) {
            throw 'Missing paired, rotated or enchanted shortcut layers.'
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX quickbar items reentry=$visit server=4 pair=empty icons=is_resurrec,is_flmstrike blueprint-checks=9 rebound=clean released=True$").Count -ne 1) {
            throw 'Missing CX quickbar item inputs or release.'
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX spell chooser reentry=$visit parent=\d+ child=\d+ slot=\d+ cancel=clean modal=blocked requests=1$").Count -ne 1) {
            throw 'Missing installed child spell assignment.'
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX spell drop reentry=$visit spell=\d+ stock=\d+ picks=1 requests=1 packed=exact covered=refused$").Count -ne 1) {
            throw 'Missing CX quickbar assignment from the installed spellbook.'
        }
    }
    $wavKind = if ($sessionLog -eq $modelLog) { 2 } else { 1 }
    # The installed control session emits eight scroll cues. Of the
    # three extra page presses only the last has both sound settings on.
    if ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX UI sound kind=\d+ WAV=.*"gui_scroll": 9[, ]').Count -ne 1) {
        throw "Unexpected scrollbar sound delivery in $sessionLog."
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX UI sound kind=$wavKind WAV=").Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX spell audio released, disabled UI and book exercised, no managed replacement$').Count -ne 2) {
        throw 'Missing CX area UI sound playback or release.'
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat original hook=off window=absent factory=UnderGui status=absent callback=quiet released=1').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX combat window=UnderGui duplicate=refused hook=off face=([1-9]\d*)/[1-9]\d*/\1 release=clean$').Count -ne 2 -or
        (Select-String -LiteralPath $sessionLog -Pattern '\[combattext\] (draw fault|capture failed)' -Quiet)) {
        throw 'Missing CX combat text window or font lifetime checks.'
    }
    if (!(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat catalog ring=wrapped disclosure=separate withdrawal=exact expiry=isolated clear=empty' -Quiet)) {
        throw 'Missing CX combat text lifetime probe.'
    }
    if ($CombatReports -and (
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat ring accepted=127 overflow=1 removed=125 wrapped=ordered cap=exact high=both release=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat area release live=1 pending=1 reentry=empty retired=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat withdrawal pending=2 repeated=0 changed=0 live=1 mixed=2 targets=clean').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX combat projection banner=94 active=1 anchor=ready gameObject=absent vertices=[1-9]\d*$').Count -ne 2)) {
        throw 'Missing exact CX combat text withdrawal or projection check.'
    }
    if (($CombatReports -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat stats banner=6 withdrawn=5 expired=1 duplicates=refused').Count -ne 2) -or
        ($CombatWire -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX combat stats pending=1 hidden=quiet single=[1-9]\d* stacked=[1-9]\d* rows=2 withdrawn=3$').Count -ne 2)) {
        throw 'Missing combat slot and batch diagnostic checks.'
    }
    if ($AttackWire -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX combat attack packets=28/31/36 banner=[1-9]\d* damage=[1-9]\d* chest=withdrawn attacker=retained$').Count -ne 2) {
        throw 'Missing mixed attack and placeable damage checks.'
    }
    if ($CombatWire -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX combat damage packet=191 vertices=[1-9]\d* stale=2 retired=quiet hidden=quiet missing=quiet behind=quiet restored=1 withdrawn=1$').Count -ne 2) {
        throw 'Missing isolated original CC3 projection and exact retirement.'
    }
    if ($CombatReports -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat target fields=5 high=both low=both numeric=matched oldest=1 cap=2 banner=separate full=refused short=refused unaligned=refused').Count -ne 2) {
        throw 'Missing full CX combat key checks.'
    }
    if ($CombatReports -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat numeric identity disclosures=3 stack=0/1 shared=1 evicted=oldest live=2 clear=all').Count -ne 2) {
        throw 'Missing numeric combat target collision trial.'
    }
    if ($CombatReports -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat capture gate=anchor+object+master+ui+policy bytes=0/1024/1025 latin1=exact rgb=exact kinds=both banner=6/6 ring=0/1/0 hook=off').Count -ne 2) {
        throw 'Missing CX Rust combat text capture checks.'
    }
    if ($CombatReports -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX combat packets damage=3 banner=94 serial=5 fonts=matched anchor=available gameObject=absent hook=off live=0').Count -ne 2) {
        throw 'Missing original combat text receipts or anchor trial.'
    }
    if ($PlateActor -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX held Tab id=\d+ lifetime=\d+/\d+ word=2 pending=1 drawn=1 withdrawn=1$').Count -ne 2) {
        throw 'Missing held Tab feedback for the disclosed actor.'
    }
    if ($PlateActor -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX damage disclosure id=\d+ lifetime=\d+/\d+ level=0 vertices=([1-9]\d*)/[1-9]\d*/\1$').Count -ne 2) {
        throw 'Missing CX submissions for the disclosed damage byte.'
    }
    if ($PlateActor -and (
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX plate portrait name=po_el_m_06_m resident=64x128 vertices=[1-9]\d* quads=1 sampler=texture disabled=empty restored=1$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX plate portrait absent=quiet hidden=empty withdrawal=empty missing=failed replacement=exact release=clean').Count -ne 2)) {
        throw 'Missing CX nameplate portrait ownership or release.'
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX plate Tell actor=\d+ disabled=quiet current=exact cutscene=quiet invalid=4 withdrawn=quiet release=paired cancelled=7 sent=0$').Count -ne 2) {
        throw 'Missing CX nameplate Tell admission, cancellation or lifetime checks.'
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX plate stats current=matched hidden=empty behind=empty withdrawn=empty hit=accepted clicks=7 release=clean').Count -ne 2) {
        throw 'Missing CX nameplate diagnostic checks.'
    }
    if ($CheckPlateInput) {
        $probe = @(Select-String -LiteralPath $sessionLog -SimpleMatch '[nameplate probe]')
        if ($probe.Count -ne 4 -or
            @($probe.Line -match '\[nameplate probe\] draw=640x360 used=\(0,0,640,360\) camvp=\(0,0,0,0\) glvp=MISSING .*campos=\(.+\) camfwd=\(0,0,-1\) visible=1$').Count -ne 2 -or
            @($probe.Line -match '\[nameplate probe\] id=0x[0-9a-f]+ type=5 .*raw=\(320,180\) draw=\(320,180\) world=\(5,5,0\) fwddot=[0-9].*plated=True bubble=False alive=True band=-1').Count -ne 2 -or
            @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX nameplate probe gate=honored feedback=1/3/1/0/2 object=resolved camera=current released=clean').Count -ne 2) {
            throw 'Missing CX status, probe data or one-shot release.'
        }
    }
    if ($CheckPlateInput -and (
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX damage original installed=6 rust=-1 tlk=6409 generation=advanced captions=0').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX damage installed=6 physical=matched cache=retained override=colored restored=6 sparse=3 cap=256 withdrawal=empty truncated=refused republish=6').Count -ne 2)) {
        throw 'Missing CX damage table source or lifetime checks.'
    }
    if ($CheckPlateInput -and (
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX speech original lines=77 sources=2 banked=0 hook=off tell=0 received=e8a8ff$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX speech delivered tell=e8a8ff quick=peer\+self channel=filtered tlk=12/9[.,]5625 release=ordered blank=exact expired=quiet withdrawal=exact$').Count -ne 2)) {
        throw 'Missing CX speech input, native timing or dismissal checks.'
    }
    foreach ($reentry in 'False','True') {
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX spell prepare reentry=$reentry forget=1 click=1 loadout=1 refused=2 released=True$").Count -ne 1) {
            throw 'Missing CX preparation request or release.'
        }
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX spell cast spell=\d+ self=\d+ door=\d+ direct=2 cursor=2 packed=exact missing=refused invalid=refused$').Count -ne 2) {
        throw 'Missing CX direct spell or packed targeting cursor checks.'
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX spell examine spell=\d+ closed=True requests=3 exact=True child=back enter=both pointer=1 movement=free$').Count -ne 2) {
        throw 'Missing exact spell Examine callbacks on entry and reentry.'
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX spell wheel commands=[1-9]\d* scroll=restored tab=both movement=free rename=cancel closed=clean$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX spell search type=accepted backspace=edited clipboard=cut-paste enter=free keypad=free escape=free').Count -ne 2) {
        throw 'Missing native spell wheel and search keyboard checks.'
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX spell chord toggle=both plain=quiet held=once focus=cleared gameplay=free').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX spell capture shift=waiting F10=bound F12=refused escape=kept clear=both keyboard=free').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX spell buff key=[1-9]\d* reload=matched conflict=refused deleted=clean$').Count -ne 2) {
        throw 'Missing CX spell shortcut lifetime or auto-buff binding checks.'
    }
    foreach ($again in 'False','True') {
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX spell service reentry=$again windows=4 commands=3 coveredDraws=0 ready=26 textured=both released=[1-9]\d*$").Count -ne 1) {
            throw "Missing covered and textured CX spell windows on reentry=$again"
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX spell player reentry=$again players=4 slots=122 known=116 domains=[1-9]\d* spontaneous=[1-9]\d* uses=2-1 gain=independent zero=retained target=clean released=all$").Count -ne 1) {
            throw "Missing CX spell snapshot on reentry=$again"
        }
        if (@(Select-String -LiteralPath $sessionLog -Pattern "^CX spell catalog reentry=$again rows=[1-9]\d* named=[1-9]\d* high=[1-9]\d* parents=[1-9]\d* refresh=clean invalid=refused released=all$").Count -ne 1) {
            throw "Missing CX spell catalog on reentry=$again"
        }
    }
    foreach ($marker in 'CX original @model:jar Prepare unavailable, card texture still live after document and context close.',
                      'CX two windows held distinct jar textures and scenes, closing one kept the other lit.') {
        if (@(Select-String -LiteralPath $sessionLog -SimpleMatch $marker).Count -ne 1) { throw "Missing window control $marker" }
    }
    $withdrawal = @(Select-String -LiteralPath $sessionLog -Pattern '^CX retired queued stand-in texture=(\d+) kept=(\d+) before GUI flush\.$')
    if ($withdrawal.Count -ne 1) { throw 'Expected one window withdrawal before the upload.' }
    foreach ($index in 1,2) {
        $texture = $withdrawal[0].Matches[0].Groups[$index].Value
        if (@(Select-String -LiteralPath $sessionLog -SimpleMatch "GuiPassVk: model view target 64x64 on texture $($texture): a Vulkan image of its own").Count -ne 1) {
            throw "Missing or recreated window target $texture during a pending upload."
        }
    }
}

foreach ($sessionLog in $log,$modelLog) {
    foreach ($marker in 'CX window portrait=po_crimprpht_h crop=256x400 shifted=changed restored=exact replacement=ir_attack owners=2 withdrawn=released resupply=exact',
                      'CX portrait to lit model red to green to exact crop on one texture.',
                      'matched all 102400 decoded portrait pixels before upload.') {
        if (@(Select-String -LiteralPath $sessionLog -SimpleMatch $marker).Count -ne 1) { throw "Missing window artwork control $marker" }
    }
    foreach ($marker in 'CX window item=nw_wswls001 blocked=clean denied=unread retained=identity withdrawn=hidden same-id=fresh callbacks=released',
                      'CX rejected live server context release, both lit windows survived card expiry.') {
        if (@(Select-String -LiteralPath $sessionLog -SimpleMatch $marker).Count -ne 1) { throw "Missing item lifetime check $marker" }
    }
    foreach ($marker in 'CX window sheet lookup=False hooks=False raster=False sheet=64x64 master=True ready=False frame=True',
                      'CX window artwork helm=64x64 dye=changed sword=3 plain=is_light owners=2 blocked=empty withdrawn=empty same-id=exact retired=clean') {
        if (@(Select-String -LiteralPath $sessionLog -SimpleMatch $marker).Count -ne 1) { throw "Missing item artwork check $marker" }
    }
    $unknownItem = 'NuiItemIcons: @item:2a is not an item this client knows'
    $observed = @(Select-String -LiteralPath $sessionLog -Pattern @($unknownItem, '^CX held image plain=', '^CX held size original ',
        '^CX held artwork ', '^CX window name before ', '^CX window artwork ') | ForEach-Object {
        if ($_.Pattern -eq $unknownItem) { 'unknown' } else { $_.Pattern }
    })
    $expected = @('unknown', '^CX held image plain=', 'unknown', '^CX held size original ', 'unknown', '^CX held artwork ',
        '^CX window name before ', 'unknown', 'unknown', '^CX window artwork ')
    if (($observed -join '|') -cne ($expected -join '|')) {
        throw 'Expected CX empty icons for held and window images at initial denial, withdrawal and removal.'
    }
    foreach ($marker in 'CX window name before engine=False get=False size=0x0 resolved=0 held=True item=32x32',
                      'CX window named=is_light size=32x32 windows=2 toolbar=12 crop=changed restored=exact missing=rejected detach=rejected retired=clean') {
        if (@(Select-String -LiteralPath $sessionLog -SimpleMatch $marker).Count -ne 1) { throw "Missing native server window texture check $marker" }
    }
    if (@(Select-String -LiteralPath $sessionLog -Pattern '^CX player window actor=c_curst row=16 world=True app=False lookup=False dress=False red=[1-9][0-9]* green=[1-9][0-9]* clip=crun readmission=fresh withdrawal=clean$').Count -ne 1) {
        throw 'Missing live player preview lighting or admission check.'
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX light input declared=640 scale=2.2 yaw=90 z=1.5 unbound=identity').Count -ne 3 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX light effect bound yaw=90 speed=1.25 moving=True sibling=released duplicate=rejected foreign=rejected composed=True').Count -ne 3 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX light effect detached and unbound before shell retirement').Count -ne 3 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX light input owners released=6').Count -ne 1) {
        throw 'Missing native light transform or curve release check.'
    }
    $rows = @(Select-String -LiteralPath $sessionLog -Pattern '^CX lit appearance row=(\d+) model=(\w+) clip=ctaunt red=[1-9][0-9]* green=[1-9][0-9]* opens=(\d+)$' |
        ForEach-Object { $_.Matches[0].Groups[1].Value + '/' + $_.Matches[0].Groups[2].Value + '/' + $_.Matches[0].Groups[3].Value })
    if (($rows -join ',') -cne '179/c_hellhound/1,127/c_ogrea/2,179/c_hellhound/3' -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX lit item installed=3 parsed=rust loader=absent attached=2 opens=1 red=[1-9][0-9]* green=[1-9][0-9]*$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX item withdrawal parts=3 camera=gone scene=gone refused=missing,malformed,row image=0').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX model original spot=True wheel=True camera=.+ drag=False after=.+ sdl=False$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX model input wheel=live drag=.+ limit=.+ outside=tracked release=button,cancel,replace,close foreign=refused error=clean$').Count -ne 1 -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX held press child=third visits=2 pending=live confirmed=live expired=clean drag=once cancel=clean').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX card popup hit=third version=10 accepted=2 setting=once master=once full=is_light crop=po_crimprpht_h text=live malformed=dropped suspension=retained retired=clean').Count -ne 1) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX card look source=ihelm_001 cells=2x2 plt=6 shared=1 failed=once withdrawn=0 reminted=live raster=none').Count -ne 2) -or
        ($CheckNuiChild -and @(Select-String -LiteralPath $sessionLog -Pattern '^CX card item id=[0-9a-f]+ text=([1-9][0-9]*),[1-9][0-9]*,\1 image=6,0,6 retained=live error=clean$').Count -ne 2) -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX menu session accepted=2 property=1 hidden=live master=once retired=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX menu keys bound=4194305,4194309,4194310 dismiss=1 picks=2 unrelated=passed').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX menu popup icon=is_light face=nuiskin rebake=live pick=inspect away=empty server=silent suspension=retained grab=retired disconnect=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX menu source skin=4905 font=fnt_maintext ttf=790424 px=17 native=matched sources=game,server,loose missing=refused declaration=released').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX held login accepted=2 pick=2 image=3 drag=1 hidden=live setting=once master=once failure=recovered disconnect=silent').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX held artwork item=6 withdrawn=0 readmitted=6 policy=unchanged look=6').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX held image plain=6 pointer=live cursor=default,none undisclosed=empty model=6 release=clean resume=live absent=empty,recovered caps=2,3').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX held size original source=64x64 pointer=unknown cells=2x2 size=64x64').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX held original owner=live hits=armed icons=item,look sdl=absent radial=unavailable window=none caps=none').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX owned model original app=179 window=live shared=refused source=present').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX owned model app=179 independent=2 reuse=exact foreign=refused area=clean detach=clean window=live').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch "CxWindows: window 'modelview' set 15 key(s), 0 refused, 13 bound").Count -ne 3 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch "CxWindows: window 'modelview' closed, 15 key(s) released").Count -ne 3 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX wear sword=right shield=left copy=lit repeat=stable clear=clean malformed=refused actor=live').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX wear invalid=refused mixed=switched lookup=unwound retried=lit').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX listed player=16 private=3 actor=unchanged clear=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX mirror rules filtered=3 duplicates=2 declared=rewear clock=stable malformed=refused').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX mirror player=16 physical=8 append=stable detach=restored redress=fresh replacement=fresh clear=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX mirror owner same=rebound prefix=rebound competing=one-attached replay=none').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX mirror curve owners released=8').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX listed app=16,6 rows=4 rejected=1 riders=3 attached=last repeat=stable mute=changed invalid=refused replace=clean clear=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX cloak x2_it_mcloak001 row=3 model=pmh0_cloak_002 attached=root red=[1-9][0-9]* green=[1-9][0-9]* repeat=stable$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX cloak reuse=fresh shoulders=hidden,restored priority=last invalid=refused clear=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX actor program vdu_tex_stone grafts=15 attached=1 pending=0').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX actor program vdu_tex_ice grafts=15 attached=1 pending=0').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX actor program restored=true rows=170 invalid=refused missing=failed recovered=true').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX actor program retired=clean stale=refused').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX actor cloak mesh=pma0_cloak_001 base=Failed sampled=cloak_010 material=none').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX actor cloak mesh=pma0_cloak_001 base=Failed sampled=vdu_tex_stone material=none').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX armor nw_aarcl001 pmh0 grafts=17 palette=180 red=[1-9][0-9]* green=[1-9][0-9]* repeat=stable$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX armor reuse=fresh withdrawal=hidden literal=dyed torso=42 clear=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX helmet live (socket=False pieces=1|socket=True pieces=2) actor=unchanged released=True$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX helmet root=pmh0 idle=pause1 head=helm_001 socket=head_g palette=10 red=[1-9][0-9]* green=[1-9][0-9]*$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX helmet id=db_orcishhelm invalid=refused repeat=stable reuse=fresh withdrawn=hidden clear=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX row hand actor=none 179=root 127=rhand 179=root lights=stable table=restored invalid=clean clear=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX wear id=2a late=lit reuse=fresh withdrawn=hidden retry=clear failed=clean restored=lit').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX item id nw_wswls001 hidden=unread late=lit repeat=stable dye=fresh reuse=fresh withdrawal=clear restored=lit opens=4').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX appearance replaced withdrawn restored rejected=65535 no stale image or world actor').Count -ne 1) {
        throw 'Missing lit appearance transitions, replacement or rejection.'
    }
    if (@(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX preview light socket rejection, attachment and colour release verified').Count -ne 3 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX settings frame open=True waiting=True commands=[1-9]\d* floats=[1-9]\d* changed=[1-9]\d* nullGl=False vk=True$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX settings frame open=True waiting=False commands=[1-9]\d* floats=[1-9]\d* changed=[1-9]\d* nullGl=False vk=True$').Count -ne 5 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX settings output open=True own=[1-9]\d* text=[1-9]\d* skin=[1-9]\d* native=True$').Count -ne 5 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX settings art parts=14 frame=[1-9]\d* rows=[1-9]\d* resident=True$').Count -ne 5 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX peek live down=hidden repeat=consumed other=free release=draw focus-loss=draw').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX settings frame open=True waiting=False commands=0 floats=0 changed=0').Count -ne 4 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX settings live missing slider refused frame=clear rows=clear').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX settings frame open=False waiting=False commands=0 floats=0 changed=0').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX capture live peek=F12 clear=backspace conflict=cancel-enter-keypad held=Shift mouse=Ctrl+Mouse4 release=clean writes=0').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX capture control escapeWaiting=True f12Waiting=True unchanged=True').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX settings live search=palette edit=cancelled copy=cut-paste owner=rebound duplicate=refused').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX settings released window and snap source').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX settings control menu=live').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX gear options=True vertices=[1-9]\d* hit=live hover=cleared open=press resumes=1 stale=quiet$').Count -ne 2 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX gear options=False vertices=[1-9]\d* hit=live hover=cleared open=press resumes=0 stale=quiet$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX gear interrupted right=held withdrawal=cleared').Count -ne 3 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX gear detached window=gone callback=quiet bounds=cleared').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX field live keys=10 clipboard=scoped AltGr=declined private=isolated unbound=clean duplicate=refused').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'NUI DebugSelector resman=1 dm=1 editor=1 revoked=2 shared=1 changeOwner=1 sound=1 seek=1 stale=0 reopen=1 retired=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX field control select=False left=False backspace=False unchanged=True').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX editor live drag=quads copy=reverse paste=checked cut=localized word=rust transfer=clean stale=refused disabled=plain release=clean').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX editor language entries=256 display=verified invalid=refused released=True').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX editor control .* visible=True select=False anchor=-1 byte=128 original=128 installed=8364$').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX area turns verified across midnight with legacy color inputs disconnected').Count -ne 1 -or
        @(Select-String -LiteralPath $sessionLog -SimpleMatch 'CX lamp slots radius=0 refused=0 missed=1').Count -ne 3 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX lamp slot 54 phase=[12356] range=10$').Count -ne 15 -or
        @(Select-String -LiteralPath $sessionLog -Pattern '^CX preview radius phase=[123] range=50$').Count -ne 9) {
        throw 'Missing native lamp and preview light controller checks.'
    }
    foreach ($control in 'CX model skin resource=pme0_robe005 skins=1 slot=1 refused=0',
                         'CX model skin resource=plc_x0_jar skins=0 slot=0 refused=0') {
        if (@(Select-String -LiteralPath $sessionLog -SimpleMatch $control).Count -ne 1) {
            throw "Missing CX factory result $control"
        }
    }
    # DbCamera.ClipToScreen clips the 3D pass to this 640x360 window.
    # Both catalog uploads use the full 256x400 crop on that same texture.
    $portrait = (Select-String -LiteralPath $sessionLog -Pattern 'Stand-in texture (\d+) matched all 102400').Matches[0].Groups[1].Value
    $targets = @(Select-String -LiteralPath $sessionLog -Pattern "GuiPassVk: model view target (\d+x\d+) on texture $($portrait): a Vulkan image of its own" |
        ForEach-Object { $_.Matches[0].Groups[1].Value })
    if (($targets -join ',') -ne '256x400,256x360,256x400' -or
        @(Select-String -LiteralPath $sessionLog -Pattern 'GuiPassVk: model view target 256x384 on texture \d+: a Vulkan image of its own').Count -ne 1) {
        throw "Unexpected native window artwork allocations for texture $portrait ($targets)."
    }
    if (Select-String -LiteralPath $sessionLog -Pattern 'GuiPassVk: the stand-in for model view texture .*REFUSED' -Quiet) {
        throw 'The native GUI rejected a model view upload.'
    }
}

if ($CheckMissingWaterNoise) {
    $missingLog = Join-Path $fixture 'water-missing.txt'
    $beforeSolver = $env:NWNANALOG_NUI_SOLVE_PROFILE
    $beforeNoise = $env:NWNANALOG_CHECK_MISSING_NOISE
    try {
        $env:NWNANALOG_CHECK_MISSING_NOISE = '1'
        if ($CheckNuiChild) { $env:NWNANALOG_NUI_SOLVE_PROFILE = '1' }
        & $godot --headless --path $project --no-header --quit-after 150 --script res://tools/alloy/texture_locations_check.gd -- $game session 2>&1 |
            Out-File -FilePath $missingLog -Encoding utf8
        if ($LASTEXITCODE -or (Select-String -LiteralPath $missingLog -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet) -or
            @(Select-String -LiteralPath $missingLog -SimpleMatch 'enabled=True masked=True draws=0 ').Count -ne 4 -or
            @(Select-String -LiteralPath $missingLog -SimpleMatch 'CX shiny unbound steps=4 retired=true').Count -ne 2 -or
            !(Select-String -LiteralPath $missingLog -SimpleMatch 'CX native catalog release verified.' -Quiet)) {
            throw "Expected CX to skip stock water without solid_noise. See $missingLog"
        }
        Select-String -LiteralPath $missingLog -Pattern '^CX shiny ' | ForEach-Object { $_.Line }
    } finally {
        $env:NWNANALOG_CHECK_MISSING_NOISE = $beforeNoise
        $env:NWNANALOG_NUI_SOLVE_PROFILE = $beforeSolver
    }
}
