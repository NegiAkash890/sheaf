# Makes the package for the Microsoft Store from the folder that pack.ps1 collected, after trying the same files as an installed app.
#
#   powershell -ExecutionPolicy Bypass -File C:\sheaf\src\windows\store.ps1
#
# It is started by build.ps1 for a commit that says [store], after pack.ps1. What it makes lies in C:\sheaf\pack. Nothing is sent anywhere.
# The name that the Store gave lies in C:\sheaf\store.txt, three lines as Partner Center shows them under "View app identity details":
#   Name = 12345Maker.Sheaf
#   Publisher = CN=00000000-0000-0000-0000-000000000000
#   PublisherDisplayName = Maker
# Without that file everything is tried all the same, and the package is made under a made-up name, which the Store will not take.
# The package is not signed. The Store signs it.
param([switch]$Quick)
$ErrorActionPreference = 'Stop'
$Base = 'C:\sheaf'; $Src = "$Base\src"; $Pack = "$Base\pack"; $App = "$Pack\Sheaf"; $Papers = "$Src\windows\store"
if (-not (Test-Path "$App\sheaf.exe")) { throw 'There is nothing to pack. Run pack.ps1 first.' }
# The Store wants four numbers, the first not 0 and the last 0, so 0.3.0 becomes 1.3.0.0 there, and 1.0.0 will be 2.0.0.0.
$v = (Get-Content "$Src\VERSION" -First 1).Trim().Split('.'); $Version = "$([int]$v[0] + 1).$($v[1]).$($v[2]).0"

$kit = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\makeappx.exe" -ErrorAction SilentlyContinue | Sort-Object { [Version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $kit) { throw 'makeappx is missing. It comes with the Windows SDK.' }
$makepri = "$($kit.DirectoryName)\makepri.exe"

# A program's answer, both streams of it, without Windows PowerShell stopping at the first line of the second.
function Run($program) { $ErrorActionPreference = 'Continue'; $o = & $program @args 2>&1 | ForEach-Object { "$_" }; $script:fine = $LASTEXITCODE -eq 0; $o }
function Lay($to, $name, $publisher, $maker, $title, $door) {
    Remove-Item $to -Recurse -Force -ErrorAction SilentlyContinue
    Copy-Item $App $to -Recurse; Copy-Item "$Papers\Assets" "$to\Assets" -Recurse
    $x = [IO.File]::ReadAllText("$Papers\AppxManifest.xml")
    foreach ($one in @(@('@NAME@', $name), @('@PUBLISHER@', $publisher), @('@VERSION@', $Version), @('@MAKER@', $maker), @('@TITLE@', $title))) { $x = $x.Replace($one[0], [Security.SecurityElement]::Escape($one[1])) }
    $x = $x.Replace('<!--@DOOR@-->', $door)
    [void][xml]$x; [IO.File]::WriteAllText("$to\AppxManifest.xml", $x, (New-Object Text.UTF8Encoding $false))
    # The list of pictures by size, from which Windows takes the one that fits the screen.
    Run $makepri createconfig /cf "$Pack\pri.xml" /dq en-US /pv 10.0.0 /o | Out-Null
    if (-not $script:fine) { throw 'makepri could not start.' }
    # All sizes in one list. Left alone, makepri puts the sharper ones in lists of their own, which only count in a bundle.
    $c = [xml][IO.File]::ReadAllText("$Pack\pri.xml"); foreach ($one in @($c.SelectNodes('//packaging'))) { [void]$one.ParentNode.RemoveChild($one) }; $c.Save("$Pack\pri.xml")
    $said = Run $makepri new /pr $to /cf "$Pack\pri.xml" /mn "$to\AppxManifest.xml" /of "$to\resources.pri" /o
    if (-not $script:fine) { throw "The list of pictures could not be made: $($said | Select-Object -Last 3)" }
    Remove-Item "$Pack\pri.xml" -Force
    if (@(Get-ChildItem $to -Filter 'resources.*.pri').Count) { throw 'The list of pictures came in pieces.' }
}

# Tried as an installed app, under a name of its own, with a library of its own and made-up files. It is taken off again.
$good = $true; $try = 'SheafStoreTest'
if (-not $Quick) {
    Get-AppxPackage $try | Remove-AppxPackage
    Lay "$Pack\store-try" $try 'CN=SheafStoreTest' 'Sheaf' 'Sheaf Store Test' "<Extensions><uap5:Extension Category=`"windows.appExecutionAlias`" Executable=`"sheaf.exe`" EntryPoint=`"Windows.FullTrustApplication`"><uap5:AppExecutionAlias><uap5:ExecutionAlias Alias=`"$try.exe`" /></uap5:AppExecutionAlias></uap5:Extension></Extensions>"
    $other = "$env:LOCALAPPDATA\app.sheaf.windows"; $before = if (Test-Path $other) { (Get-Item $other).LastWriteTimeUtc }
    try {
        Add-AppxPackage -Register "$Pack\store-try\AppxManifest.xml"
        $p = Get-AppxPackage $try
        if (-not $p) { throw 'Windows did not take the package.' }
        $state = "$env:LOCALAPPDATA\Packages\$($p.PackageFamilyName)\LocalState"
        Write-Host "Store: installed as $($p.PackageFullName)"
        powershell -NoProfile -ExecutionPolicy Bypass -File "$Src\windows\look.ps1" -App "$env:LOCALAPPDATA\Microsoft\WindowsApps\$try.exe" -Library $state -To "$Base\out\store-look" | Tee-Object -Variable walk | Out-Host
        $ok = $LASTEXITCODE -eq 0; if (-not $ok) { $good = $false }
        Write-Host "Store: the walk was $(if ($ok) { 'ok' } else { 'FAILED' }), $($walk | Select-Object -Last 1)"
        $there = Test-Path "$state\Sample\sheaf.sqlite"; if (-not $there) { $good = $false }
        Write-Host "Store: its library lies in the folder of the package: $(if ($there) { 'yes' } else { 'NO' })"
        $astray = @(Get-ChildItem "$env:LOCALAPPDATA\Packages\$($p.PackageFamilyName)\LocalCache\Local" -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName.Split('\')[-1] } | Select-Object -First 5)
        Write-Host "Store: put aside by Windows: $(if ($astray) { $astray -join ', ' } else { 'nothing' })"
        $after = if (Test-Path $other) { (Get-Item $other).LastWriteTimeUtc }
        Write-Host "Store: the library of the other Sheaf was left alone: $(if ($before -eq $after) { 'yes' } else { 'its folder changed' })"
    } catch { $good = $false; Write-Host "Store: FAILED, $($_.Exception.Message)" }
    finally {
        Get-AppxPackage $try | Remove-AppxPackage
        Write-Host "Store: taken off: $(if (Get-AppxPackage $try) { 'NO' } else { 'yes' })"
        Start-Sleep 1; Remove-Item "$Pack\store-try" -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# The package itself.
$id = @{ Name = 'Example.Sheaf'; Publisher = 'CN=Example'; PublisherDisplayName = 'Example'; Title = 'Sheaf' }; $real = Test-Path "$Base\store.txt"
if ($real) { foreach ($l in Get-Content "$Base\store.txt" -Encoding UTF8) { if ($l -match '^\s*(Name|Publisher|PublisherDisplayName|Title)\s*=\s*(.+?)\s*$') { $id[$Matches[1]] = $Matches[2] } } }
Lay "$Pack\store" $id.Name $id.Publisher $id.PublisherDisplayName $id.Title ''
$msix = "$Pack\Sheaf-$Version-Store$(if (-not $real) { '-example' }).msix"
$said = Run $kit.FullName pack /o /h SHA256 /d "$Pack\store" /p $msix
if (-not $script:fine) { Write-Host "Store: FAILED, $($said | Select-Object -Last 4)"; exit 1 }
Remove-Item "$Pack\store" -Recurse -Force
$f = Get-Item $msix
Write-Host ("Store: {0}, {1:n0} MB, {2}" -f $f.Name, ($f.Length / 1MB), $(if ($real) { 'ready for Partner Center' } else { 'a rehearsal, until C:\sheaf\store.txt says the name that the Store gave' }))
if (-not $good) { exit 1 }
