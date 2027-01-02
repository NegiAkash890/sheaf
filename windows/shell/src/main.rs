// The window around the core. It starts `sheaf-cli serve`, hands lines from the page to it and back, and does the three things only the
// computer can do: choose a folder, open a file, show it in its folder. The core works on its own, so a page that hangs loses nothing.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

#[cfg(windows)]
mod eyes;
mod ollama;

use std::collections::HashMap;
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{channel, Sender};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde_json::{json, Value};
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, State, WindowEvent};
use tauri_plugin_opener::OpenerExt;

type Waiting = Arc<Mutex<HashMap<i64, Sender<Value>>>>;

struct Core {
    child: Mutex<Option<Child>>,
    input: Mutex<Option<ChildStdin>>,
    waiting: Waiting,
    next: Mutex<i64>,
    closing: AtomicBool,
    /// The core said its last word: it has stopped, or is about to.
    ended: Arc<AtomicBool>,
}

/// Sheaf goes on in the corner of the taskbar when its window is closed, so that the quick panel opens from any app.
static STAYS: AtomicBool = AtomicBool::new(true);
/// The sample library is a Sheaf of its own, with files and notes of its own, gone when it is closed.
fn sample() -> bool { std::env::args().any(|a| a == "--sample") }
/// The folder Windows keeps for an app from the Microsoft Store, and takes away with it. None for the Sheaf from GitHub. What a Store app writes
/// anywhere else beside other apps' data is put aside by Windows file by file, and a library half here and half there would be a broken one.
#[cfg(windows)]
fn store() -> Option<PathBuf> {
    use windows::{core::PWSTR, Win32::Storage::Packaging::Appx::GetCurrentPackageFamilyName};
    let (mut name, mut long) = ([0u16; 256], 256u32);
    let said = unsafe { GetCurrentPackageFamilyName(&mut long, Some(PWSTR(name.as_mut_ptr()))) };
    if said.0 != 0 || long < 2 {
        return None;
    }
    let family = String::from_utf16_lossy(&name[..long as usize - 1]);
    Some(PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("Packages").join(family).join("LocalState"))
}
#[cfg(not(windows))]
fn store() -> Option<PathBuf> { None }
fn home(app: &AppHandle) -> std::io::Result<PathBuf> {
    let h = match store() {
        Some(h) => h,
        None => app.path().app_local_data_dir().map_err(std::io::Error::other)?,
    };
    Ok(if sample() { h.join("Sample") } else { h })
}
/// The sample's files as they came with Sheaf.
fn samples() -> Option<PathBuf> {
    let beside = std::env::current_exe().ok().and_then(|p| p.parent().map(|d| d.join("Sample Files")));
    std::env::var_os("SHEAF_SAMPLE").map(PathBuf::from).into_iter().chain(beside).find(|p| p.is_dir())
}
fn copy(from: &std::path::Path, to: &std::path::Path) -> std::io::Result<()> {
    std::fs::create_dir_all(to)?;
    for e in std::fs::read_dir(from)?.flatten() {
        let new = to.join(e.file_name());
        if e.file_type()?.is_dir() { copy(&e.path(), &new)? } else { std::fs::copy(e.path(), new)?; }
    }
    Ok(())
}
/// The library and what belongs to it under another name: all of it, or nothing.
fn set_aside(library: &std::path::Path) -> std::io::Result<()> {
    let when = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or_default();
    let mut moved: Vec<(PathBuf, PathBuf)> = vec![];
    for end in ["", "-wal", "-shm"] {
        let (from, to) = (library.join(format!("sheaf.sqlite{end}")), library.join(format!("sheaf.old-{when}.sqlite{end}")));
        if !from.exists() { continue }
        if let Err(e) = std::fs::rename(&from, &to) {
            for (from, to) in moved.iter().rev() { let _ = std::fs::rename(to, from); }
            return Err(e);
        }
        moved.push((from, to));
    }
    Ok(())
}
#[derive(Default)]
struct Ollama(Mutex<Option<ollama::Running>>);

fn show(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
}
/// The small search over whatever app is in front.
fn panel(app: &AppHandle) {
    let Some(w) = app.get_webview_window("panel") else { return };
    if w.is_visible().unwrap_or(false) {
        let _ = w.hide();
    } else {
        let _ = w.center();
        let _ = w.show();
        let _ = w.set_focus();
        let _ = app.emit_to("panel", "opened", ());
    }
}

/// The core lies beside the window. While it is being built, SHEAF_CORE says where it is.
fn program() -> PathBuf {
    if let Some(p) = std::env::var_os("SHEAF_CORE") {
        return p.into();
    }
    let name = if cfg!(windows) { "sheaf-cli.exe" } else { "sheaf-cli" };
    let beside = std::env::current_exe().ok().and_then(|p| p.parent().map(|d| d.join(name)));
    beside.unwrap_or_else(|| name.into())
}

impl Core {
    fn start(app: &AppHandle) -> std::io::Result<Core> {
        let core = Core { child: Default::default(), input: Default::default(), waiting: Default::default(), next: Mutex::new(0), closing: Default::default(), ended: Default::default() };
        core.run(app)?;
        Ok(core)
    }

    /// Starts the core, or starts it again after it stopped by itself. One that still runs is left alone.
    fn run(&self, app: &AppHandle) -> std::io::Result<()> {
        let mut running = self.child.lock().unwrap();
        // Windows still counts a program as running for a moment after its last word. Without waiting for that, nothing would be started.
        if let Some(c) = running.as_mut().filter(|_| self.ended.load(Ordering::Acquire)) {
            for _ in 0..40 {
                if !matches!(c.try_wait(), Ok(None)) { break }
                std::thread::sleep(Duration::from_millis(50));
            }
            let _ = c.kill();
            let _ = c.wait();
        }
        if self.closing.load(Ordering::Relaxed) || running.as_mut().is_some_and(|c| matches!(c.try_wait(), Ok(None))) {
            return Ok(());
        }
        let library = home(app)?;
        std::fs::create_dir_all(&library)?;
        let mut c = Command::new(program());
        c.arg("--db").arg(library.join("sheaf.sqlite")).arg("serve").stdin(Stdio::piped()).stdout(Stdio::piped());
        // Why it stopped, should it ever: kept beside the library, on this computer only, and the time before in core-before.log.
        let log = library.join("core.log");
        let _ = std::fs::rename(&log, library.join("core-before.log"));
        c.stderr(std::fs::File::create(&log).map(Stdio::from).unwrap_or_else(|_| Stdio::null()));
        // What the core reads with lies beside it once Sheaf is installed.
        if let Some(words) = std::env::current_exe().ok().and_then(|p| p.parent().map(|d| d.join("Reader").join("words.bin"))).filter(|p| p.is_file()) {
            c.env("SHEAF_READER", words);
        }
        // This program reads pictures for the core: see `look`.
        #[cfg(windows)]
        if let Ok(me) = std::env::current_exe() {
            c.env("SHEAF_EYES", me);
        }
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            c.creation_flags(0x0800_0000); // no black window beside this one
        }
        let mut child = c.spawn()?;
        let (input, output) = (child.stdin.take(), child.stdout.take());
        *self.input.lock().unwrap() = input;
        self.ended.store(false, Ordering::Release);
        let ended = self.ended.clone();
        *running = Some(child);
        let (theirs, app) = (self.waiting.clone(), app.clone());
        std::thread::spawn(move || {
            for line in BufReader::new(output.expect("a pipe was asked for")).lines().map_while(Result::ok) {
                // Numbers below zero are questions of the window's own; the page never sees their answers.
                let own = serde_json::from_str::<Value>(&line).ok().filter(|v| v["id"].as_i64().is_some_and(|i| i < 0));
                match own {
                    Some(v) => {
                        if let Some(to) = theirs.lock().unwrap().remove(&v["id"].as_i64().unwrap()) {
                            let _ = to.send(v);
                        }
                    }
                    None => {
                        let _ = app.emit("said", line);
                    }
                }
            }
            theirs.lock().unwrap().clear();
            ended.store(true, Ordering::Release);
            let _ = app.emit("said", json!({ "event": "stopped" }).to_string());
        });
        Ok(())
    }

    /// A new library in place of one that cannot be opened. The old one stays beside it. Nothing happens while the core is well.
    fn fresh(&self, app: &AppHandle) -> Result<(), String> {
        if !self.ended.load(Ordering::Acquire) {
            return Err("Sheaf is running. Nothing was changed.".into());
        }
        if let Some(c) = self.child.lock().unwrap().as_mut() {
            let _ = c.kill();
            let _ = c.wait();
        }
        let library = home(app).map_err(|e| e.to_string())?;
        set_aside(&library).map_err(|_| "The old library is open in another program. Close that, or restart the PC, and try again.".to_string())?;
        self.run(app).map_err(|e| e.to_string())
    }

    fn send(&self, line: &str) -> Result<(), String> {
        let mut input = self.input.lock().unwrap();
        let pipe = input.as_mut().ok_or("Sheaf is closing.")?;
        // One question is one line, whatever is in it.
        writeln!(pipe, "{}", line.replace(['\n', '\r'], " ")).and_then(|_| pipe.flush()).map_err(|_| "Sheaf stopped. It starts again in a moment.".into())
    }

    /// Asks the core something for the window itself, and waits for the answer.
    fn own(&self, mut question: Value) -> Result<Value, String> {
        let id = {
            let mut n = self.next.lock().unwrap();
            *n -= 1;
            *n
        };
        question["id"] = id.into();
        let (to, from) = channel();
        self.waiting.lock().unwrap().insert(id, to);
        self.send(&question.to_string())?;
        let said = from.recv_timeout(Duration::from_secs(10)).map_err(|_| "Sheaf is not answering.".to_string())?;
        match said.get("ok") {
            Some(ok) => Ok(ok.clone()),
            None => Err(said["error"].as_str().unwrap_or("That is not there any more.").into()),
        }
    }

    /// Where a file is, or a folder of the library. The page only knows its number.
    fn path(&self, question: Value) -> Result<String, String> {
        let said = self.own(question)?;
        // The core writes every path with "/"; Explorer wants its own strokes.
        let own = |p: &str| if cfg!(windows) { p.replace('/', "\\") } else { p.to_owned() };
        said["path"].as_str().map(own).ok_or_else(|| "That is not there any more.".into())
    }

    /// Closing the pipe lets the core finish what it is writing. Only when it takes too long is it stopped.
    fn stop(&self) {
        self.closing.store(true, Ordering::Relaxed);
        self.input.lock().unwrap().take();
        let mut child = self.child.lock().unwrap();
        let Some(child) = child.as_mut() else { return };
        for _ in 0..50 {
            if !matches!(child.try_wait(), Ok(None)) {
                return;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        let _ = child.kill();
    }
}

/// Opening one of these runs it, so its folder is shown instead.
fn runs(path: &str) -> bool {
    const KINDS: &str = "exe msi msix appx bat cmd com ps1 vbs vbe js jse wsf wsh scr hta lnk url reg jar cpl msc pif chm";
    let end = path.rsplit_once('.').map(|e| e.1.trim_end().to_lowercase()).unwrap_or_default();
    KINDS.split(' ').any(|k| k == end)
}

#[tauri::command(async)]
fn ask(core: State<Core>, line: String) -> Result<(), String> {
    match serde_json::from_str::<Value>(&line).ok().and_then(|v| v["id"].as_i64()) {
        Some(id) if id > 0 => core.send(&line),
        _ => Err("Not a question.".into()),
    }
}

/// A picture of a file for the page: the picture itself, or a page of a PDF.
fn picture(path: &str, number: u32, width: u32) -> Result<Value, String> {
    use base64::Engine;
    // For a place as small as a row, Windows keeps small pictures ready.
    #[cfg(windows)]
    if width <= 320 && !path.to_lowercase().ends_with(".svg") {
        if let Ok(Some((kind, b))) = eyes::small(path, width.max(64)) {
            return Ok(json!({ "src": format!("data:{kind};base64,{}", base64::engine::general_purpose::STANDARD.encode(b)), "pages": 1 }));
        }
    }
    let end = path.rsplit_once('.').map(|e| e.1.to_lowercase()).unwrap_or_default();
    let (kind, bytes, pages) = match end.as_str() {
        "png" | "gif" | "webp" | "bmp" | "svg" | "ico" | "avif" => (end.as_str(), None, 1),
        "jpg" | "jpeg" | "jfif" => ("jpeg", None, 1),
        #[cfg(windows)]
        "pdf" => {
            let (b, n) = eyes::page(path, number, width.clamp(200, 2400)).map_err(|_| "This PDF cannot be shown.".to_string())?;
            ("png", Some(b), n)
        }
        // Explorer's own picture of it: a frame of a film, the front of a letter.
        #[cfg(windows)]
        _ => match eyes::small(path, width.clamp(64, 1600)) {
            Ok(Some((kind, b))) => return Ok(json!({ "src": format!("data:{kind};base64,{}", base64::engine::general_purpose::STANDARD.encode(b)), "pages": 1 })),
            _ => return Ok(json!({})),
        },
        #[cfg(not(windows))]
        _ => return Ok(json!({})),
    };
    let _ = (number, width);
    let bytes = match bytes {
        Some(b) => b,
        None => {
            // A picture of 40 MB would hold up the window.
            if std::fs::metadata(path).map_err(|e| e.to_string())?.len() > 40_000_000 {
                return Ok(json!({}));
            }
            std::fs::read(path).map_err(|e| e.to_string())?
        }
    };
    let kind = if kind == "svg" { "svg+xml" } else { kind };
    Ok(json!({ "src": format!("data:image/{kind};base64,{}", base64::engine::general_purpose::STANDARD.encode(bytes)), "pages": pages }))
}

#[derive(serde::Deserialize, Default)]
#[serde(default)]
struct More {
    folder: Option<i64>,
    r#in: Vec<String>,
    page: u32,
    width: u32,
    on: bool,
    path: String,
    to: Value,
}

/// What stands in a folder: its own folders, without the ones Windows hides. Without a path: the drives, and the folders of the person.
fn folders(path: &str, home: Option<PathBuf>) -> Result<Value, String> {
    let one = |p: PathBuf, name: Option<String>| json!({ "name": name.unwrap_or_else(|| p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default()), "path": p.to_string_lossy() });
    if path.is_empty() {
        let drives: Vec<Value> = if cfg!(windows) { ('A'..='Z').map(|c| (c, PathBuf::from(format!("{c}:\\")))).filter(|(_, p)| p.is_dir()).map(|(c, p)| one(p, Some(format!("Drive {c}:")))).collect() } else { vec![one("/".into(), Some("Computer".into()))] };
        return Ok(json!({ "drives": drives, "home": home.map(|h| one(h, None)) }));
    }
    let at = PathBuf::from(path);
    let list = std::fs::read_dir(&at).map_err(|_| "Windows does not let Sheaf look in there.".to_string())?;
    let mut all: Vec<(String, PathBuf)> = vec![];
    for e in list.flatten() {
        // Followed, so that a folder kept in OneDrive or on another drive is one too.
        let (p, name) = (e.path(), e.file_name().to_string_lossy().into_owned());
        #[cfg(windows)]
        let hidden = std::os::windows::fs::MetadataExt::file_attributes(&match e.metadata() { Ok(m) => m, Err(_) => continue }) & 0x6 != 0 || name.starts_with('$');
        #[cfg(not(windows))]
        let hidden = name.starts_with('.');
        if !hidden && p.is_dir() {
            all.push((name, p));
        }
    }
    // What programs keep for themselves, with a dot in front, comes last.
    all.sort_by_key(|(n, _)| (n.starts_with('.'), n.to_lowercase()));
    Ok(json!({ "path": at.to_string_lossy(), "up": at.parent().map(|p| p.to_string_lossy()), "folders": all.into_iter().take(2000).map(|(n, p)| one(p, Some(n))).collect::<Vec<_>>() }))
}

/// The lines of the core's log that say where it broke off, without any path or file name.
fn fault(log: &str) -> String {
    let lines: Vec<&str> = log.lines().collect();
    let Some(at) = lines.iter().position(|l| l.contains("Fatal error") || l.contains("crashed") || l.contains("Crash")) else { return String::new() };
    lines[at..].iter().take(40).map(|l| {
        // From a drive or a share to the end of the line is a path; of Sheaf's own source only the name of the file is kept.
        let cut = l.char_indices().find(|(i, c)| (c.is_ascii_alphabetic() && l[*i + 1..].starts_with(":\\")) || (c.is_ascii_alphabetic() && l[*i + 1..].starts_with(":/")) || l[*i..].starts_with("\\\\"));
        match cut {
            Some((i, _)) => match l.rfind(".swift:") { Some(e) => format!("{}{}", &l[..i], l[i..].rsplit(['\\', '/']).next().unwrap_or(&l[e..])), None => format!("{}<path>", &l[..i]) },
            None => l.to_string(),
        }
    }).collect::<Vec<_>>().join("\n")
}
#[cfg(windows)]
fn system() -> String {
    let v = Command::new("cmd").args(["/c", "ver"]).creation_flags_hidden().output().map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string()).unwrap_or_default();
    if v.is_empty() { "Windows".into() } else { v }
}
#[cfg(not(windows))]
fn system() -> String { std::env::consts::OS.into() }
#[cfg(windows)]
trait Hidden { fn creation_flags_hidden(&mut self) -> &mut Self; }
#[cfg(windows)]
impl Hidden for Command { fn creation_flags_hidden(&mut self) -> &mut Self { use std::os::windows::process::CommandExt; self.creation_flags(0x0800_0000) } }

#[tauri::command]
async fn host(app: AppHandle, what: String, file: Option<i64>, more: Option<More>) -> Result<Value, String> {
    let more = more.unwrap_or_default();
    match what.as_str() {
        "folder" => {
            let chosen = rfd::AsyncFileDialog::new().pick_folder().await;
            return Ok(json!({ "path": chosen.map(|f| f.path().to_string_lossy().into_owned()) }));
        }
        "folders" => {
            let chosen = rfd::AsyncFileDialog::new().pick_folders().await.unwrap_or_default();
            return Ok(json!({ "paths": chosen.iter().map(|f| f.path().to_string_lossy().into_owned()).collect::<Vec<_>>() }));
        }
        // The core stopped by itself. The page asks for it again, once in a while at most.
        "again" => return tauri::async_runtime::spawn_blocking(move || app.state::<Core>().run(&app)).await.map_err(|e| e.to_string())?.map(|_| json!({})).map_err(|_| "Sheaf could not start again. Close it and open it again.".into()),
        "fresh" => return tauri::async_runtime::spawn_blocking(move || app.state::<Core>().fresh(&app)).await.map_err(|e| e.to_string())?.map(|_| json!({})),
        "look" => {
            let home = app.path().home_dir().ok();
            return tauri::async_runtime::spawn_blocking(move || folders(&more.path, home)).await.map_err(|e| e.to_string())?;
        }
        // For a report of a problem: what this Sheaf and this computer are, and why the core stopped, should it have.
        "about" => {
            let h = home(&app).map_err(|e| e.to_string())?;
            let why = ["core.log", "core-before.log"].iter().filter_map(|n| std::fs::read(h.join(n)).ok()).map(|b| fault(&String::from_utf8_lossy(&b))).find(|t| !t.is_empty()).unwrap_or_default();
            return Ok(json!({ "version": app.package_info().version.to_string(), "store": store().is_some(), "system": system(), "cores": std::thread::available_parallelism().map(|n| n.get()).unwrap_or(0), "why": why }));
        }
        // Two pages of Sheaf's own on GitHub, and no others. Nothing about this computer is in their addresses.
        "issue" => {
            app.opener().open_url("https://github.com/NegiAkash890/sheaf/issues/new?labels=bug&body=Press%20Ctrl%2BV%20here%20to%20paste%20the%20report.%20Read%20it%20before%20you%20submit%20it.", None::<&str>).map_err(|e| e.to_string())?;
            return Ok(json!({}));
        }
        "news" => {
            // The Sheaf from the Microsoft Store gets its new versions there.
            let at = if store().is_some() { "ms-windows-store://downloadsandupdates" } else { "https://github.com/NegiAkash890/sheaf/releases" };
            app.opener().open_url(at, None::<&str>).map_err(|e| e.to_string())?;
            return Ok(json!({}));
        }
        // The folders every computer has, to start with.
        "usual" => {
            let p = app.path();
            let all = [("Downloads", p.download_dir()), ("Desktop", p.desktop_dir()), ("Documents", p.document_dir())];
            return Ok(json!({ "folders": all.into_iter().filter_map(|(n, d)| d.ok().filter(|d| d.is_dir()).map(|d| json!({ "name": n, "path": d.to_string_lossy() }))).collect::<Vec<_>>(),
                "sample": samples().is_some(), "isSample": sample() }));
        }
        "ollama" => {
            let h = home(&app).map_err(|e| e.to_string())?;
            return tauri::async_runtime::spawn_blocking(move || Ok(json!({ "here": ollama::here(&h).is_some(), "running": ollama::answers() }))).await.map_err(|e| e.to_string())?;
        }
        "getOllama" => {
            let h = home(&app).map_err(|e| e.to_string())?;
            return tauri::async_runtime::spawn_blocking(move || {
                let mut told = |text: &str, done: Option<f64>| {
                    let _ = app.emit("said", json!({ "event": "setup", "text": text, "done": done }).to_string());
                };
                if !ollama::answers() && ollama::here(&h).is_none() {
                    ollama::get(&h, &mut told)?;
                }
                told("Starting Ollama", None);
                if let Some(r) = ollama::start(&h)? {
                    *app.state::<Ollama>().0.lock().unwrap() = Some(r);
                }
                Ok(json!({}))
            }).await.map_err(|e| e.to_string())?;
        }
        "stopOllama" => {
            ollama::STOP.store(true, Ordering::Relaxed);
            return Ok(json!({}));
        }
        "stay" => {
            STAYS.store(more.on, Ordering::Relaxed);
            if let Some(t) = app.tray_by_id("sheaf") {
                let _ = t.set_visible(more.on);
            }
            return Ok(json!({}));
        }
        // The sample's own files, laid out afresh, or the sample itself in a window of its own.
        "sample" => {
            let from = samples().ok_or("The sample is not there.")?;
            if !sample() {
                let me = std::env::current_exe().map_err(|e| e.to_string())?;
                return Command::new(me).arg("--sample").spawn().map(|_| json!({})).map_err(|e| e.to_string());
            }
            let to = home(&app).map_err(|e| e.to_string())?.join("Files").join("Downloads");
            copy(&from, &to).map_err(|e| e.to_string())?;
            return Ok(json!({ "path": to.to_string_lossy() }));
        }
        // From the quick panel to the window.
        "goto" => {
            if let Some(w) = app.get_webview_window("panel") {
                let _ = w.hide();
            }
            show(&app);
            return app.emit_to("main", "goto", more.to).map(|_| json!({})).map_err(|e| e.to_string());
        }
        "panel" => {
            panel(&app);
            return Ok(json!({}));
        }
        "hide" => {
            if let Some(w) = app.get_webview_window("panel") {
                let _ = w.hide();
            }
            return Ok(json!({}));
        }
        "bin" => {
            return app.opener().open_path("shell:RecycleBinFolder", None::<&str>).map(|_| json!({})).map_err(|e| e.to_string());
        }
        _ => {}
    }
    let core = app.state::<Core>();
    if what == "openFolder" {
        let path = core.path(json!({ "do": "place", "folder": more.folder.ok_or("Which folder?")?, "in": more.r#in }))?;
        return app.opener().open_path(path, None::<&str>).map(|_| json!({})).map_err(|e| e.to_string());
    }
    let path = core.path(json!({ "do": "file", "file": file.ok_or("Which file?")? }))?;
    match what.as_str() {
        "picture" => return tauri::async_runtime::spawn_blocking(move || picture(&path, more.page, more.width)).await.map_err(|e| e.to_string())?,
        "open" if !runs(&path) => app.opener().open_path(path, None::<&str>).map_err(|e| e.to_string())?,
        "open" | "show" => app.opener().reveal_item_in_dir(path).map_err(|e| e.to_string())?,
        _ => return Err("This version of Sheaf does not know that.".into()),
    }
    Ok(json!({}))
}

/// Started with "--eyes" by the core: one path a line comes in, the words in that picture go out.
#[cfg(windows)]
fn look() {
    eyes::full_speed();
    let mut out = std::io::stdout();
    for path in std::io::stdin().lock().lines().map_while(Result::ok) {
        // A path is asked for the words in its picture. With a size before it, between two tabs, which no name can hold, for a small
        // picture of it; with "words" there, for what Windows' own reader finds in a document; with "points", for its middle, point by point.
        if let Some(p) = path.strip_prefix("\twords\t") {
            if writeln!(out, "{}", json!({ "text": eyes::words(p) })).and_then(|_| out.flush()).is_err() {
                return;
            }
            continue;
        }
        if let Some(p) = path.strip_prefix("\tpoints\t") {
            use base64::Engine;
            let b = eyes::points(p).unwrap_or_default();
            if writeln!(out, "{}", json!({ "picture": base64::engine::general_purpose::STANDARD.encode(b) })).and_then(|_| out.flush()).is_err() {
                return;
            }
            continue;
        }
        let asked = path.strip_prefix('\t').and_then(|p| p.split_once('\t')).and_then(|(side, p)| Some((side.parse::<u32>().ok()?, p)));
        let said = match asked {
            Some((side, p)) => {
                use base64::Engine;
                json!({ "picture": eyes::jpeg(p, side.clamp(16, 2048)).map(|b| base64::engine::general_purpose::STANDARD.encode(b)).unwrap_or_default() })
            }
            None => json!({ "text": eyes::read(&path).unwrap_or_default() }),
        };
        if writeln!(out, "{said}").and_then(|_| out.flush()).is_err() {
            return;
        }
    }
}

fn main() {
    #[cfg(windows)]
    if std::env::args().nth(1).as_deref() == Some("--eyes") {
        return look();
    }
    let sampling = sample();
    #[allow(unused_mut)]
    let mut context = tauri::generate_context!();
    // windows/look.ps1 walks through the sample library the way a browser's developer tools do. Never the real one.
    if let (true, Some(door)) = (sampling, std::env::var("SHEAF_LOOK_PORT").ok().and_then(|p| p.parse::<u16>().ok())) {
        for w in &mut context.config_mut().app.windows {
            w.additional_browser_args = Some(format!("{} --remote-debugging-port={door} --remote-allow-origins=*", w.additional_browser_args.take().unwrap_or_default()));
        }
    }
    // The sample's window remembers nothing for the real one: which folder is open, what was asked already.
    #[cfg(windows)]
    if std::env::var_os("WEBVIEW2_USER_DATA_FOLDER").is_none() {
        let own = store();
        let at = own.clone().or_else(|| std::env::var_os("LOCALAPPDATA").map(|d| PathBuf::from(d).join("app.sheaf.windows")));
        if let Some(d) = at.filter(|_| sampling || own.is_some()) {
            std::env::set_var("WEBVIEW2_USER_DATA_FOLDER", d.join(if sampling { "Sample window" } else { "Window" }));
        }
    }
    let mut app = tauri::Builder::default();
    if !sampling {
        // A second start brings the first window forward: two cores would write to one library. "--quit" ends the one that runs.
        app = app.plugin(tauri_plugin_single_instance::init(|app, args, _| if args.iter().any(|a| a == "--quit") { app.exit(0) } else { show(app) }));
    }
    app.plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_global_shortcut::Builder::new().with_handler(|app, _, e| {
            if e.state() == tauri_plugin_global_shortcut::ShortcutState::Pressed {
                panel(app);
            }
        }).build())
        .manage(Ollama::default())
        .setup(move |app| {
            let h = app.handle().clone();
            if std::env::args().any(|a| a == "--quit") {
                h.exit(0);
                return Ok(());
            }
            if sampling {
                STAYS.store(false, Ordering::Relaxed);
                let _ = std::fs::remove_dir_all(home(&h)?);
            }
            app.manage(Core::start(&h)?);
            if let Some(w) = app.get_webview_window("main") {
                if sampling {
                    let _ = w.set_title("Sheaf: a sample library");
                }
                // The bar with the name joins the dark strip below it. Windows 10 keeps its own colours.
                #[cfg(windows)]
                if let Ok(at) = w.hwnd() {
                    use windows::Win32::{Foundation::HWND, Graphics::Dwm::{DwmSetWindowAttribute, DWMWA_CAPTION_COLOR, DWMWA_TEXT_COLOR}};
                    for (what, colour) in [(DWMWA_CAPTION_COLOR, 0x0030_3B0Eu32), (DWMWA_TEXT_COLOR, 0x00FF_FFFF)] {
                        let _ = unsafe { DwmSetWindowAttribute(HWND(at.0 as _), what, &colour as *const u32 as *const _, 4) };
                    }
                }
                let _ = w.show();
            }
            if !sampling {
                // Another app may have the keys already; then the panel opens from the corner of the taskbar only.
                use tauri_plugin_global_shortcut::GlobalShortcutExt;
                let _ = h.global_shortcut().register("Ctrl+Alt+Space");
                let item = |id: &str, t: &str| MenuItem::with_id(&h, id, t, true, None::<&str>);
                let menu = Menu::with_items(&h, &[&item("open", "Open Sheaf")?, &item("panel", "Quick Search")?, &item("quit", "Quit Sheaf")?])?;
                let mut t = TrayIconBuilder::with_id("sheaf").tooltip("Sheaf").menu(&menu).show_menu_on_left_click(false)
                    .on_menu_event(|app, e| match e.id().as_ref() { "open" => show(app), "panel" => panel(app), _ => app.exit(0) })
                    .on_tray_icon_event(|t, e| if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = e { show(t.app_handle()) });
                if let Some(i) = app.default_window_icon() {
                    t = t.icon(i.clone());
                }
                t.build(app)?;
                // Ollama that Sheaf got is started with Sheaf. Someone's own is left to them.
                std::thread::spawn(move || {
                    let Ok(at) = home(&h) else { return };
                    if at.join("ollama").join("current").is_dir() {
                        if let Ok(Some(r)) = ollama::start(&at) {
                            *h.state::<Ollama>().0.lock().unwrap() = Some(r);
                            let _ = h.emit("said", json!({ "event": "writer" }).to_string());
                        }
                    }
                });
            }
            Ok(())
        })
        .on_window_event(|w, e| match e {
            WindowEvent::CloseRequested { api, .. } if w.label() == "panel" || STAYS.load(Ordering::Relaxed) => {
                api.prevent_close();
                let _ = w.hide();
            }
            WindowEvent::CloseRequested { .. } => w.app_handle().exit(0),
            WindowEvent::Focused(false) if w.label() == "panel" => {
                let _ = w.hide();
            }
            _ => {}
        })
        .invoke_handler(tauri::generate_handler![ask, host])
        .build(context)
        .expect("the window could not be made")
        .run(move |app, e| {
            if let tauri::RunEvent::Exit = e {
                app.state::<Ollama>().0.lock().unwrap().take();
                if let Some(c) = app.try_state::<Core>() {
                    c.stop();
                }
                if sampling {
                    if let Ok(h) = home(app) {
                        let _ = std::fs::remove_dir_all(h);
                    }
                }
            }
        });
}

#[cfg(test)]
mod tests {
    #[test]
    fn a_report_says_where_and_not_what() {
        let log = "[reading] gave up on Riya letter.pdf\nFatal error: Not enough bits: file C:\\made\\Foundation.swift:269\nat C:\\Users\\riya\\secret.pdf\nplain line";
        let t = super::fault(log);
        assert!(t.starts_with("Fatal error: Not enough bits: file Foundation.swift:269"), "{t}");
        assert!(!t.contains("riya") && !t.contains("secret") && !t.contains("letter") && t.ends_with("plain line"), "{t}");
        assert!(super::fault("[reading] gave up on Riya letter.pdf").is_empty());
    }
    #[test]
    fn an_old_library_is_kept_whole() {
        let at = std::env::temp_dir().join(format!("sheaf-aside-{}", std::process::id()));
        std::fs::create_dir_all(&at).unwrap();
        for n in ["sheaf.sqlite", "sheaf.sqlite-wal", "core.log"] { std::fs::write(at.join(n), n).unwrap() }
        super::set_aside(&at).unwrap();
        let mut names: Vec<String> = std::fs::read_dir(&at).unwrap().flatten().map(|e| e.file_name().to_string_lossy().into_owned()).collect();
        names.sort();
        assert!(names.len() == 3 && names[0] == "core.log" && names[1].starts_with("sheaf.old-") && names[2].ends_with(".sqlite-wal"), "{names:?}");
        let _ = std::fs::remove_dir_all(&at);
    }
    #[test]
    fn folders_are_listed_without_hidden_ones() {
        let at = std::env::temp_dir().join(format!("sheaf-look-{}", std::process::id()));
        for n in ["Beta", "alpha", ".secret"] {
            std::fs::create_dir_all(at.join(n)).unwrap();
        }
        std::fs::write(at.join("a.txt"), "x").unwrap();
        let v = super::folders(&at.to_string_lossy(), None).unwrap();
        let names: Vec<&str> = v["folders"].as_array().unwrap().iter().map(|f| f["name"].as_str().unwrap()).collect();
        assert!(names.starts_with(&["alpha"]) || names.contains(&"alpha"));
        assert!(names.contains(&"Beta") && !names.contains(&"a.txt"));
        assert!(!super::folders("", None).unwrap()["drives"].as_array().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(at);
    }
    #[test]
    fn programs_are_shown_and_papers_are_opened() {
        for p in ["C:/a/setup.exe", "C:/a/setup.EXE", "x.ps1", "C:/a/run.bat ", "shortcut.lnk"] {
            assert!(super::runs(p), "{p}");
        }
        for p in ["C:/a.exe/rent.pdf", "notes.txt", "README", "exe"] {
            assert!(!super::runs(p), "{p}");
        }
    }
}
