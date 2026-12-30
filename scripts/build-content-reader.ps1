param([string]$OutputDirectory,[switch]$IfNeeded,[switch]$AlloyStore,[string]$SourceRoot)
$ErrorActionPreference='Stop'
$contentWorkspace=Split-Path $PSScriptRoot -Parent
if($AlloyStore -and [string]::IsNullOrWhiteSpace($OutputDirectory)){throw 'Specify an isolated -OutputDirectory for -AlloyStore.'}
$contentLibraryRoot=if($SourceRoot){(Resolve-Path -LiteralPath $SourceRoot).Path}else{$contentWorkspace}
$contentVsWhere=Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$contentVs=@(& $contentVsWhere -all -prerelease -products '*' -property installationPath) | Where-Object {Test-Path -LiteralPath (Join-Path $_ 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt')} | Select-Object -First 1
if(-not $contentVs){throw 'MSVC compiler is unavailable'}
$contentToolsVersion=(Get-Content -LiteralPath (Join-Path $contentVs 'VC/Auxiliary/Build/Microsoft.VCToolsVersion.default.txt') -Raw).Trim()
$contentTools=Join-Path $contentVs ('VC/Tools/MSVC/'+$contentToolsVersion)
$contentCompiler=Join-Path $contentTools 'bin/Hostx64/x64/cl.exe'
$contentSdkRoot=Join-Path ${env:ProgramFiles(x86)} 'Windows Kits/10'
$contentSdk=Get-ChildItem -LiteralPath (Join-Path $contentSdkRoot 'Include') -Directory | Sort-Object Name -Descending | Where-Object {Test-Path -LiteralPath (Join-Path $_.FullName 'um/Windows.h')} | Select-Object -First 1
if(-not $contentSdk){throw 'Windows SDK is unavailable'}
$env:INCLUDE=((Join-Path $contentTools 'include'),(Join-Path $contentSdk.FullName 'ucrt'),(Join-Path $contentSdk.FullName 'shared'),(Join-Path $contentSdk.FullName 'um')) -join ';'
$env:LIB=((Join-Path $contentTools 'lib/x64'),(Join-Path $contentSdkRoot ('Lib/'+$contentSdk.Name+'/ucrt/x64')),(Join-Path $contentSdkRoot ('Lib/'+$contentSdk.Name+'/um/x64'))) -join ';'
$contentOutput=if($OutputDirectory){[IO.Path]::GetFullPath($OutputDirectory)}else{Join-Path $contentWorkspace 'tooling/native/content-reader'}
New-Item -ItemType Directory -Path $contentOutput -Force | Out-Null
$contentSqlite=Join-Path $contentLibraryRoot 'references/nwnxee-unified/NWNXLib/External/sqlite3'
$contentZstd=Join-Path $contentLibraryRoot 'references/neverwinter.nim/neverwinter/private/zstd/lib'
$contentSources=@('common/debug.c','common/entropy_common.c','common/error_private.c','common/fse_decompress.c','common/xxhash.c','common/zstd_common.c','decompress/huf_decompress.c','decompress/zstd_ddict.c','decompress/zstd_decompress.c','decompress/zstd_decompress_block.c') | ForEach-Object {Join-Path $contentZstd $_}
$contentReader=Join-Path $PSScriptRoot 'native/nwn_content_reader.c'
$contentLicense=Join-Path $PSScriptRoot 'native/zstd-LICENSE.txt'
$contentInputs=@($PSCommandPath,(Join-Path $contentSqlite 'sqlite3.c'),(Join-Path $contentSqlite 'include/sqlite3.h'))+@($contentSources)+@(Get-ChildItem -LiteralPath $contentZstd -Recurse -File -Filter '*.h' | ForEach-Object {$_.FullName})
if($AlloyStore){
 $contentInputs+=$contentLicense
 $contentExecutable=Join-Path $contentOutput 'nwnsync_store.dll'
 $contentManifest=Join-Path $contentOutput 'nwnsync_store.build-manifest.json'
 $contentLabel='Alloy NWSync store'
}else{
 $contentInputs+=$contentReader
 $contentExecutable=Join-Path $contentOutput 'nwn-content-reader.exe'
 $contentManifest=Join-Path $contentOutput 'build-manifest.json'
 $contentLabel='Read-only content reader'
}
$contentInputHashes=@($contentInputs | Sort-Object -Unique | ForEach-Object {
 $base=if($_ -in @($PSCommandPath,$contentReader,$contentLicense)){$contentWorkspace}else{$contentLibraryRoot}
 [ordered]@{path=$_.Substring($base.Length+1).Replace('\','/');sha256=(Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()}
})
if($IfNeeded -and (Test-Path -LiteralPath $contentManifest) -and (Test-Path -LiteralPath $contentExecutable)){
 $built=Get-Content -LiteralPath $contentManifest -Raw | ConvertFrom-Json
 $expected=@($contentInputHashes | ForEach-Object {"$($_.path)=$($_.sha256)"})
 $actual=@($built.inputs | ForEach-Object {"$($_.path)=$($_.sha256)"})
 if($built.compiler -eq $contentToolsVersion -and $expected.Count -eq $actual.Count -and !($expected | Where-Object {$_ -notin $actual}) -and
     (Get-FileHash -LiteralPath $contentExecutable).Hash.ToLowerInvariant() -eq $built.binarySha256){
  if($AlloyStore){Copy-Item -LiteralPath $contentLicense -Destination (Join-Path $contentOutput 'zstd-LICENSE.txt')}
  Write-Output "$contentLabel build current"
  return
 }
}
Push-Location $contentOutput
try{
 if($AlloyStore){
  # CX's worker threads each own a SQLite connection. Export only the
  # library entry points consumed by the original NwSyncReader.
  $exports=@(
   'sqlite3_open_v2','sqlite3_close_v2','sqlite3_prepare_v2','sqlite3_exec','sqlite3_busy_timeout',
   'sqlite3_bind_text','sqlite3_bind_int','sqlite3_step','sqlite3_reset','sqlite3_finalize',
   'sqlite3_column_text','sqlite3_column_blob','sqlite3_column_bytes','sqlite3_threadsafe','sqlite3_errmsg',
   'ZSTD_createDCtx','ZSTD_decompressDCtx'
  ) | ForEach-Object {"/EXPORT:$_"}
  & $contentCompiler /nologo /O2 /W3 /std:c11 /TC /LD /D_CRT_SECURE_NO_WARNINGS /DSQLITE_THREADSAFE=1 /DSQLITE_OMIT_LOAD_EXTENSION /DZSTD_DISABLE_ASM /DZSTD_LEGACY_SUPPORT=0 /I (Join-Path $contentSqlite 'include') /I $contentZstd (Join-Path $contentSqlite 'sqlite3.c') @contentSources /Fe:nwnsync_store.dll /link /INCREMENTAL:NO /NOIMPLIB /Brepro @exports
  if($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $contentExecutable -PathType Leaf)){throw 'Alloy NWSync store DLL build failed'}
 }else{
  & $contentCompiler /nologo /O2 /W3 /std:c11 /TC /D_CRT_SECURE_NO_WARNINGS /DSQLITE_THREADSAFE=0 /DSQLITE_OMIT_LOAD_EXTENSION /DZSTD_DISABLE_ASM /DZSTD_LEGACY_SUPPORT=0 /I (Join-Path $contentSqlite 'include') /I $contentZstd $contentReader (Join-Path $contentSqlite 'sqlite3.c') @contentSources /Fe:nwn-content-reader.exe /link /INCREMENTAL:NO
  if($LASTEXITCODE -ne 0){throw 'Content reader build failed'}
 }
}finally{Pop-Location}
Copy-Item -LiteralPath $contentLicense -Destination (Join-Path $contentOutput 'zstd-LICENSE.txt')
[ordered]@{compiler=$contentToolsVersion;sqliteSource='references/nwnxee-unified/NWNXLib/External/sqlite3';zstdVersion='1.4.8';inputs=$contentInputHashes;binarySha256=(Get-FileHash -LiteralPath $contentExecutable -Algorithm SHA256).Hash.ToLowerInvariant()} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $contentManifest -Encoding UTF8
Write-Output "$contentLabel build PASS"
