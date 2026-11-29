param(
    [ValidateSet('win-x64', 'win-arm64')]
    [string]$Runtime = 'win-x64'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dist = Join-Path $root 'dist'
$name = "xiyan-desktop-pet-$Runtime"
$stage = Join-Path ([System.IO.Path]::GetTempPath()) ("xiyan-" + [guid]::NewGuid().ToString('N'))
$publish = Join-Path $stage $name
$archive = Join-Path $dist "$name.zip"

function Publish-Project([string]$project) {
    dotnet publish $project --configuration Release --runtime $Runtime --self-contained true --output $publish -p:DebugType=None -warnaserror
    if ($LASTEXITCODE -ne 0) {
        throw "dotnet publish failed for $project (exit $LASTEXITCODE)"
    }
}

function Copy-RuntimeNotices {
    $assetsPath = Join-Path $PSScriptRoot 'obj/project.assets.json'
    $assets = Get-Content -LiteralPath $assetsPath -Raw | ConvertFrom-Json
    $folders = $assets.packageFolders.PSObject.Properties.Name
    $config = Get-Content -LiteralPath (Join-Path $publish 'XiyanDesktopPet.runtimeconfig.json') -Raw | ConvertFrom-Json

    foreach ($framework in $config.runtimeOptions.includedFrameworks) {
        $pack = $framework.name.ToLowerInvariant() + ".runtime.$Runtime/" + $framework.version
        $packPath = $folders |
            ForEach-Object { Join-Path $_ $pack } |
            Where-Object { Test-Path -LiteralPath $_ -PathType Container } |
            Select-Object -First 1
        if (-not $packPath) { throw "Could not find runtime pack $pack to include its license." }

        foreach ($file in Get-ChildItem -LiteralPath $packPath -File) {
            if ($file.Name -match '^(LICENSE|THIRD-PARTY-NOTICES)(\.TXT)?$') {
                $dest = Join-Path $publish ($framework.name + '-' + $file.BaseName + '.txt')
                Copy-Item -LiteralPath $file.FullName -Destination $dest
            }
        }
    }
}

try {
    New-Item -ItemType Directory -Force -Path $publish, $dist | Out-Null
    Publish-Project (Join-Path $PSScriptRoot 'XiyanDesktopPet.Windows.csproj')
    Publish-Project (Join-Path $PSScriptRoot 'Bridge/XiyanDesktopPet.Bridge.csproj')
    Copy-Item (Join-Path $root 'LICENSE') (Join-Path $publish 'LICENSE-XiyanDesktopPet.txt')
    Copy-Item (Join-Path $PSScriptRoot 'README.md') (Join-Path $publish 'README-Windows.md')
    Copy-RuntimeNotices

    $zip = Join-Path $stage "$name.zip"
    Compress-Archive -LiteralPath $publish -DestinationPath $zip
    Move-Item -LiteralPath $zip -Destination $archive -Force
    Write-Output $archive
} finally {
    if (Test-Path -LiteralPath $stage) {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
