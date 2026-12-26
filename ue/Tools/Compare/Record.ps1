[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Output,
    [switch]$Tower,
    [switch]$Systems,
    [string]$Web=(Join-Path $PSScriptRoot '../../../three/MechaMayhem.html'),
    [string]$Chrome='C:/Program Files/Google/Chrome/Application/chrome.exe'
)
$ErrorActionPreference='Stop'
$project=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$game=& (Join-Path $PSScriptRoot '../CantonWindows.ps1')
if(!(Test-Path (Join-Path $game 'MechaMayhem/Binaries/Win64/MechaMayhem.exe'))){throw 'Build the Windows package first.'}
if(Test-Path -LiteralPath $Output){throw 'Select a new capture folder. Existing takes are kept.'}
function Invoke-CompareStep {
    param([string]$Program,[string[]]$Parameters)
    & $Program @Parameters
    if($LASTEXITCODE){throw "$Program exited with $LASTEXITCODE"}
}
$prior=@{}
foreach($key in 'CANTON_PROJECT','CANTON_WINDOWS','THREE_BUILD','CHROME_PATH'){$prior[$key]=[Environment]::GetEnvironmentVariable($key)}
Push-Location
try {
    $env:CANTON_PROJECT=$project
    $env:CANTON_WINDOWS=$game
    $env:THREE_BUILD=(Resolve-Path -LiteralPath $Web).Path
    $env:CHROME_PATH=(Resolve-Path -LiteralPath $Chrome).Path
    Invoke-CompareStep python @('-B','-X','utf8',(Join-Path $project 'Tools/Pearl/Arena.py'),'--verify','--source',(Join-Path (Split-Path $Web) 'src/canton-arena.json'))
    Invoke-CompareStep python @('-B','-X','utf8',(Join-Path $project 'Tools/Pearl/ApronKeep.py'),'--verify')
    Invoke-CompareStep python @('-B','-X','utf8',(Join-Path $project 'Tools/Finish/ServiceShared.py'),'--verify','--web',(Join-Path (Split-Path $Web) 'src'))
    Invoke-CompareStep python @('-B','-c','import cv2, win32gui, win32process, numpy')
    Invoke-CompareStep python @('-B','-X','utf8',(Join-Path $project 'Tools/Pearl/ChartTerrain.py'),'--verify','--web',(Split-Path $Web))
    Invoke-CompareStep python @('-B','-X','utf8',(Join-Path $project 'Tools/Pearl/Chart.py'),'--verify','--map',(Join-Path (Split-Path $Web) 'gz-lab/pearl-map.json'))
    Invoke-CompareStep python @('-B','-X','utf8',(Join-Path $project 'Tools/Pearl/Roofs.py'),'--verify','--map',(Join-Path (Split-Path $Web) 'gz-lab/pearl-roofs.json'))
    Invoke-CompareStep python @('-B','-X','utf8',(Join-Path $project 'Tools/Pearl/BlockFaces.py'),'--verify','--map',(Join-Path (Split-Path $Web) 'gz-lab/pearl-roofs.json'))
    Get-Command ffmpeg,ffprobe | Out-Null
    $dir=New-Item -ItemType Directory -Path $Output
    foreach($item in 'Web','UE','Review','check-player.cjs','timeline.py','check_fall.py','check_steel.py','check_blocks.py','render_compare.py','inspect_frames.py','frames.py','street_frames.py','systems.py'){
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $item) -Destination $dir.FullName -Recurse
    }
    Set-Location -LiteralPath (Join-Path $dir.FullName 'Web')
    Invoke-CompareStep node @('-e',"require('playwright')")
    $route=if($Tower){'Pearl'}else{'Street'}
    $webRoute=$route.ToLowerInvariant()
    Invoke-CompareStep node @('flight.cjs','beamFull','drill','strike',$webRoute)
    foreach($name in 'beamFull','drill','strike',$webRoute){
        Invoke-CompareStep node @('encode.cjs',$name,$name)
    }
    Set-Location -LiteralPath $dir.FullName
    Invoke-CompareStep python @('-B','-X','utf8','UE/take.py','Run','Controls','Canton','Tunnel',$route)
    if(!$Tower){
        Invoke-CompareStep python @('-B','-X','utf8','timeline.py','Run','--street','web','ue','compare','fracture')
        Invoke-CompareStep node @('check-player.cjs','--street')
        Invoke-CompareStep python @('-B','-X','utf8','street_frames.py')
    }else{
    Invoke-CompareStep python @('-B','-X','utf8','inspect_frames.py','UE/Run/Pearl.mkv')
    Invoke-CompareStep python @('-B','-X','utf8','timeline.py','Run','web','ue','compare','fracture','tower')
    Invoke-CompareStep node @('check-player.cjs')
    Invoke-CompareStep python @('-B','-X','utf8','frames.py')
    }
    if($Systems){
        Invoke-CompareStep python @('-B','-X','utf8','UE/take.py','--gameplay','More','Armory','Salvo','CaveIn','Rim','Magma')
        Invoke-CompareStep python @('-B','-X','utf8','systems.py','More')
    }
    Write-Output (Join-Path $dir.FullName 'Review/index.html')
} finally {
    Pop-Location
    foreach($key in $prior.Keys){[Environment]::SetEnvironmentVariable($key,$prior[$key])}
}
