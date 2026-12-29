param([Parameter(Mandatory=$true)][string]$Godot,[switch]$StockOnly)
$ErrorActionPreference='Stop'
$exe=(Resolve-Path -LiteralPath $Godot).Path
$compiler=(Get-Command g++).Source
$project=(Get-Item -LiteralPath "$PSScriptRoot/..").FullName
$normalized=$project.ToLowerInvariant().Replace('\','/')
$sha=[Security.Cryptography.SHA256]::Create()
$id=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($normalized)))).Replace('-','').ToLowerInvariant().Substring(0,12)
$leaf="chaiqian-$id"
$folder=[IO.Path]::GetTempPath().TrimEnd('\','/')
if ((Split-Path $folder -Leaf) -ne $leaf) { $folder=Join-Path $folder "CodexTests/$leaf" }
if (!(Test-Path -LiteralPath $folder)) {New-Item -ItemType Directory -Path $folder|Out-Null}
$temp=Get-Item -LiteralPath $folder
for($d=$temp;$d;$d=$d.Parent){if($d.Attributes -band [IO.FileAttributes]::ReparsePoint){throw "Test path links outside project cache"}}
$objects=@()
$defines=@()
$previousTemp=$env:TEMP
$previousTmp=$env:TMP
try {
    $env:TEMP=$env:TMP=$temp.FullName
    if (!$StockOnly) {
        $sdk=Join-Path $folder sdk
        & python -B "$PSScriptRoot/solver/sources.py" $sdk
        if ($LASTEXITCODE) { throw 'Solver source verification failed' }
        $defines=@('-DCQ_EXTERNAL_SOLVERS')
        $b="$sdk/blast/include"
        $stress="$sdk/blast/source/shared/stress_solver"
        $flags=@('-std=c++20','-O2','-DNDEBUG','-Wno-deprecated-enum-enum-conversion','-Wno-ignored-attributes',
            "-I$b/globals","-I$b/shared/NvFoundation","-I$stress","-I$sdk/pbd","-I$sdk/eigen",
            '-include',"$PSScriptRoot/solver/abi.hpp")
        foreach ($name in 'stress','XPBD','MathFunctions','PositionBasedDynamics','graph') {
            $file=switch ($name) {
                'stress' {"$stress/stress.cpp"}
                'graph' {"$PSScriptRoot/solver/graph.cpp"}
                default {"$sdk/pbd/PositionBasedDynamics/$name.cpp"}
            }
            $obj=Join-Path $folder "$name.o"
            & $compiler @flags @defines -mavx -mfma -c $file -o $obj
            if ($LASTEXITCODE) { throw "Solver compilation failed $file" }
            $objects+=$obj
        }
    }
    $engine=Start-Process -WindowStyle Hidden -FilePath $exe -ArgumentList '--headless --dump-gdextension-interface --quit' -WorkingDirectory $temp.FullName -PassThru -Wait
    if ($engine.ExitCode -ne 0) { throw "Godot API generation failed" }
    $header=Join-Path $temp.FullName gdextension_interface.h
    if (-not (Test-Path -LiteralPath $header)) { throw "No API header" }
    $target=Join-Path $PSScriptRoot '../godot/native/office.windows.x86_64.dll'
    $product=Join-Path $folder 'office.windows.x86_64.dll'
    & $compiler -std=c++20 -Wall -O3 -DNDEBUG @defines -static -shared -s "-I$($temp.FullName)" "$PSScriptRoot/extension.cpp" @objects -o $product
    if ($LASTEXITCODE -ne 0) { throw "Native compilation failed" }
    Copy-Item -LiteralPath $product -Destination $target
} finally {
    $env:TEMP=$previousTemp
    $env:TMP=$previousTmp
}
