# Runtime path stays fixed when the capture directory changes. Per-user
# Windows firewall permissions apply to the inner executable's full path.
if($env:CANTON_WINDOWS) {
    (Resolve-Path -LiteralPath $env:CANTON_WINDOWS -ErrorAction Stop).Path
} else {
    $publicBuild=Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'MechaMayhemReview/Street/Package/Windows'
    if(Test-Path -LiteralPath (Join-Path $publicBuild 'MechaMayhem/Binaries/Win64/MechaMayhem.exe')){
        $publicBuild
    } else {
        Join-Path (Split-Path $PSScriptRoot -Parent) 'Builds/Canton/Windows'
    }
}
