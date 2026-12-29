# The private renderer trial can run in a nested Git worktree.
# The launcher and the fixture must validate the very same installed server.
param([Parameter(Mandatory)][string]$Root, [switch]$RendererTrial)
$install = Join-Path $Root '../FullDecomp/NwnRootInstall'
if ($RendererTrial -and $env:NWNANALOG_ALLOY_FUNCTIONAL_CHECK -ceq '1' -and $env:NWNANALOG_CATALOG_TEST_INSTALL) {
    $install = $env:NWNANALOG_CATALOG_TEST_INSTALL
    if (![IO.Path]::IsPathFullyQualified($install)) { throw 'Expected an absolute trial installation directory.' }
}
[IO.Path]::GetFullPath((Join-Path $install 'bin/win32/nwserver.exe'))
