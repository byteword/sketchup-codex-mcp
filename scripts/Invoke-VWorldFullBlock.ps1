param(
    [Parameter(Mandatory=$true)][string]$Probe,
    [Parameter(Mandatory=$true)][string]$Output,
    [ValidateSet('Collect','Plan','Measure','Apply','Verify')][string]$Stage='Plan',
    [string]$Python='',
    [int]$Port=8775
)
$ErrorActionPreference='Stop'
$probeRepo=Split-Path $PSScriptRoot -Parent
$probeExe=(Resolve-Path -LiteralPath $Probe).Path
$probeRoot=Split-Path $probeExe -Parent
$probeOutput=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output)
if(!$Python){$Python=Join-Path $probeRepo 'dist/python-3.13.9/python.exe';if(!(Test-Path -LiteralPath $Python)){$Python=(Get-Command python -ErrorAction Stop).Source}}
$probeArgs=@('--probe',$probeRoot,'--output',$probeOutput)
switch($Stage){
    'Collect' {
        $probeRuntime=Join-Path $probeRepo 'dist/vworld-full-runtime'
        [void](New-Item -ItemType Directory -Path $probeRuntime -Force)
        Copy-Item -LiteralPath $probeExe -Destination (Join-Path $probeRuntime 'SketchUpPipeProbe.exe') -Force
        Copy-Item -LiteralPath (Join-Path $probeRepo 'bridge/App.config') -Destination (Join-Path $probeRuntime 'VWorldQuery.exe.config') -Force
        $probeHelper=Join-Path $probeRuntime 'VWorldQuery.exe'
        $probeCompiler="$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
        & $probeCompiler /nologo /codepage:65001 ("/out:"+$probeHelper) ("/reference:"+(Join-Path $probeRuntime 'SketchUpPipeProbe.exe')) /reference:System.Web.Extensions.dll /reference:System.Web.dll (Join-Path $PSScriptRoot 'VWorldQuery.cs')
        if($LASTEXITCODE -ne 0){throw 'Query helper compilation failed'}
        $probeScript='vworld_full_block.py';$probeArgs+=@('--helper',$probeHelper)
    }
    'Plan' {$probeScript='vworld_full_apply.py'}
    'Apply' {$probeScript='vworld_full_apply.py';$probeArgs+='--apply'}
    'Measure' {$probeScript='serve_vworld_relative.py';$probeArgs=@('--output',$probeOutput,'--port',$Port)}
    'Verify' {$probeScript='vworld_full_verify.py'}
}
& $Python (Join-Path $PSScriptRoot $probeScript) @probeArgs
if($LASTEXITCODE -ne 0){throw 'VWorld workflow stopped. Inspect saved command/job receipts before continuing; never blindly replay Apply.'}
