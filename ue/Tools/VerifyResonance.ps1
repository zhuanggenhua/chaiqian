# Verify complete coverage against the source manifest, including a real map restart.
param([switch]$Run,[string]$Logs)
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
if(!$Logs){$Logs=Join-Path $project 'Saved/AudioTrials'}
if($Run){[void][System.IO.Directory]::CreateDirectory($Logs)}
$directory=(Resolve-Path -LiteralPath $Logs).Path
$routes=@('Avenue','Pearl','Tunnel','Service','Controls','Armory','Salvo','Damage','Shield','Kit','Magma','Rim','Contact')
& "$PSScriptRoot/VerifyCanton.ps1" -Run:$Run -TrialAudio -Routes $routes -Logs $directory
# Canton reloads the map, so check audio device activity across rematch separately.
& "$PSScriptRoot/VerifyCanton.ps1" -Run:$Run -Audio -Routes Canton -Logs $directory
$bank=Get-Content -LiteralPath "$project/SourceArt/Finish/Resonance/manifest.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$coverage=[ordered]@{}
foreach($cue in $bank.sounds){$coverage.Add($cue.id,@())}
foreach($route in $routes+@('Canton')){
    $data=Get-Content -LiteralPath "$directory/Refit$route.log" -Raw -Encoding UTF8
    foreach($match in [regex]::Matches($data,'Resonance play=(\w+) .*?active=1 t=')){
        $key=$match.Groups[1].Value
        if(!$coverage.Contains($key)){throw "Unknown sound in $route, $key"}
        if($route -notin $coverage[$key]){$coverage[$key]+=$route}
    }
}
$missing=@($coverage.Keys | Where-Object {!$coverage[$_].Count})
if(!$coverage.Count -or $missing.Count){throw "Missing active playback for $($missing -join ', ')"}
if($Run){$coverage | ConvertTo-Json | Set-Content -LiteralPath "$directory/event-coverage.json" -Encoding UTF8}
Write-Output "PASS active sound coverage $($coverage.Count)/$($bank.sounds.Count)"
