# Development-only CC0 texture fetch. No runtime network dependency.
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$output = Join-Path $projectRoot 'game\assets\textures\polyhaven'
New-Item -ItemType Directory -Path $output -Force | Out-Null
$records = @()
foreach ($asset in @('forest_ground_04','weathered_planks','rock_face','gravel_floor')) {
    $metadataUrl = 'https://api.polyhaven.com/files/' + $asset
    $maps = Invoke-RestMethod -Uri $metadataUrl -TimeoutSec 30
    $assetDir = Join-Path $output $asset
    New-Item -ItemType Directory -Path $assetDir -Force | Out-Null
    foreach ($map in @(@('albedo','^(diff|diffuse)$'),@('normal','^nor_gl$'),@('roughness','^rough$'))) {
        $sourceMap = $maps.PSObject.Properties | Where-Object { $_.Name -match $map[1] } | Select-Object -First 1
        if (-not $sourceMap) { throw "Missing map $($map[0]) for $asset" }
        $remote = $sourceMap.Value.'1k'.jpg
        if (-not $remote.url -or -not $remote.md5) { throw "Missing verified 1k JPG for $asset/$($map[0])" }
        $file = Join-Path $assetDir ($map[0] + '.jpg')
        $matches = (Test-Path -LiteralPath $file) -and ((Get-FileHash -LiteralPath $file -Algorithm MD5).Hash -eq $remote.md5)
        if (-not $matches) { Invoke-WebRequest -Uri $remote.url -OutFile $file -TimeoutSec 120 }
        if ((Get-FileHash -LiteralPath $file -Algorithm MD5).Hash -ne $remote.md5) { throw "Download integrity mismatch: $asset/$($map[0])" }
        $records += [pscustomobject][ordered]@{
            asset = $asset; map = $map[0]; file = ($asset + '/' + $map[0] + '.jpg'); resolution = '1k';
            asset_page = ('https://polyhaven.com/a/' + $asset); metadata_url = $metadataUrl;
            source_url = $remote.url; source_md5 = $remote.md5;
            sha256 = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLower();
            bytes = (Get-Item -LiteralPath $file).Length; license = 'CC0'; license_url = 'https://polyhaven.com/license'
        }
        Write-Output "$asset/$($map[0]): verified"
    }
}
$manifest = [ordered]@{ provider='Poly Haven'; source_kind='downloaded CC0 PBR textures, not original artwork'; license='CC0'; license_url='https://polyhaven.com/license'; maps=$records }
[IO.File]::WriteAllText((Join-Path $output 'sources.json'), ($manifest | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
Write-Output ('Total bytes: ' + (($records | Measure-Object -Property bytes -Sum).Sum))
