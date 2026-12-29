# The isolated Linux Policy54 lab has one Windows supervisor and a fresh
# loopback UDP relay for each login. Neither PID is the guest server PID.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Project,
      [Parameter(Mandatory)][ValidateSet('release','retain')][string]$Mode)
$ErrorActionPreference='Stop'
$common=git -C $Project rev-parse --path-format=absolute --git-common-dir
if($LASTEXITCODE -or !$common){throw 'Cannot locate the private Policy54 lab.'}
$lab=Join-Path (Split-Path -Parent $common) '.cache\cx-policy54'
$ready=Join-Path $lab 'ready55.json'
if($env:NWNANALOG_ALLOY_RELAY_READY -ne $ready){throw 'Expected the project Policy54 readiness receipt.'}
$module=if($Mode -ceq 'retain'){'CD0D9DE911D42B4F6FD8AB88F0142F1BDCA93E4A467DAC5ED4458A456C61B38D'}
        else{'44996CEB3FC3460D2BD30497E29FD54810A4EDCC386902C3936348EB32C8F483'}
$pins=@{
 'modules\DensePerf.mod'=$module
 'serve55.mjs'='236941FF6E394866F2B826F6BE388E4A6B75D9AB35AE111BD03EB3585C4BC6DC'
 'serve55.py'='098B16B707CB1B225BA15794FE89E98FFE6BDD69914B57EA736A26BE6A9C0976'
 'relay\windows-udp-relay.mjs'='51CFEAD6983A6D53BF91F7519D295EEE451E43E9656B83B829A91A4F5DB90669'
 'relay\guest-udp-relay.py'='5ECB9012EA9D1424F1AEB2ABFFD6F221F8C296C35E42C7EFEED4F2853BE4392D'
}
foreach($name in $pins.Keys){
 $file=Join-Path $lab $name
 if((Get-Item -LiteralPath $file).LinkType -or (Get-FileHash -LiteralPath $file).Hash -ne $pins[$name]){
  throw "Unexpected Policy54 input $name."
 }
}
$admission=Get-Content -LiteralPath $ready -Raw|ConvertFrom-Json
$owner=Get-Content -LiteralPath (Join-Path $lab 'serve55.lock') -Raw|ConvertFrom-Json
if($admission.admission -ne 1 -or $admission.endpoint -cne '127.0.0.1:5135' -or
   (($admission.serverPid,$admission.networkNamespaceInode,$admission.serverProcStartTimeTicks,$owner.pid) |
     Where-Object {[string]$_ -cnotmatch '^[1-9][0-9]*$'})){
 throw 'Invalid Policy54 owner or admission.'
}
$endpoints=@(Get-NetUDPEndpoint -LocalPort 5135)
if($endpoints.Count -ne 1 -or $endpoints[0].LocalAddress -ne '127.0.0.1'){throw 'Expected only the loopback Policy54 relay.'}
$node=(Get-Command node.exe -CommandType Application|Select-Object -First 1).Source
$nodes=Get-CimInstance Win32_Process -Filter "Name = 'node.exe'"
$parent=@($nodes|Where-Object {$_.ProcessId -eq $owner.pid -and $_.ExecutablePath -eq $node})
$relay=@($nodes|Where-Object {$_.ProcessId -eq $endpoints[0].OwningProcess -and $_.ParentProcessId -eq $owner.pid -and $_.ExecutablePath -eq $node})
$exe='^"?'+[regex]::Escape($node)+'"?\s+'
$supervisor=[regex]::Escape((Join-Path $lab 'serve55.mjs'))
$child=[regex]::Escape((Join-Path $lab 'relay\windows-udp-relay.mjs'))
$identity=$admission.serverPid,$admission.networkNamespaceInode,$admission.serverProcStartTimeTicks -join ' '
if($parent.Count -ne 1 -or $relay.Count -ne 1 -or $parent[0].CreationDate -gt $relay[0].CreationDate -or
   $parent[0].CommandLine -notmatch ($exe+'"?'+$supervisor+'"?$') -or
   $relay[0].CommandLine -notmatch ($exe+'"?'+$child+'"? '+$identity+' --hub-query$')){
 throw 'Policy54 supervisor, relay and live guest do not match.'
}
