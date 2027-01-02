# Opens the built Sheaf with its made-up sample library, goes through every screen as a person would, and keeps a picture of each in
# C:\sheaf\out\look. Only the page inside Sheaf's own window is pictured, never the desktop. build.ps1 starts it for a commit that says [look].
# It talks to the window the way a browser's developer tools do, through a door on this computer that is open only for the test.
# store.ps1 gives it another Sheaf to walk through, the packed one, with the folder its library lies in, and another folder for the pictures.
param($App = '', $Library = '', $To = '')
$ErrorActionPreference = 'Stop'
$Base = 'C:\sheaf'; $Src = "$Base\src"; $Port = 9377
if (-not $To) { $To = "$Base\out\look" }; if (-not $Library) { $Library = "$env:LOCALAPPDATA\app.sheaf.windows" }
Remove-Item $To -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory $To -Force | Out-Null
$packed = [bool]$App; if (-not $packed) { $app = "$Base\pack\Sheaf\sheaf.exe" }
if (-not $packed -and -not (Test-Path $app)) {
    $app = "$Src\windows\shell\target\release\sheaf.exe"
    $env:SHEAF_CORE = Get-Content "$Base\core.path" -Encoding UTF8 -First 1
    $env:SHEAF_SAMPLE = "$Src\Resources\Sample\Sample Files"
    if (Test-Path "$Base\tools\pdfium.dll") { $env:SHEAF_PDFIUM = "$Base\tools\pdfium.dll" }
}
Remove-Item env:SHEAF_NAMER, env:SHEAF_NO_VISION -ErrorAction SilentlyContinue
$env:SHEAF_LOOK_PORT = "$Port"
$env:WEBVIEW2_USER_DATA_FOLDER = "$To-web"; Remove-Item $env:WEBVIEW2_USER_DATA_FOLDER -Recurse -Force -ErrorAction SilentlyContinue
$t0 = Get-Date
$p = Start-Process $app '--sample' -WorkingDirectory $Src -PassThru
$script:n = 0; $script:errors = @(); $none = [Threading.CancellationToken]::None
function Send($method, $params = @{}) {
    $script:n++; $id = $script:n
    $b = [Text.Encoding]::UTF8.GetBytes((@{ id = $id; method = $method; params = $params } | ConvertTo-Json -Depth 8 -Compress))
    [void]$ws.SendAsync((New-Object 'ArraySegment[byte]' (, $b)), 'Text', $true, $none).Wait(20000)
    while ($true) {
        $all = New-Object IO.MemoryStream; $room = New-Object byte[] 65536
        do { $r = $ws.ReceiveAsync((New-Object 'ArraySegment[byte]' (, $room)), $none); if (-not $r.Wait(60000)) { throw "No answer to $method" }; $all.Write($room, 0, $r.Result.Count) } until ($r.Result.EndOfMessage)
        $text = [Text.Encoding]::UTF8.GetString($all.ToArray())
        if ($text -match '"method":"Runtime.exceptionThrown"' -or ($text -match '"method":"Log.entryAdded"' -and $text -match '"level":"error"')) { $script:errors += $text.Substring(0, [Math]::Min(700, $text.Length)) }
        if ($text -match "^\{`"id`":$id[,}]") { return $text }
    }
}
function Ask($js) { Add-Type -AssemblyName System.Web.Extensions; $o = (New-Object Web.Script.Serialization.JavaScriptSerializer -Property @{ MaxJsonLength = 2000000000 }).DeserializeObject((Send 'Runtime.evaluate' @{ expression = $js; awaitPromise = $true; returnByValue = $true })); if ($o['result']['exceptionDetails']) { throw "$js : $($o['result']['exceptionDetails']['exception']['description'])" }; $o['result']['result']['value'] }
function Shot($name) { $s = Send 'Page.captureScreenshot' @{ format = 'jpeg'; quality = 82 }; if ($s -match '"data":"([^"]+)"') { [IO.File]::WriteAllBytes("$To\$name.jpg", [Convert]::FromBase64String($Matches[1])) } }
$bad = 0
function Do-It($name, $js, $wait = 700) {
    $before = $script:errors.Count; $t = Get-Date
    try { $said = Ask $js; $ms = [int]((Get-Date) - $t).TotalMilliseconds; Start-Sleep -Milliseconds $wait; Shot $name; $note = Ask "document.querySelector('#note')?.innerText||''"; Write-Host "$name : $ms ms. $said $(if ($note) { "Note: $note" })" }
    catch { $script:bad++; Write-Host "$name FAILED: $($_.Exception.Message)" }
    if ($script:errors.Count -gt $before) { Write-Host "  trouble in $name" }
}
try {
    $page = $null
    for ($i = 0; $i -lt 40 -and -not $page; $i++) { Start-Sleep -Milliseconds 250; try { $page = (Invoke-RestMethod "http://127.0.0.1:$Port/json" -TimeoutSec 3) | Where-Object { $_.type -eq 'page' -and $_.url -and $_.url -notmatch 'panel|blank' } | Select-Object -First 1 } catch { } }
    if (-not $page) { throw "The window did not open. Running: $(-not $p.HasExited). Door: $(Get-Content "$($env:WEBVIEW2_USER_DATA_FOLDER)\EBWebView\DevToolsActivePort" -ErrorAction SilentlyContinue)" }
    $ws = New-Object Net.WebSockets.ClientWebSocket
    if (-not $ws.ConnectAsync([Uri]$page.webSocketDebuggerUrl, $none).Wait(15000)) { throw 'The window does not answer.' }
    [void](Send 'Runtime.enable'); [void](Send 'Log.enable'); [void](Send 'Page.enable')
    Write-Host "The window was there after $([int]((Get-Date) - $t0).TotalMilliseconds) ms"
    # When each part of the first reading began, in ms since the page was there.
    [void](Ask "window.__when=[];core.hear(m=>{const l=__when.at(-1),t=Math.round(performance.now());if(m.event&&(!l||l[0]!==m.event))__when.push([m.event,t,t]);else if(l)l[2]=t});1")
    Do-It '01-welcome' "document.querySelector('#welcome')?.innerText.split('\n')[0]" 300
    for ($i = 0; $i -lt 120; $i++) { if (Ask "state.collections.length>0&&!reading&&state.files>0") { break }; Start-Sleep -Milliseconds 500 }
    Write-Host "The sample was read after $([int]((Get-Date) - $t0).TotalMilliseconds) ms: $(Ask "state.files+' files, '+state.collections.length+' collections: '+state.collections.map(c=>c.name+' '+c.files).join(', ')")"
    Write-Host "Steps: $(Ask "__when.map(([n,a,b])=>n+' '+a+(b>a?'-'+b:'')).join(', ')+', now '+Math.round(performance.now())")"
    Do-It '02-first-books' "1" 2500
    Do-It '03-overview' "document.querySelector('#welcome')?.close();document.querySelector('#welcome')?.remove();kept.set('onboarded',true);go({to:'overview'})"
    Do-It '04-shelf' "document.querySelector('#note')?.replaceChildren();go({to:'shelf'})"
    Do-It '05-book' "go({to:'book',id:state.collections[0].id})" 1200
    Do-It '06-beside' "select(rowsNow()[0].file);rowsNow().length+' rows'" 1200
    Do-It '07-look' "look(rowsNow()[0].file)" 1500
    Do-It '08-look-next' "document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',bubbles:true}));document.querySelector('dialog.ql header b')?.innerText" 1200
    Do-It '09-library' "document.querySelectorAll('dialog').forEach(d=>d.close());go({to:'library'})" 1500
    foreach ($kind in 'pdf', 'docx', 'png', 'jpg', 'xlsx', 'csv', 'md') { Do-It "10-look-$kind" "(async()=>{document.querySelectorAll('dialog').forEach(d=>d.close());const r=await core.ask('search',{text:'.$kind'});const f=(r.files||[]).find(f=>f.name.endsWith('.$kind'));if(!f)return 'none';look(f);return f.name})()" 1500 }
    Do-It '11-people' "document.querySelectorAll('dialog').forEach(d=>d.close());go({to:'people'})"
    Do-It '12-graph' "go({to:'graph'})" 2000
    Do-It '13-canvas' "go({to:'canvas'})" 1500
    Do-It '14-radar' "go({to:'radar'})"
    Do-It '15-organise' "go({to:'organise'})" 2500
    Do-It '16-history' "go({to:'history'})"
    Do-It '17-search' "go({to:'search',text:'rent'})" 1000
    Do-It '18-dispatch' "go({to:'dispatch',text:'visa application'})" 1500
    Do-It '19-settings' "go({to:'settings'})" 1000
    # The folders of this PC are counted, never pictured: in the picture the list shows the sample's own folder.
    Do-It '20-add-folder' "(async()=>{add();await new Promise(r=>setTimeout(r,900));const b=[...document.querySelectorAll('.from button')],n=[];for(const x of b){x.click();await new Promise(r=>setTimeout(r,500));n.push(document.querySelectorAll('.where .file').length)}const w=document.querySelector('.chooser .box');w.value=state.folders[0].path.replaceAll('/','\\');w.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter'}));await new Promise(r=>setTimeout(r,500));document.querySelector('.from').style.visibility='hidden';return n.join(', ')+' lines in the places at the side'})()" 300
    Do-It '21-report' "document.querySelectorAll('dialog').forEach(d=>d.close());problem()" 800
    Do-It '22-better-names' "document.querySelectorAll('dialog').forEach(d=>d.close());betterNames();own.look().then(s=>'built into Windows: '+s)" 800
    Do-It '23-dark' "document.querySelectorAll('dialog').forEach(d=>d.close());go({to:'shelf'})" 300
    [void](Send 'Emulation.setEmulatedMedia' @{ features = @(@{ name = 'prefers-color-scheme'; value = 'dark' }) })
    Do-It '23-dark' "1" 500
    # How quick it feels: each screen ten times, the slowest left out.
    Write-Host "Screens, ms: $(Ask "(async()=>{const o=[];const c=state.collections[0].id;for(const p of [{to:'overview'},{to:'shelf'},{to:'book',id:c},{to:'library'},{to:'people'},{to:'graph'},{to:'radar'},{to:'organise'},{to:'search',text:'rent agreement'}]){const t=[];for(let i=0;i<8;i++){await go({to:'history'});const a=performance.now();await go(p);await new Promise(r=>requestAnimationFrame(()=>setTimeout(r)));t.push(performance.now()-a)}t.sort((a,b)=>a-b);o.push(p.to+' '+Math.round(t[4]))}return o.join(', ')})()")"
    # The part that reads is stopped from outside, as if it had broken. Sheaf starts it again and goes on.
    $mine = Get-CimInstance Win32_Process -Filter "Name='sheaf-cli.exe' AND ParentProcessId=$($p.Id)" | Select-Object -First 1
    if ($mine) { Stop-Process -Id $mine.ProcessId -Force; Start-Sleep 3 }
    Do-It '24-after-a-break' "(async()=>{const s=await core.ask('state');return s.files+' files are still there. '+(document.querySelector('#note')?.innerText||'')})()" 300
    # A library that cannot be opened: Sheaf says so, and starts a new one when it is told to. Only the sample's library is touched.
    $lib = "$Library\Sample\sheaf.sqlite"
    $mine = Get-CimInstance Win32_Process -Filter "Name='sheaf-cli.exe' AND ParentProcessId=$($p.Id)" | Select-Object -First 1
    if ($mine -and (Test-Path $lib)) {
        Stop-Process -Id $mine.ProcessId -Force; Start-Sleep -Milliseconds 300
        foreach ($f in $lib, "$lib-wal") { try { [IO.File]::WriteAllText($f, 'This is not a library.' * 400) } catch { Write-Host "  could not break $f : $($_.Exception.Message)" } }
        Start-Sleep 4
        Do-It '26-broken-library' "document.querySelector('#stopped h2')?.innerText||'no card: '+(document.querySelector('#note')?.innerText||'')" 200
        Do-It '27-fresh' "[...document.querySelectorAll('#stopped .btn')].find(b=>b.innerText==='Start Fresh')?.click();1" 3000
        Do-It '28-after-fresh' "core.ask('state').then(s=>s.files+' files, '+s.folders.length+' folders, welcome: '+(document.querySelector('#welcome h1')?.innerText||'none'))" 300
        Write-Host "  kept beside it: $((Get-ChildItem (Split-Path $lib) -Filter 'sheaf.old-*').Name -join ', ')"
        Get-ChildItem (Split-Path $lib) -Filter 'sheaf.old-*' | Remove-Item -Force -ErrorAction SilentlyContinue
    }
    # The small window that opens from any app.
    Do-It '25-panel' "core.host('panel').then(()=>'asked')" 800
    $c = Get-Process sheaf-cli -ErrorAction SilentlyContinue | Sort-Object StartTime | Select-Object -Last 1
    Write-Host "Memory: window $([int]($p.WorkingSet64 / 1MB)) MB, core $([int]($c.WorkingSet64 / 1MB)) MB, core at most $([int]($c.PeakWorkingSet64 / 1MB)) MB"
} catch { $bad++; Write-Host "FAILED: $($_.Exception.Message)" }
finally {
    # Only the Sheaf that this script opened, and what belongs to it.
    if (-not $p.HasExited) { taskkill /T /F /PID $p.Id 2>&1 | Out-Null }
    $errors | Select-Object -Unique | Out-File "$To\errors.txt" -Encoding UTF8
    Start-Sleep 2; Remove-Item $env:WEBVIEW2_USER_DATA_FOLDER -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "$((Get-ChildItem $To -Filter *.jpg).Count) pictures, $($errors.Count) troubles"
if ($bad -or $errors.Count) { exit 1 }
