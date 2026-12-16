# Cross-check of scripts/gate_sim.sh in Vivado XSim against the original
# SystemVerilog sources instead of the sv2v output. Same testbench
# (sim/gate/tb_gate_tmds.v), same routed netlist, same SKY130 functional models
# (FUNCTIONAL, UNIT_DELAY empty, no USE_POWER_PINS).
# Usage (PowerShell, repo root or a verified copy):
#   ./scripts/gate_sim_xsim.ps1 -Netlist <nl.v> -Models <dir with primitives.v> -Out <dir> [-PlusArgs '+CYCLES=n', ...]
param(
    [Parameter(Mandatory)] [string] $Netlist,
    [Parameter(Mandatory)] [string] $Models,
    [Parameter(Mandatory)] [string] $Out,
    [string[]] $PlusArgs = @(),
    [string] $Vivado = 'C:/AMDDesignTools/2026.1/Vivado/bin'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$used = @{}
foreach ($arg in $PlusArgs) {
    if ($arg -cnotmatch '\A\+(?:(?:CYCLES|RESET_CYCLES|INJECT|INJECT_BIT|PRESS2?_(?:BTN|AT|LEN))=[0-9]{1,9}|INJECT_X|VCD=[a-zA-Z0-9_.-]{1,120}\.vcd)\z') {
        throw "Invalid plusarg: $arg"
    }
    $key = $arg.Split('=')[0]
    if ($used.ContainsKey($key)) { throw "Duplicate plusarg: $key" }
    $used[$key] = $true
}
New-Item -ItemType Directory $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$Netlist = (Resolve-Path $Netlist).Path

# Copy the cell models next to the run so Windows tools read local files.
# XSim rejects the UDP port declarations under `default_nettype none, so the
# copies use `default_nettype wire. Nothing else changes; the original and
# patched hashes are both recorded in inputs.txt.
foreach ($f in 'primitives.v', 'sky130_fd_sc_hd.v') {
    $src = Join-Path $Models $f
    "$((Get-FileHash -Algorithm SHA256 $src).Hash.ToLower())  original $src" | Add-Content -Encoding ascii (Join-Path $Out 'models-original.txt')
    $text = [IO.File]::ReadAllText($src)
    $n = ([regex]::Matches($text, '(?m)^`default_nettype none')).Count
    [IO.File]::WriteAllText((Join-Path $Out $f), ($text -replace '(?m)^`default_nettype none', '`default_nettype wire'))
    "$f`: replaced $n default_nettype none directives" | Add-Content -Encoding ascii (Join-Path $Out 'models-original.txt')
}
$sv = 'rtl/game/dash_pkg.sv', 'rtl/game/dash_level.sv', 'rtl/game/dash_game.sv',
      'rtl/video/dash_sprite.sv', 'rtl/video/dash_text.sv', 'rtl/video/dash_renderer.sv',
      'rtl/video/video_timing.sv', 'rtl/video/tmds_encoder.sv', 'rtl/core/button_filter.sv' |
      ForEach-Object { Join-Path $root $_ }
# Both the netlist and the RTL define logic_dash_core. Rename the RTL top.
$top = Get-Content (Join-Path $root 'rtl/core/logic_dash_core.sv') -Raw
if (([regex]::Matches($top, '(?m)^module logic_dash_core ')).Count -ne 1) { throw 'RTL top not found once' }
$top -replace '(?m)^module logic_dash_core ', 'module logic_dash_core_rtl ' |
    Set-Content -Encoding ascii (Join-Path $Out 'logic_dash_core_rtl.sv')
$tb = Join-Path $root 'sim/gate/tb_gate_tmds.v'
Get-FileHash -Algorithm SHA256 ($sv + $tb + $Netlist + (Join-Path $Out 'primitives.v') +
    (Join-Path $Out 'sky130_fd_sc_hd.v') + (Join-Path $Out 'logic_dash_core_rtl.sv')) |
    ForEach-Object { "$($_.Hash.ToLower())  $($_.Path)" } | Set-Content -Encoding ascii (Join-Path $Out 'inputs.txt')

Push-Location $Out
try {
    & "$Vivado/xvlog.bat" -d FUNCTIONAL -d UNIT_DELAY= primitives.v sky130_fd_sc_hd.v $Netlist -log xvlog-gate.log | Out-Null
    if ($LASTEXITCODE) { throw 'xvlog (gate) failed' }
    & "$Vivado/xvlog.bat" -sv @sv logic_dash_core_rtl.sv $tb -log xvlog-rtl.log | Out-Null
    if ($LASTEXITCODE) { throw 'xvlog (rtl) failed' }
    & "$Vivado/xelab.bat" tb_gate_tmds -s tb_gate_tmds -timescale 1ns/1ps -log xelab.log | Out-Null
    if ($LASTEXITCODE) { throw 'xelab failed' }
    # xsim.bat runs under cmd.exe, which splits unquoted arguments at '='.
    # Quote each plusarg inside one cmd command line.
    $plus = ($PlusArgs | ForEach-Object { "-testplusarg `"$($_.TrimStart('+'))`"" }) -join ' '
    cmd /c "`"$Vivado/xsim.bat`" tb_gate_tmds -R -log xsim.log $plus" | Out-Null
    if ($LASTEXITCODE) { throw "xsim exited with status $LASTEXITCODE" }
    Select-String -Path xsim.log -Pattern 'tb_gate_tmds:|MISMATCH|RTL UNKNOWN|rtl game state|rtl press|GATE-LEVEL' | ForEach-Object { $_.Line }
    if ((Select-String -Path xsim.log -Pattern '^(GATE-LEVEL FAIL|MISMATCH|RTL UNKNOWN|ERROR|FATAL)' -Quiet) -or
        -not (Select-String -Path xsim.log -Pattern '^GATE-LEVEL PASS: 0 mismatches, 0 unknowns$' -Quiet)) { throw 'Gate comparison failed' }
} finally { Pop-Location }
