# Builds and tries Sheaf on a Windows 11 PC.
#
#   powershell -ExecutionPolicy Bypass -File sheaf-windows.ps1            looks, asks before it installs anything, builds, tests
#   ... -File sheaf-windows.ps1 check                                     only looks; changes nothing
#   ... -File sheaf-windows.ps1 open                                      opens the window that was built last
#   ... -File sheaf-windows.ps1 watch                                     builds again whenever a newer sheaf-windows.bundle comes
#
# Everything lies in C:\sheaf, so deleting that folder removes it. What it says is also in C:\sheaf\out\result.txt.
# It reads only made-up sample files. Nothing is sent anywhere.
param([ValidateSet('build', 'check', 'open', 'watch', 'round')][string]$Do = 'build')
$ErrorActionPreference = 'Continue'
$Base = 'C:\sheaf'; $Src = "$Base\src"; $Out = "$Base\out"; $In = "$Base\in"
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Result = "$Out\result.txt"

function Say($t) { Write-Host $t; if (Test-Path $Out) { Add-Content -Path $Result -Value $t -Encoding UTF8 } }
function Have($n) { [bool](Get-Command $n -ErrorAction SilentlyContinue) }
function Fresh {
    # A program that was installed a moment ago is only known to new windows. This one reads the lists again.
    foreach ($where in 'Machine', 'User') {
        $all = [Environment]::GetEnvironmentVariables($where)
        foreach ($k in $all.Keys) { if ($k -ne 'Path' -and -not (Test-Path "env:$k")) { Set-Item "env:$k" $all[$k] } }
    }
    if (-not $env:SDKROOT) { $s = [Environment]::GetEnvironmentVariable('SDKROOT', 'User'); if ($s) { $env:SDKROOT = $s } }
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User') + ";$env:USERPROFILE\.cargo\bin"
}
function HasTools {
    $w = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path $w)) { return $false }
    [bool](& $w -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath)
}
function HasSdk { [bool](Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\Include\*\um\windows.h" -ErrorAction SilentlyContinue) }
function DevMode { (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense -eq 1 }

# Runs a program, keeps all it says in a file, and shows only the end when it fails.
function Step($name, $log, [scriptblock]$work) {
    Write-Host "$name. This can take a while."
    $t = Get-Date
    $global:LASTEXITCODE = 0
    # Through Out-String, or Windows PowerShell wraps every line of a program's second stream as an error of its own.
    & $work 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath "$Out\$log" | ForEach-Object { if ($_ -match 'error|warning: unre|Compiling|Building|\[\d+/\d+\]|passed|failed') { Write-Host "  $($_.Substring(0, [Math]::Min(150, $_.Length)))" } }
    $ok = $LASTEXITCODE -eq 0
    $s = [int]((Get-Date) - $t).TotalSeconds
    Say ("{0}: {1}, {2} s" -f $name, $(if ($ok) { 'ok' } else { 'FAILED' }), $s)
    if (-not $ok) {
        $lines = @(Get-Content "$Out\$log" -ErrorAction SilentlyContinue)
        $bad = @($lines | Where-Object { $_ -match 'error[:\[ ]|fatal|failed at|recorded an issue' } | Select-Object -Unique -First 60)
        $(if ($bad.Count) { $bad } else { $lines | Select-Object -Last 40 }) | ForEach-Object { Say "    $_" }
    }
    return $ok
}

function Look {
    $os = Get-CimInstance Win32_OperatingSystem; $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $free = [Math]::Round((Get-PSDrive C).Free / 1GB)
    Say "Windows: $($os.Caption) $($os.BuildNumber)"
    Say "Processor: $($cpu.Name.Trim()), $($cpu.NumberOfLogicalProcessors) threads"
    Say "Memory: $([Math]::Round($os.TotalVisibleMemorySize / 1MB)) GB. Free on C: $free GB"
    $script:Missing = @()
    if (-not (Have git)) { $script:Missing += 'Git' }
    if (-not ((HasTools) -and (HasSdk))) { $script:Missing += 'Visual Studio 2022 Community, only its C++ tools and the Windows SDK (several GB)' }
    if (-not (Have swift)) { $script:Missing += 'Swift (from swift.org)' }
    if (-not (Have cargo)) { $script:Missing += 'Rust (from rustup.rs)' }
    Say "Developer Mode: $(if (DevMode) { 'on' } else { 'off' })"
    Say "Missing: $(if ($script:Missing.Count) { $script:Missing -join '; ' } else { 'nothing' })"
    return $free
}

function Install {
    if (-not (Have winget)) { Say 'winget is missing. Install "App Installer" from the Microsoft Store, then run this again.'; return $false }
    Write-Host ''
    Write-Host 'To build Sheaf, this PC needs:' -ForegroundColor Yellow
    $script:Missing | ForEach-Object { Write-Host "  - $_" }
    Write-Host 'They come from their makers through winget, and agreeing here also accepts their licences.'
    Write-Host 'Windows may ask for permission once or twice. You can remove them later in Settings > Apps.'
    if ((Read-Host 'Install them now? (y/n)') -ne 'y') { Say 'Nothing was installed.'; return $false }
    $agree = '--exact', '--source', 'winget', '--accept-package-agreements', '--accept-source-agreements'
    if (-not (Have git)) { winget install --id Git.Git @agree | Out-Host }
    if (-not ((HasTools) -and (HasSdk))) {
        winget install --id Microsoft.VisualStudio.2022.Community --force @agree --override '--passive --wait --norestart --add Microsoft.VisualStudio.Component.VC.Tools.x86.x64 --add Microsoft.VisualStudio.Component.Windows11SDK.22621' | Out-Host
    }
    if (-not (Have swift)) { winget install --id Swift.Toolchain @agree | Out-Host }
    if (-not (Have cargo)) { winget install --id Rustlang.Rustup @agree | Out-Host }
    Fresh
    if (Have rustup) { rustup default stable-x86_64-pc-windows-msvc 2>&1 | Out-Host }
    return $true
}

# The newest code that was sent: beside this script, in Downloads, or in C:\sheaf\in.
function Newest {
    $places = @("$In\*.bundle", "$Here\sheaf-windows*.bundle", "$env:USERPROFILE\Downloads\sheaf-windows*.bundle")
    Get-ChildItem $places -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Code($bundle) {
    if (-not (Test-Path "$Src\.git")) { git init -q $Src | Out-Host }
    git -C $Src config core.autocrlf false; git -C $Src config core.longpaths true
    git -C $Src fetch -q $bundle.FullName '+refs/heads/win-try:refs/heads/sent' | Out-Host
    if ($LASTEXITCODE -ne 0) { Say 'The code could not be unpacked.'; return $false }
    git -C $Src checkout -q -f --detach sent | Out-Host
    Say "Code: $(git -C $Src log -1 --format='%h %s')"
    return $true
}

# The reader for PDFs. It is asked for once; the answer is kept in C:\sheaf\tools.
$Pdf = "$Base\tools\pdfium.dll"
function Reader {
    if ((Test-Path $Pdf) -or (Test-Path "$Base\tools\no-pdfium.txt")) { return }
    New-Item -ItemType Directory "$Base\tools" -Force | Out-Null
    Write-Host ''
    Write-Host 'To read PDFs, Sheaf needs PDFium, the free reader inside Chrome (4 MB).' -ForegroundColor Yellow
    Write-Host 'It comes from github.com/bblanchon/pdfium-binaries and is checked before it is used.'
    Write-Host 'Download it now? Press y or n. With no answer in a minute, it is asked again next time.'
    $said = ''
    try {
        while ([Console]::KeyAvailable) { [Console]::ReadKey($true) | Out-Null }
        $until = (Get-Date).AddSeconds(60)
        while ($said -notin 'y', 'n' -and (Get-Date) -lt $until) { if ([Console]::KeyAvailable) { $said = "$([Console]::ReadKey($true).KeyChar)".ToLower() } else { Start-Sleep -Milliseconds 200 } }
    } catch { $said = Read-Host }
    if ($said -notin 'y', 'n') { Say 'PDFs: not read yet, nobody answered about PDFium'; return }
    if ($said -eq 'n') { Set-Content "$Base\tools\no-pdfium.txt" 'Delete this file to be asked again.'; Say 'PDFs: not read, PDFium was not downloaded'; return }
    $tgz = "$Base\tools\pdfium.tgz"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        (New-Object Net.WebClient).DownloadFile('https://github.com/bblanchon/pdfium-binaries/releases/download/chromium%2F8244/pdfium-win-x64.tgz', $tgz)
    } catch { Say "PDFium could not be downloaded: $($_.Exception.Message)"; return }
    if ((Get-FileHash $tgz -Algorithm SHA256).Hash -ne '10b05c6add7e0cdc5d675321b794215356c3ec48bff410c673d62a83538b798b') { Remove-Item $tgz; Say 'PDFium was not the file it should be, so it was deleted.'; return }
    tar -xzf $tgz -C "$Base\tools" bin/pdfium.dll LICENSE | Out-Host
    Move-Item "$Base\tools\bin\pdfium.dll" $Pdf -Force
    Remove-Item $tgz, "$Base\tools\bin" -Recurse -Force
    Say 'PDFs: PDFium is here'
}

# How long a folder takes, on made-up texts only.
function Speed($cli) {
    $tmp = Join-Path $Base 'speed'; Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory "$tmp\thousand" -Force | Out-Null
    $files = @(Get-ChildItem "$Src\Fixtures\unseen-1", "$Src\Fixtures\unseen-2", "$Src\Fixtures\blind-folder", "$Src\Fixtures\holdout", "$Src\Fixtures\golden-folder" -File | Where-Object { $_.Extension -in '.txt', '.md', '.csv' })
    if (-not $files.Count) { Say 'Speed: the sample files are missing.'; return }
    $plain = New-Object Text.UTF8Encoding $false
    for ($i = 0; $i -lt 1000; $i++) {
        $f = $files[$i % $files.Count]
        [IO.File]::WriteAllText(("$tmp\thousand\{0:0000} {1}" -f $i, $f.Name), [IO.File]::ReadAllText($f.FullName) + "`nCopy number $i of this page.`n", $plain)
    }
    $env:SHEAF_NAMER = 'keywords'; $env:SHEAF_NO_VISION = '1'
    Push-Location $Src
    foreach ($one in @(@('64 mixed files', "$Src\Fixtures\golden-folder"), @('1,000 texts', "$tmp\thousand"))) {
        $db = "$tmp\$([Guid]::NewGuid().ToString('N')).sqlite"
        & $cli --db $db add-root $one[1] | Out-Null; $a = $LASTEXITCODE
        $scan = (Measure-Command { & $cli --db $db scan | Out-Null }).TotalSeconds; $b = $LASTEXITCODE
        $read = (Measure-Command { & $cli --db $db index | Out-File "$Out\index.txt" -Encoding UTF8 }).TotalSeconds; $c = $LASTEXITCODE
        Say ("Speed, {0}: looking {1:n1} s, reading and sorting {2:n1} s (exit {3}/{4}/{5})" -f $one[0], $scan, $read, $a, $b, $c)
        & $cli --db $db status 2>&1 | Select-Object -First 12 | ForEach-Object { Say "    $_" }
    }
    if ((git log -1 --format=%B | Out-String) -match '\[bench\]') { Bench $cli "$tmp\thousand" }
    Pop-Location
    Remove-Item env:SHEAF_NAMER, env:SHEAF_NO_VISION
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# Where the time goes, and whether a quicker way of reading still finds the same collections. Made-up files only; the results lie in C:\sheaf\out\bench.
function Bench($cli, $thousand) {
    $to = "$Out\bench"; Remove-Item $to -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory $to -Force | Out-Null
    & $cli --db "$tmp\pace.sqlite" reader-pace $thousand 2>&1 | Out-File "$to\pace.txt" -Encoding UTF8
    $env:SHEAF_TIMES = '1'
    "starting and stopping: $((1..5 | ForEach-Object { [int](Measure-Command { & $cli --db "$tmp\pace.sqlite" status }).TotalMilliseconds }) -join ', ') ms" | Out-File "$to\start.txt" -Encoding UTF8
    # As in the app: Windows reads the words in pictures.
    Remove-Item env:SHEAF_NO_VISION -ErrorAction SilentlyContinue; $env:SHEAF_EYES = "$Src\windows\shell\target\release\sheaf.exe"
    foreach ($one in @(@('mixed', "$Src\Fixtures\golden-folder"), @('thousand', $thousand))) {
        $db = "$tmp\t-$($one[0]).sqlite"
        & $cli --db $db add-root $one[1] | Out-Null; & $cli --db $db scan | Out-Null
        & $cli --db $db index 2>&1 | Out-File "$to\times-$($one[0]).txt" -Encoding UTF8
        & $cli --db $db search-eval "$Src\bench\golden\golden.json" 2>&1 | Out-File "$to\search-$($one[0]).txt" -Encoding UTF8
    }
    # How many files, and how many pictures, are best read at once on this PC.
    foreach ($many in @(@(3, 1), @(3, 3), @(4, 3), @(4, 4), @(6, 4), @(6, 6))) {
        $env:SHEAF_READERS = $many[0]; $env:SHEAF_EYES_MANY = $many[1]; $db = "$tmp\r-$($many -join '-').sqlite"
        & $cli --db $db add-root "$Src\Fixtures\golden-folder" | Out-Null; & $cli --db $db scan | Out-Null
        $t = (Measure-Command { & $cli --db $db index | Out-Null }).TotalMilliseconds
        "$($many[0]) files, $($many[1]) pictures at once: $([int]$t) ms" | Out-File "$to\readers.txt" -Append -Encoding UTF8
    }
    Remove-Item env:SHEAF_TIMES, env:SHEAF_READERS, env:SHEAF_EYES_MANY
    foreach ($set in @(@('golden', 'golden-folder'), @('holdout', 'holdout'), @('blind', 'blind-folder'), @('unseen-1', 'unseen-1'), @('unseen-2', 'unseen-2'))) {
        foreach ($way in '0', '3') {
            $env:SHEAF_READER_WAY = $way; $db = "$to\$($set[0])-$way.sqlite"
            & $cli --db $db add-root "$Src\Fixtures\$($set[1])" | Out-Null; & $cli --db $db scan | Out-Null; & $cli --db $db index | Out-Null
            & $cli --db $db search-eval "$Src\bench\golden\$($set[0]).json" 2>&1 | Out-File "$to\$($set[0])-$way.txt" -Encoding UTF8
        }
    }
    Remove-Item env:SHEAF_READER_WAY, env:SHEAF_EYES; $env:SHEAF_NO_VISION = '1'
    if ((git log -1 --format=%B | Out-String) -match '\[big\]') {
        # Ten thousand files, to see that nothing grows out of hand.
        New-Item -ItemType Directory "$tmp\many" -Force | Out-Null
        for ($k = 0; $k -lt 10; $k++) { New-Item -ItemType Directory "$tmp\many\$k" -Force | Out-Null; foreach ($f in Get-ChildItem $thousand -File) { [IO.File]::WriteAllText("$tmp\many\$k\$($f.Name)", [IO.File]::ReadAllText($f.FullName) + "Part $k.`n", $plain) } }
        $env:SHEAF_TIMES = '1'; $db = "$tmp\many.sqlite"; & $cli --db $db add-root "$tmp\many" | Out-Null
        $scan = (Measure-Command { & $cli --db $db scan | Out-Null }).TotalSeconds
        $p = Start-Process $cli "--db $db index" -NoNewWindow -PassThru -RedirectStandardOutput "$to\many.txt"; $h = $p.Handle; $most = 0
        while (-not $p.HasExited) { Start-Sleep -Milliseconds 500; $p.Refresh(); try { $most = [Math]::Max($most, $p.WorkingSet64) } catch { } }
        $again = (Measure-Command { & $cli --db $db scan | Out-Null }).TotalSeconds
        Say ("    10,000 files: looking {0:n1} s, reading and sorting {1:n1} s, at most {2:n0} MB, looking again {3:n1} s, library {4:n0} MB" -f $scan, ($p.ExitTime - $p.StartTime).TotalSeconds, ($most / 1MB), $again, ((Get-Item $db).Length / 1MB))
        Remove-Item env:SHEAF_TIMES
    }
    Say '    The benchmarks are in C:\sheaf\out\bench'
}

# Unpacks the code and lets the script that came with it do the rest, so that the steps are always those of that code.
function Build($bundle) {
    Set-Content -Path $Result -Value "Sheaf on Windows, $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -Encoding UTF8
    Look | Out-Null
    if (-not (Code $bundle)) { return }
    if ($Do -ne 'watch') { powershell -NoProfile -ExecutionPolicy Bypass -File "$Src\windows\build.ps1" round | Out-Host; return }
    # Nobody may be there to help a round that hangs, so it gets an hour and a quarter. A file called "stop" in C:\sheaf\in ends it sooner.
    $stop = "$In\stop"; Remove-Item $stop -ErrorAction SilentlyContinue
    $p = Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$Src\windows\build.ps1", 'round' -NoNewWindow -PassThru
    $until = (Get-Date).AddMinutes(75)
    while (-not $p.HasExited) {
        Start-Sleep 2
        if ((Test-Path $stop) -or (Get-Date) -gt $until) {
            # Only this round and what it started.
            taskkill /T /F /PID $p.Id 2>&1 | Out-Null
            Remove-Item $stop -ErrorAction SilentlyContinue
            Start-Sleep 2; Say 'This round was stopped.'; break
        }
    }
}

# While this waits for newer code, the PC does not go to sleep. No setting is changed, and it ends with this window.
function StayAwake {
    try {
        Add-Type -Namespace Sheaf -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);'
        $on = [Sheaf.Power]::SetThreadExecutionState([uint32]2147483649)     # go on until told otherwise, the computer is needed; the screen may go dark
        Write-Host $(if ($on) { 'The PC stays awake while this window is open. Leave it plugged in, with the lid open.' } else { 'Windows may still put the PC to sleep.' }) -ForegroundColor Green
    } catch { Write-Host 'Windows may still put the PC to sleep.' -ForegroundColor Yellow }
}

function Round {
    Say "Swift: $((swift --version 2>&1 | Out-String).Trim() -replace '\s+', ' ')"
    Say "Rust: $(cargo --version)"
    if (Test-Path $Pdf) { $env:SHEAF_PDFIUM = $Pdf; Say 'PDFs: PDFium is here' }
    Push-Location $Src
    # The tests come first: they are quick to build. The fast build takes minutes, so it waits until they pass or a commit says [speed].
    $fine = Step 'The tests' 'tests.txt' { swift test }
    # Windows can hold on to a file that was only just built, and then not one test starts. That is no answer, so they are asked again.
    $held = { $t = Get-Content "$Out\tests.txt"; ($t | Select-String 'database is locked' -Quiet) -or (($t | Select-String 'Build complete' -Quiet) -and -not ($t | Select-String 'Test run with' -Quiet)) }
    if (-not $fine -and (& $held)) { Start-Sleep 20; $fine = Step 'The tests, once more' 'tests.txt' { swift test } }
    $count = Get-Content "$Out\tests.txt" -ErrorAction SilentlyContinue | Select-String 'Test run with' | Select-Object -Last 1
    if ($count) { Say "    $count" }
    Pop-Location
    Push-Location "$Src\windows\shell"
    # A Sheaf that is open, or waiting in the corner of the taskbar, would keep the new one from being written.
    $old = "$Src\windows\shell\target\release\sheaf.exe"
    if (Test-Path $old) { Start-Process $old '--quit' -WindowStyle Hidden; Start-Sleep 3; Get-Process sheaf, sheaf-cli -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Src\*" } | Stop-Process -Force -ErrorAction SilentlyContinue }
    $shell = Step 'The window builds' 'window.txt' { cargo build --release }
    Pop-Location
    Push-Location $Src
    if (-not $fine -and (git log -1 --format=%B | Out-String) -notmatch '\[speed\]') { Say 'The fast build waits for the tests.'; Pop-Location; Reader; Say 'done'; return }
    $core = Step 'The core builds' 'core.txt' { swift build -c release --product sheaf-cli -Xswiftc -num-threads -Xswiftc 6 }
    $cli = "$Src\.build\release\sheaf-cli.exe"
    if ($core) {
        if (-not (Test-Path $cli)) { $cli = Join-Path (swift build -c release --show-bin-path) 'sheaf-cli.exe' }
        Speed $cli
    }
    Pop-Location
    if ($core -and $shell) {
        Set-Content "$Base\core.path" $cli -Encoding UTF8; Say 'To open it, run this script again with the word: open'
        $said = git -C $Src log -1 --format=%B | Out-String
        # Each in a PowerShell of its own, so that what one changes does not reach the next.
        if ($said -match '\[pack\]') { Step 'The installer' 'pack.txt' { powershell -NoProfile -ExecutionPolicy Bypass -File "$Src\windows\pack.ps1" } | Out-Null; Get-Content "$Out\pack.txt" | Select-String '^(In the folder|By itself|Kinds of file|Installer|Sheaf-)' | ForEach-Object { Say "    $_" } }
        if ($said -match '\[store\]') { Step 'The package for the Store' 'store.txt' { powershell -NoProfile -ExecutionPolicy Bypass -File "$Src\windows\store.ps1" } | Out-Null; Get-Content "$Out\store.txt" | Select-String '^Store:' | ForEach-Object { Say "    $_" } }
        if ($said -match '\[look\]') { Step 'A walk through the window' 'look.txt' { powershell -NoProfile -ExecutionPolicy Bypass -File "$Src\windows\look.ps1" } | Out-Null; Get-Content "$Out\look.txt" | Select-String 'FAILED|trouble|pictures' | ForEach-Object { Say "    $_" } }
    }
    Reader
    Say 'done'
    Write-Host "`nThe result is in $Result" -ForegroundColor Green
}

Fresh
if ($Do -eq 'open') {
    $app = "$Src\windows\shell\target\release\sheaf.exe"
    if (-not ((Test-Path $app) -and (Test-Path "$Base\core.path"))) { Write-Host 'There is no window yet. Build it first.'; exit 1 }
    # The core finds its reader beside the code, so it is started from there.
    if (Test-Path $Pdf) { $env:SHEAF_PDFIUM = $Pdf }
    $env:SHEAF_SAMPLE = "$Src\Resources\Sample\Sample Files"
    $env:SHEAF_CORE = (Get-Content "$Base\core.path" -Encoding UTF8 | Select-Object -First 1)
    Start-Process $app -WorkingDirectory $Src
    exit 0
}
if ($Do -eq 'check') { Look | Out-Null; exit 0 }
if ($Do -eq 'round') { Round; exit 0 }

New-Item -ItemType Directory $Base, $Out, $In -Force | Out-Null
Set-Content -Path $Result -Value "Sheaf on Windows, $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -Encoding UTF8
if (-not [Environment]::Is64BitOperatingSystem) { Say 'This PC is not 64-bit.'; exit 1 }
$free = Look
if ($script:Missing.Count) {
    if ($free -lt 25) { Say 'There should be at least 25 GB free on C: for the tools and the build.'; exit 1 }
    if (-not (Install)) { exit 1 }
    Look | Out-Null
    if ($script:Missing.Count) { Say 'Something is still missing. Restart the PC and run this again.'; exit 1 }
}
if (-not (DevMode)) {
    Say 'Swift needs Developer Mode, a Windows setting that only you should turn on.'
    Write-Host 'Settings opens now. Turn on "Developer Mode", then come back and press Enter.' -ForegroundColor Yellow
    Start-Process 'ms-settings:developers'
    Read-Host | Out-Null
    if (-not (DevMode)) { Say 'Developer Mode is still off, so the build may stop.' }
}
$b = Newest
if (-not $b) { Say 'sheaf-windows.bundle is missing. Put it beside this script.'; exit 1 }
if ($Do -eq 'watch') { StayAwake }
Build $b
if ($Do -eq 'watch') {
    Write-Host 'Waiting for newer code. Control C stops it.'
    $last = $b.LastWriteTime
    while ($true) {
        Start-Sleep 5
        $n = Newest
        if ($n -and $n.LastWriteTime -gt $last) { Start-Sleep 2; $last = $n.LastWriteTime; Build $n; Write-Host 'Waiting for newer code. Control C stops it.' }
    }
}
