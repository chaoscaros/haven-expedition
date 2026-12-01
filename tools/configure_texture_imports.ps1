# Dynamic shader textures are not discovered as 3D resources by the editor.
# Keep RGB channels intact for explicitly decoded normals; enable mipmaps for
# distance filtering and memory locality. No lossy normal-channel repacking.
$ErrorActionPreference = 'Stop'
$root = Join-Path (Split-Path -Parent $PSScriptRoot) 'game\assets\textures\polyhaven'
$files = @(Get-ChildItem -LiteralPath $root -Filter '*.jpg.import' -Recurse)
if ($files.Count -ne 12) { throw 'Import textures once before configuring the 12 material maps.' }
foreach ($file in $files) {
    $text = [IO.File]::ReadAllText($file.FullName)
    $text = $text.Replace('mipmaps/generate=false','mipmaps/generate=true')
    $text = $text.Replace('detect_3d/compress_to=1','detect_3d/compress_to=0')
    [IO.File]::WriteAllText($file.FullName,$text,[Text.UTF8Encoding]::new($false))
}
Write-Output ('Configured mipmaps for ' + $files.Count + ' material maps.')
$vehicleNoise = Join-Path (Split-Path -Parent $PSScriptRoot) 'game\assets\vehicle\vehicle_surface_noise.png.import'
if (Test-Path -LiteralPath $vehicleNoise) {
    $text = [IO.File]::ReadAllText($vehicleNoise).Replace('mipmaps/generate=false','mipmaps/generate=true')
    [IO.File]::WriteAllText($vehicleNoise,$text,[Text.UTF8Encoding]::new($false))
    Write-Output 'Configured mipmaps for the vehicle packed surface map.'
}
