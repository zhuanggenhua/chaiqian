param([switch]$Run,[switch]$Stills,[string]$Logs,[string[]]$Routes,[switch]$Audio,[switch]$TrialAudio)
if($TrialAudio){$Audio=$true}
$ErrorActionPreference='Stop'
$project=Split-Path $PSScriptRoot -Parent
$bank=Get-Content -LiteralPath "$project/SourceArt/Finish/Resonance/manifest.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$waveCount=$bank.sounds.Count
$loopCount=@($bank.sounds | Where-Object loop).Count
if(!$waveCount -or !$loopCount){throw 'Invalid Resonance master bank'}
if(!$Logs){$Logs=Join-Path $project 'Saved'}
$windows=& (Join-Path $PSScriptRoot 'CantonWindows.ps1')
$game=Join-Path $windows 'MechaMayhem/Binaries/Win64/MechaMayhem.exe'
$containers=Get-ChildItem -LiteralPath (Join-Path $windows 'MechaMayhem/Content/Paks') -File | Where-Object Extension -In '.pak','.utoc','.ucas'
if(!($containers | Where-Object Extension -eq '.utoc')){throw 'Missing packaged IoStore content'}
$latest=@((Get-Item -LiteralPath $game)) + @($containers) | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
$cases=[ordered]@{
    Damage=@('intact','ankle','shared','single-support','immobile','disabled','separation','direct-leg','alive','defeat')
    Shield=@('plate-hit','plate-miss','charge-ready','guard','charge','charge-disabled')
    Armory=@('radar','magnification','rotary','burst-rocket','insufficient-ap','sweep','throw')
    Reserve=@('empty','dry-hammer')
    Salvo=@('undo-free','four-targets','salvo','sequence','wall','blocked','wall-turn')
    Canton=@()
    Emerge=@()
    Buried=@()
    CaveIn=@()
    Magma=@()
    Rim=@()
    Terrain=@()
    Tunnel=@()
    Tower=@()
    Ram=@()
    Contact=@()
    Kit=@()
    Controls=@()
    Service=@()
    Block=@()
}
$events=@{
    Block=@('Block trial down=0 restart=0 pass=1','Block direct blast pass=1','Block floor .*spread=[1-4]','Block trial down=1 restart=0 pass=1','Block trial down=0 restart=1 pass=1','Canton rematch reset pass=1')
    Damage=@('Separated LegL physics=1 core=100','Separated FootR physics=1 core=100','Separated ArmR physics=1','Separated Head physics=1','Separated Cannon physics=1','Explosion victim=1 part=FootR direct=1 leg=1 damage=23','Canton shutdown victim=0')
    Shield=@('Shield plate hit amount=11','Canton knockdown 37')
    Armory=@('Canton shot 0','Canton player turn 2 underground=0 ap=3 bullets=15 rockets=3\b','Canton blast .*r=2400')
    Reserve=@('Canton hammer MechPawn','Canton player turn 3')
    Salvo=@('Wall deployed hp=66 ap=0 spent=1','Wall remaining 39 damage=27','Canton blast .*r=2300.*floor=-[1-9]','Canton player turn 2')
    Canton=@('Canton hammer MechPawn','Cannon launched shooter=0 speed=14500','Cannon flight shooter=0 .*hit=1','Cannon flight shooter=1 .*hit=1','Canton player turn 2','Canton shutdown victim=1','final=1 hp=[1-9]\d* enemy=0','Canton rematch reset pass=1')
    Controls=@('Input check inspect pass=1','Input check deploy pass=1','Input check help pass=1','Input check entry pass=1','Input check cancel pass=1','Input check pulse pass=1','Input check preview pass=1','Input check sweep pass=1','Input check released pass=1','Input check zoom-tap pass=1','Input check zoom-drag pass=1','Beam path steps=','Beam finished samples=')
    Service=@('Service roofs .*pass=1','Canton service release bays=[1-9].*physics=1','Service loss groups=[1-9].*pass=1','Canton Chaos break asset=GC_Pier events=[1-9]\d* rootBroken=1 children=6 separationCM=','Canton fracture trial target=service .*pass=1')
    Emerge=@('Emerge setup .*pass=1','Surface breakout foot=Foot[LR]','Canton knockdown 34','Emerge contact .*pass=1')
    Buried=@('Buried volume seam=1 clear=1 roof=1 pass=1','Buried estimate=.*pass=1','Cannon launched shooter=0','Cannon flight shooter=0 .*hit=1','CaveIn release .*pieces=','Rock damage victim=1 part=','Buried cannon .*pass=1')
    CaveIn=@('Cave thin roof .*pass=1','CaveIn supported .*pass=1','CaveIn miss .*pass=1','CaveIn dodge .*pass=1','CaveIn hit .*pass=1','CaveIn retained .*pass=1','CaveIn contact .*part=','CaveIn release .*pieces=','Blast blocked by soil victim=1','Rock damage victim=1 part=')
    Magma=@('Arena limits pass=1','Canton lava victim=0 cause=depth','Heat probe above pass=1','Heat probe sinking pass=1','Heat probe core-heat pass=1','Heat probe core-failure pass=1')
    Rim=@('Arena limits pass=1','Canton lava victim=1 cause=depth','Heat probe floor-only pass=1','Heat probe outer-grade pass=1','Heat probe surface-safe pass=1','Heat probe return-safe pass=1','Heat probe one-foot pass=1','Heat probe plate-local pass=1','Heat probe continuous pass=1','Heat probe withdraw pass=1','Heat probe cooling pass=1','Heat probe foot-loss pass=1','Separated FootL physics=1 core=100','Heat probe core-heat pass=1','Heat probe core-failure pass=1')
    Terrain=@('Terrain undermined bodies=[1-9]\d* pass=1','Arena volume x=-11716.9 .*pass=1','Arena volume x=20300.0 .*pass=1','Terrain verdict 1','Terrain cover faces=[1-9]\d* remaining=0 pass=1')
    Tunnel=@('Bore cancel pass=1','Bore entry distance=.*budget=13900','Canton tunnel active','Bore grade .*pass=1','Tunnel volley ammo=15 ap=0 pass=1','Canton AI pursue underground=1 drill=1 enter=1','Canton AI tunnel fire depth=-','Canton shot 1 .*target CantonPilot','Canton shot 0 .*target MechPawn','Canton AI emerged','Tunnel pursuit return .*pass=1','Canton player turn 2 underground=1','Surface breakout foot=None vertical=[1-9]\d{4}','Canton landing','Canton emerged')
    Tower=@('Canton structural release at 0\.0 Chaos=10 groups=10','Foundation crushing reaction=','Chaos group=0 impact=','Chaos group=[1-9] impact=','Secondary fracture group=\d+ pieces=[2-5] .*pass=1','Canton Chaos break asset=GC_(Diagrid|Hoop) events=[1-9]\d* rootBroken=1 children=6 separationCM=','Canton fracture trial target=tower .*pass=1')
    Ram=@('Chassis breach unit=0 bands=[1-4]','Ram end y=.*pass=1')
    Contact=@('Shoulder pair=.*recoil=[1-9].*impulse=[1-9].*freeze=0\.0[1-9].*sparks=[1-9]','Contact result count=1 .*pass=1')
    Kit=@('Kit matrix legal=72 refused=72 pass=1','Workshop held click pass=1','Light deployment pass=1','Cannon launched shooter=0 speed=21600','Cannon flight shooter=0 .*hit=1')
}
# Optional sound-device regression. A routed event in a silent run is not playback.
$audioEvents=@{
    Canton=@('turn','cockpit_loop','hammer','main','victory')
    Controls=@('ui_select','ui_confirm','beam','charge','laser')
    Armory=@('mainB','rocket','throw','laser','cockpit_loop')
    Salvo=@('rocketB','explode','shield','turn')
    Tunnel=@('wind','dive','drill','tunnel_loop','mainB','cockpit_loop','earth','land')
    Service=@('glass','strike','rattle')
    Tower=@('tower_break','tower_land')
    Pearl=@('cockpit_loop','rocket','explode','turn','tower_break','tower_land')
    Kit=@('rail')
    Contact=@('clash')
    Shield=@('jet','shield')
    Damage=@('strikeB','warning','explodeB','defeat')
    Magma=@('magma','defeat')
    Rim=@('magma','victory')
}
if(!$Routes){$Routes=@($cases.Keys)}
# Pearl is a longer, explicitly selected input replay.
$cases['Street']=@()
$events['Street']=@(
    'Street result id=South .*lost=[1-9]\d* .*ap=2 missiles=3 pass=1',
    'Street result id=West .*lost=[1-9]\d* .*ap=1 missiles=2 pass=1',
    'Street result id=Road .*ap=0 missiles=1 pass=1',
    'Street finish .*ap=0 missiles=1 .*towerStress=0\.00 turn=1'
)
$cases['Avenue']=@()
$events['Avenue']=@(
    'Avenue result id=Arcade .*lost=[1-9]\d* .*ap=2 missiles=3 pass=1',
    'Avenue result id=East .*lost=[1-9]\d* .*ap=1 missiles=2 pass=1',
    'Avenue result id=Median .*ap=0 missiles=1 pass=1',
    'Avenue finish .*ap=0 missiles=1 .*towerStress=0\.00 turn=1'
)
$cases['Pearl']=@()
$events['Pearl']=@('Pearl opening .*pass=1','Pearl finish .*turn=2','Canton structural release','Chaos group=.* impact=')
$failures=@()
foreach($name in $Routes){
    $failureCount=$failures.Count
    if(!$cases.Contains($name)){throw "Unknown trial $name"}
    $file=Join-Path $Logs "Refit$name.log"
    if($Run){
        $options=@("-$($name)Trial",'-windowed','-ResX=1600','-ResY=900','-ForceRes','-RenderOffscreen','-unattended','-nosplash',"-abslog=$file")
        if($Audio){$options+=@('-ResonanceTrace','-NonRealtimeAudio')}else{$options+='-NoSound'}
        # The offline renderer caches FApp::GetDeltaTime() at device startup.
        # A variable game tick would write 1/30 s per frame regardless of elapsed time.
        if($TrialAudio){$options+=@('-TrialAudio','-UseFixedTimeStep','-FPS=30')}
        if($Audio -and $name -eq 'Controls'){$options+='-Rain'}
        if($Stills){$options+='-TrialStills'}
        $begin=Get-Date
        & $game @options | Out-Null
        if($LASTEXITCODE -ne 0 -or (Get-Item -LiteralPath $file).LastWriteTime -lt $begin){throw "No fresh successful run for $name"}
    }
    if((Get-Item -LiteralPath $file).LastWriteTimeUtc -lt $latest.LastWriteTimeUtc){
        $failures+="$name log predates packaged $($latest.Name)"
        continue
    }
    $data=Get-Content -LiteralPath $file -Raw -Encoding UTF8
    $required=@("Command Line: .*-$($name)Trial",'Canton trial input isolated=1','Canton ready, player 19, rival 19',"Finish ready sounds=$waveCount arcs=94 rain=1","Resonance loaded=$waveCount loops=$loopCount\b",'Pilot instruments 19 glyphs=1 words=1','Flight deck commands=1 thumbnails=1','Lance ready ribbon=M_Lance particles=NS_MetalSpray','LogExit: Exiting\.')+$events[$name]
    if($name -ne 'Terrain'){$required+='Deploy \d{6} range='; $required+='Armor projection parts=9 triangles=[1-9]'; $required+='Tactical chart terrain=1024x1024'}
    if($Audio){
        $required+=@('Command Line: .*-NonRealtimeAudio',"Resonance loaded=$waveCount loops=$loopCount device=1",'Resonance stop_all muted=')
        if($TrialAudio){
            $required+="TrialAudio start route=$($name)Trial offline=1"
            $record=[regex]::Match($data,"TrialAudio pass=1 route=$($name)Trial channels=([1-9]\d*) rate=([1-9]\d*) duration=([\d.]+) peak=([\d.]+) overloads=(\d+) bytes=(\d+) path=([^\r\n]+)")
            if(!$record.Success){$failures+="$name missing offline master recording"}
            else{
                $wav=$record.Groups[7].Value.Trim()
                $expected=@{Tunnel=29.0;Pearl=52.9}
                if($expected.ContainsKey($name)){
                    $duration=[double]::Parse($record.Groups[3].Value,[Globalization.CultureInfo]::InvariantCulture)
                    if([Math]::Abs($duration-$expected[$name]) -gt .2){
                        $failures+="$name master duration $duration does not match the trial clock $($expected[$name])"
                    }
                }
                $bytes=[long]$record.Groups[6].Value
                if([double]$record.Groups[4].Value -le 0 -or [int]$record.Groups[5].Value -ne 0){$failures+="$name silent or overloaded master"}
                if(!(Test-Path -LiteralPath $wav -PathType Leaf) -or (Get-Item -LiteralPath $wav).Length -ne $bytes -or $bytes -le 44){$failures+="$name missing or truncated master WAV"}
                else{Write-Output "$name master $wav"}
            }
        }
        $sounds=@('hangar_loop')
        if($name -ne 'Terrain'){
            $weather=if($name -eq 'Controls'){'city_loop'}else{'day_loop'}
            $opposite=if($name -eq 'Controls'){'day_loop'}else{'city_loop'}
            $sounds+=@('deploy',$weather,'engine_loop')
            $required+='Resonance release=hangar_loop '
            if($data -match "Resonance play=$opposite "){$failures+="$name wrong weather ambience"}
        }
        if($name -eq 'Avenue'){
            $sounds+=@('rocket','explode','paving','stress','shear','collapseB','glassB','gravel')
            $previous=@{}
            foreach($event in [regex]::Matches($data,'Resonance break=(\w+) take=(\w+) hits=([1-9]\d*) .* t=([\d.]+)')){
                $family=$event.Groups[1].Value
                $take=$event.Groups[2].Value
                if($take -ceq $previous[$family]){$failures+="$name immediate repeat $family/$take"}
                $previous[$family]=$take
            }
            if(!$previous.Count){$failures+="$name missing structural sound trace"}
        }
        if($audioEvents.ContainsKey($name)){$sounds+=$audioEvents[$name]}
        foreach($id in $sounds){$required+="Resonance play=$id .*active=1"}
        if($name -eq 'Tunnel'){$required+=@('Resonance release=drill ','Resonance release=tunnel_loop ')}
        if($name -eq 'Controls'){$required+='Resonance release=laser '}
        if($name -eq 'Canton'){$required+='Resonance release=cockpit_loop '}
        if($data -match 'Resonance (routed=|play=.*active=0|invalid wave)'){$failures+="$name inactive sound"}
    }
    if($name -in 'Armory','Salvo'){$required+='Flight path test inertia=1 endpoint=1 firstHit=1'}
    if($name -eq 'Controls'){
        # FCombatFrame::Section routes both torso colliders to Body.
        # Bind 85 HP to the first pulse impact on the rival, before sweep.
        $corePulse='(?s)Canton shot 0 from [^\r\n]+ target MechPawn_(?:(?!Canton impact |Beam path steps=|Canton shot ).)*Canton impact (Body|Basin) hull 85\.0\b'
        $required+=@('Lance pulse dt=.*remaining=0\.[1-9]','distance 120\.0 m',$corePulse,'Canton impact (Body|Basin) hull 43\.0\b')
    }
    if($name -eq 'Canton'){$required+='Canton hammer to cannon pass=1'}
    if($name -eq 'Tunnel'){$required+=@('Bore gauge moving pass=1','Bore gauge refreshed pass=1','Bore gauge landing pass=1')}
    foreach($key in $cases[$name]){$required+="Armory check $key pass=1"}
    $missing=@($required | Where-Object {$data -notmatch $_})
    if($name -in 'Magma','Rim'){
        # In addition to the first-second probe, inspect actual exposure
        # including the final, clamped tick and shutdown order.
        $victim=if($name -eq 'Magma'){0}else{1}
        $samples=[regex]::Matches($data,"Magma exposure victim=$victim zone=Body elapsed=([\d.]+) hp=([\d.]+) core=([\d.]+)")
        $stop=$data.IndexOf("Canton shutdown victim=$victim ")
        $lastTime=0.0
        $lastHealth=100.0
        $second=0
        foreach($sample in $samples){
            $time=[double]$sample.Groups[1].Value
            $health=[double]$sample.Groups[3].Value
            $elapsed=$time-$lastTime
            $loss=$lastHealth-$health
            # Each nonfatal row must still be in play, every whole second
            # present, and the rate within the game's 12..36 HP/s curve.
            if($elapsed -le 0 -or $loss -le 0 -or $loss -gt 36*$elapsed+.05 -or
                $health -ne [double]$sample.Groups[2].Value -or
                ($health -gt 0 -and ($sample.Index -ge $stop -or $loss -lt 12*$elapsed-.05 -or
                    $time -lt $second -or $time -ge $second+1)) -or
                ($health -eq 0 -and $sample.Index -le $stop)){
                $missing+="invalid thermal damage at $time seconds"
            }
            $lastHealth=$health
            $lastTime=$time
            if($health -gt 0){$second++}
        }
        if($second -lt 3 -or $lastHealth -ne 0 -or $stop -lt 0){$missing+='continuous core exposure through 1s and 2s before shutdown'}
    }
    if($data -match 'pass=0|Fatal error:|Assertion failed|Ensure condition failed|Log\w+: Error:|Failed to compile Material|missing usage flag|Default Material will be used in game'){$missing+='runtime error, material fallback or failed assertion'}
    if($data -match '\[VSM\] Non-Nanite Marking Job Queue overflow'){$missing+='virtual shadow map marking queue overflow'}
    $counts=@{}
    if($Audio -and $name -eq 'Service'){
        $counts=@{'Service facade slot=([0-3]) expected=\1 pass=1'=4; 'Resonance play=glass .*active=1'=2}
    }
    if($Audio -and $name -eq 'Pearl'){
        $landings=@([regex]::Matches($data,'Rubble landing body=(\S+)') | ForEach-Object { $_.Groups[1].Value })
        $pieces=0
        foreach($split in [regex]::Matches($data,'Secondary fracture group=\d+ pieces=(\d+)')){ $pieces+=[int]$split.Groups[1].Value }
        $plays=[regex]::Matches($data,'Resonance play=(?:collapseB|slab[B-D]?) .*active=1').Count
        if(!$plays -or $plays -gt $landings.Count -or $landings.Count -gt $pieces -or @($landings | Sort-Object -Unique).Count -ne $landings.Count){
            $missing+="fragment first landing accounting (pieces=$pieces landings=$($landings.Count) plays=$plays)"
        }
    }
    if($name -eq 'CaveIn'){$counts=@{'CaveIn pending .*pass=1'=2}}
    if($name -eq 'Block'){$counts=@{'Block probe .*pass=1'=12;'Canton near-bank building hulls=100'=2}}
    if($name -eq 'Salvo'){$counts=@{'Salvo wave remaining='=4;'Salvo impact lane=0'=4;'Salvo impact lane=1'=4;'Salvo impact lane=2'=4}}
    if($name -eq 'Armory'){$counts=@{'Rotary fired count='=3}}
    if($name -eq 'Reserve'){$counts=@{'Rotary fired count='=18;'Canton shot 0 '=18;'Mech payment action=3 '=6}}
    if($name -eq 'Terrain'){$counts=@{'Terrain probe .*pass=1'=4;'Apron seam .*pass=1'=4}}
    if($name -eq 'Tower'){
        $counts=@{'Load trial stress '=7}
        $depth=[regex]::Matches($data,'Debris depth group=(\d+) sections=(\d+) shadow=(\d+)')
        $fractures=[regex]::Matches($data,'Secondary fracture group=(\d+) pieces=(\d+) faces=(\d+)/(\d+) pass=1')
        $merged=$false
        foreach($split in $fractures){
            $id=$split.Groups[1].Value
            $rows=@($depth | Where-Object {$_.Groups[1].Value -eq $id})
            if($rows.Count -ne 1 -or $split.Groups[3].Value -ne $split.Groups[4].Value){
                $missing+="tower group $id face or shadow accounting"
                continue
            }
            $source=[int]$rows[0].Groups[2].Value
            $shadow=[int]$rows[0].Groups[3].Value
            if($shadow -lt [int]$split.Groups[2].Value -or $shadow -gt $source){$missing+="tower group $id missing shadow sections"}
            if($shadow -lt $source){$merged=$true}
        }
        if(!$merged -or $depth.Count -ne $fractures.Count){$missing+='tower shadow batching'}
    }
    if($name -eq 'Avenue'){
        $counts=@{'Avenue result .*pass=1'=3;'Direct contact location='=3;'Canton structural release'=0}
    }
    if($name -eq 'Street'){
        $counts=@{'Street sight .*pass=1'=3;'Street result .*pass=1'=3;'Direct contact location='=3;'Canton structural release'=0}
    }
    if($name -eq 'Controls'){$counts=@{'Mech payment action=0 '=1;'Mech payment action=5 '=1;'Beam path steps='=1;'Beam finished samples='=1}}
    if($name -eq 'Canton'){
        $counts=@{'Deploy \d{6} range='=2}
        if($Audio){
            $counts['Resonance play=deploy .*active=1']=2
            $counts['Resonance play=victory .*active=1']=1
        }
    }
    foreach($pair in $counts.GetEnumerator()){
        if([regex]::Matches($data,$pair.Key).Count -ne $pair.Value){$missing+="expected $($pair.Value) x $($pair.Key)"}
    }
    if($missing.Count){$failures+="$name missing/failed $($missing -join ', ')"}
    elseif($failures.Count -eq $failureCount){Write-Output "PASS $name"}
}
if($failures.Count){throw ($failures -join [Environment]::NewLine)}
