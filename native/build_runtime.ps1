# Build the project listener against Godot's own Jolt ABI. No vendor patches.
param(
    [ValidateRange(1,64)][int]$Jobs=4,
    [string]$Godot,
    [string]$ReleaseDirectory
)
$ErrorActionPreference='Stop'
$project=(Get-Item -LiteralPath "$PSScriptRoot/..").FullName
if ($ReleaseDirectory) {
    $editor=(Resolve-Path -LiteralPath $Godot).Path
    $destination=Get-Item -LiteralPath $ReleaseDirectory
    if (!$destination.PSIsContainer -or $destination.LinkType) {throw 'Choose a regular Win64 release directory'}
    $release=$destination.FullName
    $version=(& $editor --version | Out-String).Trim()
    if (!$version.StartsWith('4.6.1.stable')) {throw 'Pass the 4.6.1 console editor to -Godot'}
    & "$PSScriptRoot/build.ps1" -Godot $editor
}
$normalized=$project.ToLowerInvariant().Replace('\','/')
$sha=[Security.Cryptography.SHA256]::Create()
$id=([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($normalized)))).Replace('-','').ToLowerInvariant().Substring(0,12)
$leaf="chaiqian-$id"
$folder=[IO.Path]::GetTempPath().TrimEnd('\','/')
if ((Split-Path $folder -Leaf) -ne $leaf) { $folder=Join-Path $folder "CodexTests/$leaf" }
$r=Join-Path $folder runtime
foreach ($path in @($r,"$r/py","$r/engine","$r/build.log")) {
    if (Test-Path -LiteralPath $path) {
        for($d=Get-Item -LiteralPath $path;$d;$d=$(if ($d.PSIsContainer) {$d.Parent} else {$d.Directory})){
            if($d.Attributes -band [IO.FileAttributes]::ReparsePoint){throw "Unexpected build path link $d"}
        }
    }
}
if (!(Test-Path -LiteralPath $r)) {
    if ((Get-PSDrive -Name ([IO.Path]::GetPathRoot($r).Substring(0,1))).Free -lt 13GB) {throw "Insufficient disk space for first build"}
    New-Item -ItemType Directory -Path $r|Out-Null
}
$oldTmp,$oldTemp,$oldPython=$env:TMP,$env:TEMP,$env:PYTHONPATH
Push-Location -LiteralPath $r
try {
    $env:TEMP=$env:TMP=$r
    $env:PYTHONPATH="$r/py"
    if (!(Test-Path -LiteralPath "$r/py/SCons")) {
        python -B -m pip install --disable-pip-version-check --no-cache-dir --no-compile --target "$r/py" --only-binary=:all: --no-deps "scons==4.9.1"
        if ($LASTEXITCODE) { throw 'SCons install failed' }
    }
    if (!(Test-Path -LiteralPath "$r/engine")) {
@'
from pathlib import Path
import sys,subprocess,tarfile
base=Path(sys.argv[1]).resolve()/'engine'
commit='14d19694e0c88a3f9e82d899a0400f27a24c176e'
with subprocess.Popen(['curl.exe','-fsSL','--max-time','180','https://codeload.github.com/godotengine/godot/tar.gz/'+commit], stdout=subprocess.PIPE) as p:
 with tarfile.open(fileobj=p.stdout,mode='r|gz') as tar:
  if tar.pax_headers.get('comment') != commit: raise ValueError(tar.pax_headers)
  for item in tar:
   rel=item.name.partition('/')[2]
   if not item.isfile(): continue
   file=base/rel
   if base not in file.parents or '..' in file.parts or ':' in rel or '\\' in rel: raise ValueError(rel)
   file.parent.mkdir(parents=True,exist_ok=True)
   with file.open('xb') as f: f.write(tar.extractfile(item).read())
 if p.wait():raise RuntimeError('archive failed')
print('Verified Godot',commit,base)
(Path(sys.argv[1])/'revision').write_text(commit,encoding='ascii')
'@ | python -B - $r
        if ($LASTEXITCODE) { throw 'Could not verify and extract Godot' }
    }
    if ((Get-Content -LiteralPath "$r/revision" -Raw).Trim() -ne '14d19694e0c88a3f9e82d899a0400f27a24c176e') {throw 'Unexpected engine revision'}
    $flags=@(
        'platform=windows'
        'target=template_release'
        'arch=x86_64'
        'use_mingw=yes'
        'use_static_cpp=yes'
        'lto=none'
        'optimize=speed'
        'symbols_visibility=hidden'
        'debug_symbols=no'
        'vulkan=yes'
        'd3d12=no'
        'opengl3=no'
        'accesskit=no'
        'scu_build=yes'
        'scu_limit=6'
        'warnings=no'
        'modules_enabled_by_default=no'
        'module_office_jolt_enabled=yes'
        'module_jolt_physics_enabled=yes'
        'module_gdscript_enabled=yes'
        'module_glslang_enabled=yes'
        'module_godot_physics_2d_enabled=yes'
        'module_regex_enabled=yes'
        'module_webp_enabled=yes'
        'module_freetype_enabled=yes'
        'module_msdfgen_enabled=yes'
        'module_text_server_adv_enabled=yes'
        'module_svg_enabled=yes'
        'module_vorbis_enabled=yes'
        'module_ogg_enabled=yes'
        'module_jpg_enabled=yes'
        'module_bcdec_enabled=yes'
        'module_basis_universal_enabled=yes'
        'module_meshoptimizer_enabled=yes'
        'module_noise_enabled=yes'
        'module_mbedtls_enabled=yes'
        'module_zip_enabled=yes'
        "custom_modules=$project/native/godot_modules"
    )
    Set-Location -LiteralPath "$r/engine"
    python -B -m SCons "-j$Jobs" @flags *> "$r/build.log"
    $code=$LASTEXITCODE
    Get-Content "$r/build.log" -Tail 10
    if ($code) {throw "Godot build failed. See $r/build.log"}
    $exe="$r/engine/bin/godot.windows.template_release.x86_64.exe"
    Get-FileHash -LiteralPath $exe
    if ($ReleaseDirectory) {
        $pack="$r/chaiqian.pck"
        if ((Test-Path -LiteralPath $pack) -and (Get-Item -LiteralPath $pack).LinkType) {throw 'Unexpected package link'}
        & $editor --headless --path "$project/godot" --log-file "$r/export.log" --export-pack Win64 $pack | Out-Null
        if ($LASTEXITCODE -or (Select-String -LiteralPath "$r/export.log" -Pattern 'ERROR:|SCRIPT ERROR')) {throw 'Win64 pack export failed'}
        $files=[ordered]@{
            'office.windows.x86_64.dll'="$project/godot/native/office.windows.x86_64.dll"
            'chaiqian.pck'=$pack
            'chaiqian.exe'=$exe
        }
        foreach ($name in $files.Keys) {
            $file=Join-Path $release $name
            if (Test-Path -LiteralPath $file) {
                $item=Get-Item -LiteralPath $file
                if ($item.PSIsContainer -or $item.LinkType) {throw "Unexpected destination $file"}
                $handle=[IO.File]::Open($file,'Open','Read','None')
                $handle.Dispose()
            }
        }
        foreach ($name in $files.Keys) {
            $file=Join-Path $release $name
            Copy-Item -LiteralPath $files[$name] -Destination $file
            $actual=Get-FileHash -LiteralPath $file
            if ($actual.Hash -ne (Get-FileHash -LiteralPath $files[$name]).Hash) {throw "Release verification failed $file"}
            $actual
        }
    }
} finally {
    Pop-Location
    $env:TMP,$env:TEMP,$env:PYTHONPATH=$oldTmp,$oldTemp,$oldPython
}
