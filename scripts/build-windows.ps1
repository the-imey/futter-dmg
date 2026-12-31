$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$Version = if ($env:FUTTER_VERSION) { $env:FUTTER_VERSION } else { "0.1.4" }
$Dist = Join-Path $Root "dist"
$Project = Join-Path $Root "windows\FUtter\FUtter.csproj"
$PublishDir = Join-Path $Dist "win-x64"
$IconPng = Join-Path $Root "assets\AppIcon.png"
$IconIco = Join-Path $Root "windows\FUtter\Assets\AppIcon.ico"

Write-Host "Building FUtter core (Windows x64)"
cargo build --release --manifest-path (Join-Path $Root "core\Cargo.toml")

Write-Host "Preparing application icon"
python -m pip install --quiet pillow
$iconScript = @"
from PIL import Image
img = Image.open(r'$IconPng').convert('RGBA')
img.save(r'$IconIco', sizes=[(16,16),(24,24),(32,32),(48,48),(64,64),(128,128),(256,256)])
"@
$iconScript | python -

Write-Host "Publishing WinUI 3 app"
if (Test-Path $PublishDir) { Remove-Item -Recurse -Force $PublishDir }
New-Item -ItemType Directory -Force -Path $PublishDir | Out-Null
dotnet publish $Project -c Release -r win-x64 --self-contained true -p:Platform=x64 -p:WindowsPackageType=None -p:Version=$Version -o $PublishDir
if ($LASTEXITCODE -ne 0) {
    Write-Host "dotnet publish failed ($LASTEXITCODE); XAML compiler diagnostics:"
    Get-ChildItem -Path (Join-Path $Root "windows\FUtter\obj") -Recurse -Filter "output.json" -ErrorAction SilentlyContinue | ForEach-Object {
        Write-Host "--- $($_.FullName) ---"
        $text = Get-Content $_.FullName -Raw
        if ($text -and $text.Length -gt 12000) { $text = $text.Substring($text.Length - 12000) }
        Write-Host $text
    }
    throw "dotnet publish failed"
}

$zip = Join-Path $Dist "FUtter-$Version-win-x64.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path (Join-Path $PublishDir "*") -DestinationPath $zip -CompressionLevel Optimal

Write-Host "Built:"
Get-Item $zip | Format-List Name, Length, FullName
