param(
    [string]$Directory = (Join-Path $PSScriptRoot '../build/sim'),
    [switch]$Trace
)

# Binary P6 captures from tb_game at ebcbb49. Review visual changes before
# replacing these digests. Missing files must fail as well as changed bytes.
$ErrorActionPreference = 'Stop'
$expected = @{
    ready  = '2F9A9A74E5AAC8973D032E314201971D19F4CEF58E8A36D6DE623C4465A12897'
    crash  = '5B292DBF14F10785C7F554303F4EE0541FE7FCAC705A0EE5FD1262C4703C5436'
    cube   = 'BA8CB81E6296AB94B0CAB1E87603A90CDB4DA5E33B7D0E26F6DA7924A2968258'
    ship   = 'FADA8CB068A781697B3B60E204EA82F09B5D942404B4A6E5E918D1B1BC0764C1'
    wave   = '54A11ED9AD3998FB2BC90107469E1716E5FC2D9D69DD1DD7A6CA9089614211F7'
    finish = '64DAAAE4956E6811FD62D475EE282FB75AA2C1B75C319BBA4C8400D3F2C8C13F'
}
foreach ($name in $expected.Keys) {
    $file = Join-Path $Directory "$name.ppm"
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash
    if ($actual -ne $expected[$name]) { throw "Changed capture $file (SHA256 $actual)" }
}
Write-Output 'PASS all six frame hashes match ebcbb49'

if ($Trace) {
    # Normalize to the original XSim CRLF line endings.
    $records = Get-Content -LiteralPath (Join-Path $Directory 'game.trace')
    if ($records.Count -ne 15829) { throw "Expected 15829 commits, got $($records.Count)" }
    $bytes = [Text.Encoding]::ASCII.GetBytes(($records -join "`r`n") + "`r`n")
    $stream = [IO.MemoryStream]::new($bytes)
    try {
        $hash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash
    } finally { $stream.Dispose() }
    if ($hash -ne '5C7782DAFFBB0B5B28F55FA942CB3F273ADD5082029FEF9A4F47777F3275D2AE') {
        throw "Gameplay differs from Phase 3 (SHA256 $hash)"
    }
    Write-Output 'PASS all 15829 gameplay records match Phase 3'
}
