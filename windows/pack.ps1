# Puts Sheaf and everything it needs in one folder, checks that it runs without any developer tool, and makes the installer.
#
#   powershell -ExecutionPolicy Bypass -File C:\sheaf\src\windows\pack.ps1
#
# It is started by build.ps1 for a commit that says [pack], after the window and the core are built. What it makes lies in C:\sheaf\pack.
# Nothing is published. The installer is not signed: Windows says so when it is started, until it comes from the Microsoft Store or is signed.
$ErrorActionPreference = 'Stop'
$Base = 'C:\sheaf'; $Src = "$Base\src"; $Pack = "$Base\pack"; $App = "$Pack\Sheaf"; $Tools = "$Base\tools"
$Version = (Get-Content "$Src\VERSION" -First 1).Trim()

Remove-Item $Pack -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory $App, "$App\Reader", $Tools -Force | Out-Null

# The window, the core, what the core reads with, the sample, the licences.
Copy-Item "$Src\windows\shell\target\release\sheaf.exe" $App
Copy-Item (Get-Content "$Base\core.path" -Encoding UTF8 -First 1) "$App\sheaf-cli.exe"
Copy-Item "$Src\Resources\Reader\*" "$App\Reader"
Copy-Item "$Src\Resources\Sample\Sample Files" "$App\Sample Files" -Recurse
Copy-Item "$Src\LICENSE" "$App\LICENSE.txt"; Copy-Item "$Src\THIRD_PARTY_NOTICES.md" "$App\THIRD_PARTY_NOTICES.txt"; Copy-Item "$Src\windows\licences.txt" "$App\THIRD_PARTY_LICENCES_WINDOW.txt"
if (-not (Test-Path "$Tools\pdfium.dll")) { throw 'PDFium is missing, so PDFs would not be read. Run sheaf.ps1 once and say y.' }
Copy-Item "$Tools\pdfium.dll" $App

# The libraries of Swift and of Microsoft's compiler: only those that are really asked for.
$vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property installationPath
$dumpbin = Get-ChildItem "$vs\VC\Tools\MSVC\*\bin\Hostx64\x64\dumpbin.exe" | Select-Object -Last 1
$swift = Split-Path (Get-Command swiftCore.dll).Source
$todo = New-Object Collections.Queue; $todo.Enqueue("$App\sheaf-cli.exe"); $todo.Enqueue("$App\sheaf.exe")
while ($todo.Count) {
    foreach ($l in (& $dumpbin.FullName /nologo /dependents $todo.Dequeue())) {
        $n = $l.Trim()
        if ($n -match '^[\w\-.+]+\.dll$' -and (Test-Path "$swift\$n") -and -not (Test-Path "$App\$n")) { Copy-Item "$swift\$n" $App; $todo.Enqueue("$App\$n") }
    }
}
$size = [Math]::Round((Get-ChildItem $App -Recurse -File | Measure-Object Length -Sum).Sum / 1MB)
Write-Host "In the folder: $((Get-ChildItem $App -Filter *.dll).Count) libraries, $size MB"

# Does it run on a PC that has nothing of all this? Only Windows' own folders are on the path, and the files are made up.
$keep = $env:Path; $try = "$Pack\try"; New-Item -ItemType Directory $try | Out-Null
foreach ($n in 'SDKROOT', 'SHEAF_CORE', 'SHEAF_PDFIUM', 'SHEAF_SAMPLE', 'SHEAF_NAMER', 'SHEAF_NO_VISION') { Remove-Item "env:$n" -ErrorAction SilentlyContinue }
try {
    $env:Path = "$env:SystemRoot\System32;$env:SystemRoot"; $env:SHEAF_READER = "$App\Reader\words.bin"; $env:SHEAF_EYES = "$App\sheaf.exe"
    Push-Location $try
    & "$App\sheaf-cli.exe" --db "$try\a.sqlite" add-root "$App\Sample Files" | Out-Null
    & "$App\sheaf-cli.exe" --db "$try\a.sqlite" scan | Out-Null
    & "$App\sheaf-cli.exe" --db "$try\a.sqlite" index | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "The packed core stopped: $LASTEXITCODE" }
    $how = & "$App\sheaf-cli.exe" --db "$try\a.sqlite" show
    $status = & "$App\sheaf-cli.exe" --db "$try\a.sqlite" status
    # One file of each kind, made up: which are read, and which are known by name only.
    & "$App\sheaf-cli.exe" --db "$try\f.sqlite" add-root "$Src\Fixtures\formats" | Out-Null
    & "$App\sheaf-cli.exe" --db "$try\f.sqlite" scan | Out-Null
    & "$App\sheaf-cli.exe" --db "$try\f.sqlite" index | Out-Null
    $kinds = @(& "$App\sheaf-cli.exe" --db "$try\f.sqlite" show | ForEach-Object { if ($_ -match '^#\d+ (.+) \[\w+, (.+)\]$') { [pscustomobject]@{ name = $Matches[1]; how = $Matches[2] } } })
    Pop-Location
} finally { $env:Path = $keep; Remove-Item env:SHEAF_READER, env:SHEAF_EYES -ErrorAction SilentlyContinue }
Write-Host "By itself: $status. PDFs read: $(@($how | Select-String ', pdf\]').Count). Pictures read: $(@($how | Select-String ', ocr\]').Count). Photos looked at: $(@($how | Select-String ', labels\]').Count)"
Write-Host "Kinds of file read: $(($kinds | Where-Object { $_.how -notin '-', 'metadata' } | ForEach-Object { $_.name }) -join ', ')"
Write-Host "Kinds of file known by name only: $(($kinds | Where-Object { $_.how -in '-', 'metadata' } | ForEach-Object { $_.name }) -join ', ')"
Remove-Item $try -Recurse -Force

# What goes in and comes out again, file by file, so that taking Sheaf off never removes anything else.
$in = @(); $out = @(); $dirs = @()
foreach ($f in Get-ChildItem $App -Recurse -File) {
    $rel = $f.FullName.Substring($App.Length + 1); $dir = Split-Path $rel
    $in += "SetOutPath `"`$INSTDIR$(if ($dir) { "\$dir" })`""; $in += "File `"$($f.FullName.Replace('$', '$$'))`""
    $out += "Delete `"`$INSTDIR\$($rel.Replace('$', '$$'))`""
    while ($dir) { if ($dirs -notcontains $dir) { $dirs += $dir }; $dir = Split-Path $dir }
}
$dirs | Sort-Object Length -Descending | ForEach-Object { $out += "RMDir `"`$INSTDIR\$_`"" }
$bom = New-Object Text.UTF8Encoding $true
[IO.File]::WriteAllLines("$Pack\in.nsh", $in, $bom); [IO.File]::WriteAllLines("$Pack\out.nsh", $out, $bom)

# NSIS, the free program that makes the installer (2 MB, zlib licence), is used from C:\sheaf\tools and not installed.
$nsis = "$Tools\nsis-3.11\makensis.exe"
if (-not (Test-Path $nsis)) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    (New-Object Net.WebClient).DownloadFile('https://github.com/tauri-apps/binary-releases/releases/download/nsis-3.11/nsis-3.11.zip', "$Tools\nsis.zip")
    if ((Get-FileHash "$Tools\nsis.zip" -Algorithm SHA256).Hash -ne 'c7d27f780ddb6cffb4730138cd1591e841f4b7edb155856901cdf5f214394fa1') { Remove-Item "$Tools\nsis.zip"; throw 'NSIS was not the file it should be, so it was deleted.' }
    Expand-Archive "$Tools\nsis.zip" $Tools -Force; Remove-Item "$Tools\nsis.zip"
}
$kb = [int]((Get-ChildItem $App -Recurse -File | Measure-Object Length -Sum).Sum / 1KB)
function Make($name, $id, $exe, $more) {
    & $nsis /V2 /INPUTCHARSET UTF8 "/DNAME=$name" "/DID=$id" "/DVERSION=$Version" "/DKB=$kb" "/DPACK=$Pack" "/DICON=$Src\windows\shell\icons\icon.ico" "/DOUT=$exe" @more "$Src\windows\sheaf.nsi" | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'The installer could not be made.' }
}
$setup = "$Pack\Sheaf-$Version-Windows-Setup.exe"
Make 'Sheaf' 'Sheaf' $setup @()

# The same installer under another name, put in and taken off again without a question, in C:\sheaf\pack only.
Make 'Sheaf Installer Test' 'SheafInstallerTest' "$Pack\test-setup.exe" @('/DTEST')
$there = "$Pack\installed"; $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\SheafInstallerTest'
Start-Process "$Pack\test-setup.exe" '/S' -Wait
$good = (Test-Path "$there\sheaf.exe") -and (Test-Path "$there\Reader\model.bin") -and (Test-Path $key)
Set-Content "$there\mine.txt" 'A file that is not Sheaf''s stays.'
Start-Process "$there\uninstall.exe" "/S _?=$there" -Wait
$left = @(Get-ChildItem $there -Recurse -File | ForEach-Object { $_.Name } | Where-Object { $_ -ne 'uninstall.exe' })
$clean = ($left.Count -eq 1 -and $left[0] -eq 'mine.txt') -and -not (Test-Path $key)
Write-Host "Installer: put in $(if ($good) { 'ok' } else { 'FAILED' }), taken off $(if ($clean) { 'ok' } else { "FAILED, left: $($left -join ', ')" })"
Remove-Item $there, "$Pack\test-setup.exe" -Recurse -Force -ErrorAction SilentlyContinue

$f = Get-Item $setup
Write-Host ("{0}: {1:n0} MB, SHA-256 {2}" -f $f.Name, ($f.Length / 1MB), (Get-FileHash $setup -Algorithm SHA256).Hash.ToLower())
if (-not ($good -and $clean)) { exit 1 }
