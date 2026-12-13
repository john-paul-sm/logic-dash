param(
    [string]$MingwBin,
    [string]$Distro,
    [ValidatePattern('^[A-Za-z0-9_-]+\.exe$')]
    [string]$OutputName = 'LogicDash.exe'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$wslArgs = @()
if ($Distro) { $wslArgs = @('-d', $Distro) }

if ($MingwBin) {
    $compiler = Join-Path (Resolve-Path -LiteralPath $MingwBin).ProviderPath 'g++.exe'
} else {
    $compiler = (Get-Command g++.exe -ErrorAction SilentlyContinue).Source
}
if (!$compiler -or !(Test-Path -LiteralPath $compiler)) {
    throw 'Put MinGW-w64 g++ on PATH or pass the directory containing g++.exe as -MingwBin.'
}

Push-Location -LiteralPath $root
try {
    $output = 'build/player'
    $model = "$output/model"
    New-Item -ItemType Directory -Path $model -Force | Out-Null
    $sources = @(
        'rtl/game/dash_pkg.sv'
        'rtl/game/dash_game.sv'
        'rtl/video/dash_sprite.sv'
        'rtl/video/dash_text.sv'
        'rtl/video/dash_renderer.sv'
        'sim/player/logic_dash_player_top.sv'
    )
    $options = @('--cc', '-Wno-fatal', '--Mdir', $model, '--prefix', 'Vlogic_dash_player',
                 '--top-module', 'logic_dash_player_top')

    if (Test-Path -LiteralPath 'build/player-tools/usr/bin/verilator_bin') {
        $runtime = 'build/player-tools/usr/share/verilator/include'
        $linuxRoot = (& wsl.exe @wslArgs --exec wslpath -a (Get-Location).Path).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Could not resolve the workspace path in WSL.' }
        & wsl.exe @wslArgs --exec env "VERILATOR_ROOT=$linuxRoot/build/player-tools/usr/share/verilator" `
            build/player-tools/usr/bin/verilator_bin @options @sources
    } else {
        $runtime = "$output/include"
        & wsl.exe @wslArgs --exec verilator @options @sources
        if ($LASTEXITCODE -ne 0) { throw 'Verilation failed. Check that verilator is installed in WSL.' }
        & wsl.exe @wslArgs --exec cp -aT /usr/share/verilator/include $runtime
    }
    if ($LASTEXITCODE -ne 0) { throw 'Verilator did not generate the player model or runtime headers.' }

    $cpp = Get-ChildItem -LiteralPath $model -Filter 'Vlogic_dash_player*.cpp' |
        ForEach-Object { "$model/$($_.Name)" }
    $exe = "$output/$OutputName"
    & $compiler -std=c++17 -O2 -DVL_TIME_CONTEXT -DNOMINMAX -DUNICODE -D_UNICODE `
        "-I$model" "-I$runtime" "-I$runtime/vltstd" `
        'sim/player/player.cpp' @cpp "$runtime/verilated.cpp" "$runtime/verilated_threads.cpp" `
        -static -mwindows -lgdi32 -luser32 -o $exe
    if ($LASTEXITCODE -ne 0) { throw 'Could not compile the Windows player.' }

    $check = Start-Process -FilePath (Resolve-Path -LiteralPath $exe).ProviderPath `
        -ArgumentList '--check' -Wait -PassThru -WindowStyle Hidden
    if ($check.ExitCode -ne 0) { throw "Player smoke test failed with exit code $($check.ExitCode)." }
    Write-Output "Player smoke test passed. Open $exe to play."
} finally {
    Pop-Location
}
