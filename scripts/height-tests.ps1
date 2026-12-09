param([switch]$SkipBuild)
$ErrorActionPreference='Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)
if(!$SkipBuild){& .\build.cmd;if($LASTEXITCODE -ne 0){throw 'Build failed'}}
$probeCompiler="$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $probeCompiler /nologo /target:exe /platform:x64 /warnaserror /codepage:65001 /out:dist\HeightWorkflowHarness.exe /reference:System.dll /reference:System.Core.dll /reference:System.Web.Extensions.dll shared\BuildInfo.cs shared\CommandCatalog.cs shared\ToolkitCatalog.cs shared\DiscoveryCatalog.cs shared\JsonLines.cs shared\ToolCatalog.cs bridge\PipeHub.cs tests\HeightWorkflowHarness.cs @dist\library-gui.rsp
if($LASTEXITCODE -ne 0){throw 'Height harness compilation failed'}
Copy-Item bridge/App.config dist/HeightWorkflowHarness.exe.config -Force
& .\dist\HeightWorkflowHarness.exe $PWD.Path
if($LASTEXITCODE -ne 0){throw 'Height workflow tests failed'}
