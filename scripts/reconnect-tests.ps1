param()
$ErrorActionPreference='Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
$probeCompiler="$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $probeCompiler /nologo /target:exe /platform:x64 /warnaserror /define:PROBE_TEST /codepage:65001 /out:dist\ReconnectHarness.exe /reference:System.dll /reference:System.Core.dll /reference:System.Web.Extensions.dll shared\BuildInfo.cs shared\CommandCatalog.cs shared\ToolkitCatalog.cs shared\DiscoveryCatalog.cs shared\JsonLines.cs shared\ToolCatalog.cs bridge\PipeHub.cs bridge\ControlHub.cs mcp\McpServer.cs mcp\BridgeConnection.cs tests\ReconnectHarness.cs @dist\library-gui.rsp
if($LASTEXITCODE -ne 0){throw 'Reconnect harness compilation failed'}
Copy-Item bridge/App.config dist/ReconnectHarness.exe.config -Force
& .\dist\ReconnectHarness.exe
if($LASTEXITCODE -ne 0){throw 'Reconnect tests failed'}
