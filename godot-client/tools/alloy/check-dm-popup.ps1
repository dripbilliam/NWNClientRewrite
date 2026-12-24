# Exercise the installed Creator text controls against a disposable one-player
# DensePerf instance. No placement clicks, saves or public listing.
param([ValidatePattern('^alloy-join-functional-gui39notice-dm-[a-z0-9]{1,24}$')]
      [string]$Run = ('alloy-join-functional-gui39notice-dm-' + [guid]::NewGuid().ToString('N').Substring(0,10)),
      [ValidateSet('Skip','On','Off')][string]$Streaming = 'Skip',
      [switch]$Pointer,
      [switch]$Transfer,
      [switch]$Recovery,
      [switch]$StagedTerrain,
      [switch]$Display)
if ($Recovery -and !$Transfer) { throw '-Recovery requires -Transfer.' }
$ErrorActionPreference = 'Stop'
$client = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$root = Split-Path $client -Parent
$homePath = Join-Path $root "runtime-logs/dm-creator-trials/$Run"
$profilePath = Join-Path $root ".cache/alloy-host/trial-profiles/$Run"
$modulePath = Join-Path $homePath 'modules/DensePerf.mod'
$exe = (Resolve-Path (Join-Path $root '../FullDecomp/NwnRootInstall/bin/win32/nwserver.exe')).Path
if ($Run -cnotmatch '^alloy-join-functional-gui39notice-dm-[a-z0-9]{1,24}$' -or
    (Test-Path -LiteralPath $homePath) -or (Test-Path -LiteralPath $profilePath) -or
    (Get-ChildItem -LiteralPath (Join-Path $client 'reports') -Filter "$Run.*")){throw 'Choose a fresh trial name.'}
if ((Get-NetUDPEndpoint -LocalPort 5135 -ErrorAction SilentlyContinue) -or
    (Get-Process -Name nwmain,Godot* -ErrorAction SilentlyContinue)){throw 'Expected an idle private trial endpoint and client.'}
if ((Get-FileHash -LiteralPath $exe).Hash -ne '98951511AE7D06A251355F12D4F3E4B96269A2414FA3058E641AFD70098690F6'){throw 'Unexpected local server build.'}
$sourceModule = Join-Path $root 'runtime-logs/dense-performance-server/modules/DensePerf.mod'
if ($StagedTerrain) {
    # Prepare with node scripts/create-dense-server-fixture.mjs --stage.
    # Require the same objects, scripts and route, plus matching MDL and WOK edges.
    Push-Location -LiteralPath $root
    try {
        $terrain = node scripts/verify-dense-terrain.mjs
        if ($LASTEXITCODE) { throw 'Staged DensePerf terrain verification failed.' }
        $terrain = ($terrain -join "`n") | ConvertFrom-Json
    } finally { Pop-Location }
    $sourceModule = Join-Path $root '.cache/alloy-host/denseperf/modules/DensePerf.mod'
}
$null = New-Item -ItemType Directory -Path (Split-Path $modulePath),$profilePath
Copy-Item -LiteralPath $sourceModule -Destination $modulePath
if ($StagedTerrain) {
    if ((Get-FileHash -LiteralPath $modulePath).Hash -ne $terrain.staged) {
        throw 'Trial copy differs from the verified terrain.'
    }
    $terrain | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $profilePath 'terrain-proof.json')
}
@"
[server.identity]
name = "Private DM Creator Trial"
public = false
[server.net]
accept-relayed-connections = false
[server.login.player-dm]
enabled = true
"@ | Set-Content -LiteralPath (Join-Path $homePath 'settings.tml') -Encoding utf8
$previous = @{}
foreach ($key in 'NWN_DO_NOT_NAT_PUNCH','NWNANALOG_ALLOY_HUD_CHECK','NWNANALOG_ALLOY_FUNCTIONAL_CHECK',
                  'NWNANALOG_ALLOY_DISPLAY_CHECK','NWNANALOG_ALLOY_DM_CHECK','NWNANALOG_ALLOY_DM_TRIAL','NWNANALOG_STREAM_TRIAL','NWNANALOG_MOUSE_TRIAL','NWNANALOG_TRANSFER_TRIAL','NWNANALOG_TRANSFER_RECOVERY') {
    $previous[$key] = [Environment]::GetEnvironmentVariable($key,'Process')
}
$owned = $null
$repository = $null
try {
    $env:NWNANALOG_ALLOY_DISPLAY_CHECK = if ($Display) { '1' } else { '0' }
    $env:NWNANALOG_MOUSE_TRIAL = if ($Pointer) { '1' } else { '0' }
    $env:NWNANALOG_STREAM_TRIAL = $Streaming.ToLowerInvariant()
    # The live display assertions compare the physical viewport with the
    # internal scene. Request 1:1 in this disposable profile only.
    $settings = @('post.scale=1')
    if ($Streaming -eq 'Off') { $settings += 'ui.streaming=0' }
    [IO.File]::WriteAllLines((Join-Path $profilePath 'cx.cfg'), [string[]]$settings, [Text.UTF8Encoding]::new($false))
    $env:NWNANALOG_TRANSFER_RECOVERY = if ($Recovery) { '1' } else { '0' }
    $env:NWNANALOG_TRANSFER_TRIAL = if ($Transfer) { '1' } else { '0' }
    if ($Transfer) {
        # Keep the repository alive through both admissions. Closing our private
        # pipe also stops the helper when the server or client fails to start.
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = (Get-Command node.exe -CommandType Application | Select-Object -First 1).Source
        $start.WorkingDirectory = $profilePath
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
        $start.ArgumentList.Add((Join-Path $PSScriptRoot 'transfer-fixture.mjs'))
        $start.Environment.Clear()
        $start.Environment['SystemRoot'] = $env:SystemRoot
        $start.Environment['TEMP'] = $profilePath
        $start.Environment['TMP'] = $profilePath
        $start.Environment['NWNANALOG_TRANSFER_TRIAL'] = '1'
        $start.Environment['NWNANALOG_TRANSFER_RECOVERY'] = $env:NWNANALOG_TRANSFER_RECOVERY
        $repository = [Diagnostics.Process]::Start($start)
        $ready = $repository.StandardOutput.ReadLineAsync()
        if (!$ready.Wait(15000) -or $ready.Result -cne 'ready' -or $repository.HasExited) {
            throw 'Private transfer repository did not start.'
        }
        $transferInfo = Get-Content -LiteralPath (Join-Path $profilePath 'transfer.json') -Raw | ConvertFrom-Json
        if ($transferInfo.url -cnotmatch '^http://127\.0\.0\.1:[0-9]{1,5}/$' -or
            $transferInfo.hash -cne 'f0d2810094a755f78d8032139b82c0c63eb71890' -or
            $transferInfo.entries -ne 13 -or $transferInfo.cacheDirectory -ne (Join-Path $profilePath 'server-content')) {
            throw 'Unexpected private transfer descriptor.'
        }
    }
    $env:NWN_DO_NOT_NAT_PUNCH = '1'
    $temporary = [guid]::NewGuid().ToString('N').Substring(0,24)
    $arguments = @('-userdirectory', ('"'+$homePath+'"'), '-port', '5135', '-publicserver', '0',
        '-servername', '"Private DM Creator Trial"', '-maxclients', '1', '-dmpassword', $temporary,
        '-servervault', '0', '-autosaveinterval', '0', '-module', 'DensePerf')
    if ($Transfer) {
        $arguments += @('-nwsyncurl', $transferInfo.url, '-nwsynchash', $transferInfo.hash, '-reloadwhenempty', '0')
    }
    $owned = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ArgumentList $arguments -WindowStyle Hidden -PassThru
    $ticks = $owned.StartTime.ToUniversalTime().Ticks
    @{processId=$owned.Id;startedUtcTicks=[string]$ticks;stagedTerrain=$StagedTerrain.IsPresent} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $homePath 'launch.json') -Encoding utf8
    $deadline = [DateTime]::UtcNow.AddSeconds(60)
    $logPath = Join-Path $homePath 'logs/nwengineLog.txt'
    do {
        if ($owned.HasExited -or [DateTime]::UtcNow -ge $deadline){throw 'Private DM trial startup failed.'}
        Start-Sleep -Milliseconds 250
    } until ((Test-Path -LiteralPath $logPath) -and (Select-String -LiteralPath $logPath -SimpleMatch 'Loading Module: DensePerf' -Quiet) -and
        (Get-NetUDPEndpoint -OwningProcess $owned.Id -LocalPort 5135 -ErrorAction SilentlyContinue))
    $env:NWNANALOG_ALLOY_DM_TRIAL = $temporary
    $env:NWNANALOG_ALLOY_DM_CHECK = '1'
    $env:NWNANALOG_ALLOY_HUD_CHECK = '1'
    $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK = '1'
    & (Join-Path $client 'join-native.ps1') -AlloyRenderer -AlloyLiveCheck -LocalOnly -Server 127.0.0.1:5135 -ShadowLights 4 -DetailedProfiling off -Run $Run
    if ($LASTEXITCODE){throw "DM popup client failed for $Run."}
    $hostReport = Get-Content -LiteralPath (Join-Path $client "reports/$Run.json") -Raw | ConvertFrom-Json -Depth 100
    $live = Get-Content -LiteralPath (Join-Path $client "reports/$Run.native.alloy.json") -Raw | ConvertFrom-Json -Depth 100
    if ($Transfer) {
        if ($Recovery) {
            $replies = $hostReport.connectCancellations
            $requests = $live.transferRecovery
            if ($replies.Count -ne 2 -or $requests.Count -ne 2 -or
                ($requests.method -join ',') -ne 'button,escape' -or ($requests.kind -join ',') -ne 'manifest,failed') {
                throw 'Missing independent transfer cancellations.'
            }
            for ($i=0; $i -lt 2; $i++) {
                $reply = $replies[$i]
                if (!$reply.peerReleased -or !$reply.cleared -or $reply.connection -ne $requests[$i].connection -or
                    $reply.returned -ne $reply.connection + 1) { throw 'Cancelled resource owner survived.' }
            }
        }
        if ($live.visits.Count -ne 2 -or $live.visits[1].connection -le $live.visits[0].connection -or $repository.HasExited) {
            throw 'Expected two private transfer visits.'
        }
        $repository.StandardInput.WriteLine('verify')
        $repository.StandardInput.Close()
        if (!$repository.WaitForExit(15000) -or $repository.ExitCode -ne 0 -or
            !(Test-Path -LiteralPath (Join-Path $profilePath 'transfer-proof.json') -PathType Leaf)) {
            throw 'Expected a complete private transfer without duplicate downloads.'
        }
        if ($Recovery) {
            $transferProof = Get-Content -LiteralPath (Join-Path $profilePath 'transfer-proof.json') -Raw | ConvertFrom-Json
            if ($transferProof.abortedManifests -ne 1 -or $transferProof.rejectedData -ne 1 -or
                $transferProof.manifests -ne 1 -or $transferProof.downloads -ne 13 -or
                $transferProof.cached -ne 13 -or $transferProof.repeated -ne 0) {
                throw 'Expected one aborted manifest, one rejected file and complete recovery.'
            }
        }
    }
    if ($Pointer) {
        $areas = @($live.visits[0],$live.visits[0].travel,$live.visits[1])
        foreach ($scope in (@($live.menuPointer) + $areas)) {
            $mouse = $scope.mouseViews
            if ($mouse.Count -ne 4 -or !$mouse[3].released -or
                ($mouse[0..2].icon -join ',') -ne 'gui_mp_defaultu,gui_mp_pickupd,gui_mp_defaultd' -or
                ($mouse[0..2].clip -join ',') -ne 'default,center,default' -or
                ($mouse[0..2] | Where-Object {$_.issued -ne 1 -or $_.scene -ne $mouse[0].scene -or $_.image -ne $mouse[0].image}) -or
                !$scope.hardwareMouse.badRejected -or $scope.hardwareMouse.decoded -lt 1 -or
                $scope.hardwareMouse.width -ne 32 -or $scope.hardwareMouse.height -ne 32) {throw 'Missing CX cursor proof.'}
        }
        if ($live.menuPointer.mouseViews[0].owner -le 0 -or
            ($areas | Where-Object { $_.mouseViews[0].owner -ne -1 - $_.epoch }) -or $live.final.pointer) {
            throw 'Missing pointer catalog separation or retirement.'
        }
    }
    if ($Streaming -ne 'Skip') {
        $proof = $live.visits[0].streamingResult
        if (!$proof.admitted -or $proof.enabled -ne ($Streaming -eq 'On') -or $proof.requested -lt 128 -or
            $proof.resident -ne $proof.requested -or $proof.held -ne 0 -or $proof.textures -lt 1 -or
            ($proof.busyVertices -gt 0) -ne $proof.enabled -or ($proof.completeVertices -gt 0) -ne $proof.enabled -or
            $proof.cleared -ne $proof.enabled) {throw 'Incomplete CX resident texture or streaming bar evidence.'}
    }
    if ($Display) {
        $prompt = $live.visits[0].dmPrompt.restore
        if (!$prompt.restored -or !$prompt.inputReleased -or $prompt.hiddenExamines -ne 0 -or $prompt.hidden -ne 6 -or !$prompt.edit) {
            throw 'Missing CX name selection across minimize.'
        }
        $note = $live.visits[0].map.note
        if (!$note.success -or !$note.retired -or $note.commands -ne 0 -or $note.restore.hidden -ne 6 -or
            $note.restore.hiddenExamines -ne 0 -or !$note.restore.inputReleased -or !$note.restore.restored -or $note.restore.edit -ne $note.edit) {
            throw 'Missing map note selection or cleanup evidence across minimize.'
        }
        $changes = $live.visits[0].windowChanges
        $focus = $live.visits[0].windowFocus
        if (!$focus.inputReleased -or !$focus.window -or !$focus.chat -or !$focus.restored -or
            ($changes.stage -join ',') -ne 'move,maximize,fullscreen,minimize,restore' -or
            $changes[3].visible -or $changes[3].presents -ne 0 -or $changes[3].stable -lt 6 -or
            ($changes[0,1,2,4] | Where-Object {!$_.visible -or !$_.aligned -or $_.partyScene -le 0 -or
                $_.faults -or $_.shadows -ne 4 -or $_.stable -lt 24})) {
            throw 'Missing party panel or presentation evidence across window transitions.'
        }
    }
    $trial = $live.visits[0].dmPrompt
    if (!$trial.notice.success -or $trial.notice.label -or $trial.notice.rejected -ne 1 -or
        $trial.notice.delivered -lt 1 -or $trial.notice.lines -lt 1){throw 'Missing local CX notice evidence.'}
    $chooser = $trial.chooser
    if ($chooser.areaRequests -ne 2 -or !$chooser.success -or !$chooser.closed -or !$chooser.retired -or !$chooser.staleRejected -or !$chooser.highlight -or
        !$chooser.creatorUnchanged -or $chooser.lines -lt 1 -or $chooser.row -lt 0 -or $chooser.row -ge $chooser.lines -or
        $chooser.vertices -le 0 -or $chooser.recipe -lt 0 -or $chooser.titleRef -ne 6580 -or $chooser.view -le 0 -or
        $chooser.creatorView -eq $chooser.view -or $chooser.reopenedView -le $chooser.view){
        throw 'Missing native DM Chooser selection, simultaneous views or retirement.'
    }
    $tree = $trial.creator
    $resize = $tree.resize
    if (!$resize.success -or !$resize.staleRejected -or $resize.recipe -lt 0 -or $resize.smallerHeight -ge $resize.height -or
        $resize.smallerViewportHeight -ge $resize.viewportHeight -or $resize.restoredHeight -ne $resize.height -or
        $resize.restoredViewportHeight -ne $resize.viewportHeight){throw 'Missing native Creator resize evidence.'}
    if (!$tree.success -or !$tree.collapsed -or !$tree.retired -or !$tree.staleRejected -or
        $tree.clicks -ne 5 -or $tree.retained -ne 4 -or $tree.expandedRows -le $tree.roots -or
        $tree.vertices -le 0 -or $tree.recipe -lt 0 -or ($tree.scrollable -and ($tree.scrollTop -le 0 -or $tree.restoredTop -ne 0)) -or
        ($trial.edits | Where-Object {!$_.highlight -or $_.creatorView -le 0 -or $_.row -lt 0})){
        throw 'Missing native Creator tree, selection or lifetime evidence.'
    }
    if (!$hostReport.success -or !$live.success -or !$hostReport.sourceUnchanged -or $hostReport.publicConnections -or
        $trial.placements -ne 0 -or $trial.edits.Count -ne 5 -or ($trial.edits.objectType -join ',') -ne '12,15,12,15,12' -or
        ($trial.edits.armed -join ',') -ne 'False,False,True,True,False' -or !$trial.edits[4].revoked -or
        ($trial.edits.view | Sort-Object -Unique).Count -ne 5 -or
        ($trial.edits | Where-Object {!$_.staleRejected -or $_.vertices -le 0 -or $_.recipe -lt 0})){throw 'Missing native DM popup evidence.'}
} finally {
    foreach ($key in $previous.Keys){[Environment]::SetEnvironmentVariable($key,$previous[$key],'Process')}
    try {
        if ($null -ne $repository) {
            try {
                if (!$repository.HasExited) {
                    try { $repository.StandardInput.Close() }
                    finally {
                        if (!$repository.WaitForExit(5000)) {
                            $repository.Kill()
                            if (!$repository.WaitForExit(5000)){throw 'Private transfer repository is still running.'}
                        }
                    }
                }
            } finally { $repository.Dispose() }
        }
    } finally {
        if ($null -ne $owned) {
            if (!$owned.HasExited) {
                if ($owned.Path -ne $exe -or $ticks -ne (Get-Process -Id $owned.Id).StartTime.ToUniversalTime().Ticks){throw 'Private server identity changed.'}
                $owned.Kill()
                if (!$owned.WaitForExit(10000)){throw 'Private server is still running.'}
            }
            $owned.Dispose()
        }
    }
}
Write-Output "Verified CX Creator editor and closed private trial for $Run."
