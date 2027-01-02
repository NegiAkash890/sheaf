// Gets Ollama, the program that runs a writing model on this computer, when the person presses the button for it, and starts it while Sheaf is open.
// It comes from Ollama's own releases. Four fifths of that file is for Nvidia cards, and a zip can be read in pieces, so only the pieces this
// computer can use are fetched. Every program in it must be signed by Ollama before one of them is started. Nothing is sent.
use std::fs::{self, File};
use std::io::Write;
use std::net::{SocketAddr, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

const RELEASES: &str = "https://github.com/ollama/ollama/releases";
const ZIP: &str = "ollama-windows-amd64.zip";
const AGAIN: &str = "Check your connection and try again.";
pub static STOP: AtomicBool = AtomicBool::new(false);

fn quiet(program: impl AsRef<std::ffi::OsStr>) -> Command {
    #[allow(unused_mut)]
    let mut c = Command::new(program);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        c.creation_flags(0x0800_0000);
    }
    c.stdin(Stdio::null());
    c
}
/// A program that comes with Windows, by its full path: one of the same name lying elsewhere is never started.
fn system(name: &str) -> PathBuf {
    match std::env::var_os("SystemRoot") {
        Some(r) if cfg!(windows) => Path::new(&r).join("System32").join(name),
        _ => name.trim_end_matches(".exe").into(),
    }
}
fn curl() -> Command {
    let mut c = quiet(system("curl.exe"));
    c.args(["-q", "-sSL", "--fail", "--connect-timeout", "20", "--speed-limit", "1000", "--speed-time", "40", "--retry", "4", "--retry-delay", "2"]);
    if !cfg!(test) {
        c.args(["--proto", "=https", "--proto-redir", "=https"]);
    }
    c
}

/// A part of the file, from its first byte to its last, both in it.
fn part(url: &str, from: u64, to: u64, out: &Path, told: &mut dyn FnMut(u64)) -> Result<Vec<u8>, String> {
    let _ = fs::remove_file(out);
    let mut c = curl().arg("-r").arg(format!("{from}-{to}")).arg("--max-filesize").arg((to - from + 1).to_string()).arg("-o").arg(out).arg(url)
        .stdout(Stdio::null()).stderr(Stdio::null()).spawn().map_err(|_| "Windows could not start the download.".to_string())?;
    let good = loop {
        if STOP.load(Ordering::Relaxed) {
            let _ = c.kill();
            let _ = c.wait();
            return Err("Stopped.".into());
        }
        if let Ok(Some(s)) = c.try_wait() {
            break s.success();
        }
        told(fs::metadata(out).map(|m| m.len()).unwrap_or(0));
        std::thread::sleep(Duration::from_millis(200));
    };
    let b = fs::read(out).unwrap_or_default();
    let _ = fs::remove_file(out);
    if good && b.len() as u64 == to - from + 1 { Ok(b) } else { Err(format!("The download stopped. {AGAIN}")) }
}

#[derive(Debug, Clone)]
struct Entry {
    name: String,
    /// Where it starts in the whole file, and where the next one does.
    at: u64,
    end: u64,
    record: Vec<u8>,
}
fn n2(b: &[u8], i: usize) -> u64 { b.get(i..i + 2).map_or(0, |x| u16::from_le_bytes([x[0], x[1]]) as u64) }
fn n4(b: &[u8], i: usize) -> u64 { b.get(i..i + 4).map_or(0, |x| u32::from_le_bytes([x[0], x[1], x[2], x[3]]) as u64) }

/// The list at the end of a zip: where it starts and how long it is.
fn list_at(tail: &[u8]) -> Option<(u64, u64)> {
    let i = (0..tail.len().saturating_sub(21)).rev().find(|&i| tail[i..].starts_with(b"PK\x05\x06"))?;
    let (size, at) = (n4(tail, i + 12), n4(tail, i + 16));
    (at != 0xFFFF_FFFF && size != 0xFFFF_FFFF).then_some((at, size))
}
fn entries(list: &[u8], end: u64) -> Option<Vec<Entry>> {
    let (mut i, mut all) = (0, vec![]);
    while i + 46 <= list.len() && list[i..].starts_with(b"PK\x01\x02") {
        let long = 46 + n2(list, i + 28) as usize + n2(list, i + 30) as usize + n2(list, i + 32) as usize;
        let record = list.get(i..i + long)?.to_vec();
        let name = String::from_utf8(record[46..46 + n2(list, i + 28) as usize].to_vec()).ok()?.replace('\\', "/");
        all.push(Entry { name, at: n4(list, i + 42), end, record });
        i += long;
    }
    let mut starts: Vec<u64> = all.iter().map(|e| e.at).collect();
    starts.sort_unstable();
    for e in &mut all {
        e.end = starts.iter().copied().find(|&s| s > e.at).unwrap_or(end);
    }
    (!all.is_empty() && all.iter().all(|e| !e.name.contains("..") && !e.name.contains(':') && !e.name.starts_with('/'))).then_some(all)
}
/// What this computer can use. The folders for Nvidia are most of the file.
fn wanted(name: &str, nvidia: bool) -> bool {
    nvidia || !name.to_lowercase().split('/').any(|p| p.starts_with("cuda") || p.starts_with("mlx"))
}

/// The newest release, as the address it leads to says.
fn newest() -> Result<String, String> {
    let o = curl().args(["-I", "-o", if cfg!(windows) { "NUL" } else { "/dev/null" }, "-w", "%{url_effective}"]).arg(format!("{RELEASES}/latest")).output().map_err(|e| e.to_string())?;
    let tag = String::from_utf8_lossy(&o.stdout).rsplit('/').next().unwrap_or("").trim().to_string();
    let fine = tag.starts_with('v') && tag[1..].split('.').count() == 3 && tag[1..].split('.').all(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit()));
    if fine { Ok(tag) } else { Err(format!("Ollama’s website did not answer. {AGAIN}")) }
}
fn size(url: &str) -> Result<u64, String> {
    let o = curl().arg("-I").arg(url).output().map_err(|e| e.to_string())?;
    let t = String::from_utf8_lossy(&o.stdout).to_lowercase();
    t.lines().rev().find_map(|l| l.strip_prefix("content-length:")?.trim().parse().ok()).filter(|&n| n > 1000).ok_or_else(|| format!("Ollama’s website did not answer. {AGAIN}"))
}

/// Fetches a smaller zip with only the wanted files in it.
fn fetch(url: &str, total: u64, nvidia: bool, out: &Path, told: &mut dyn FnMut(u64, u64)) -> Result<(), String> {
    let (odd, piece) = ("Ollama’s download has changed its shape, so Sheaf left it alone. Get it from ollama.com.", out.with_extension("part"));
    let from = total.saturating_sub(66_000);
    let tail = part(url, from, total - 1, &piece, &mut |_| ())?;
    let (at, long) = list_at(&tail).ok_or(odd)?;
    let list = if at >= from { tail.get((at - from) as usize..(at - from + long) as usize).ok_or(odd)?.to_vec() } else { part(url, at, at + long - 1, &piece, &mut |_| ())? };
    let mut keep: Vec<Entry> = entries(&list, at).ok_or(odd)?.into_iter().filter(|e| wanted(&e.name, nvidia)).collect();
    keep.sort_by_key(|e| e.at);
    if !keep.iter().any(|e| e.name == "ollama.exe") {
        return Err(odd.into());
    }
    let all: u64 = keep.iter().map(|e| e.end - e.at).sum();
    let (mut zip, mut done, mut i) = (File::create(out).map_err(|e| e.to_string())?, 0u64, 0);
    let full = |e: std::io::Error| if e.raw_os_error() == Some(112) { "There is not enough room on this computer.".to_string() } else { e.to_string() };
    while i < keep.len() {
        // Neighbours come in one go, in pieces small enough to try again.
        let mut j = i;
        while j + 1 < keep.len() && keep[j + 1].at == keep[j].end {
            j += 1;
        }
        let (first, last) = (keep[i].at, keep[j].end);
        for e in &mut keep[i..=j] {
            let new = (done + e.at - first) as u32;
            e.record[42..46].copy_from_slice(&new.to_le_bytes());
        }
        let mut p = first;
        while p < last {
            let q = last.min(p + 24_000_000);
            let b = part(url, p, q - 1, &piece, &mut |n| told(done + n, all)).or_else(|e| if STOP.load(Ordering::Relaxed) { Err(e) } else { part(url, p, q - 1, &piece, &mut |n| told(done + n, all)) })?;
            zip.write_all(&b).map_err(full)?;
            done += q - p;
            p = q;
            told(done, all);
        }
        i = j + 1;
    }
    let long: usize = keep.iter().map(|e| e.record.len()).sum();
    for e in &keep {
        zip.write_all(&e.record).map_err(full)?;
    }
    let count = (keep.len() as u16).to_le_bytes();
    let mut close = b"PK\x05\x06\0\0\0\0".to_vec();
    close.extend_from_slice(&count);
    close.extend_from_slice(&count);
    close.extend_from_slice(&(long as u32).to_le_bytes());
    close.extend_from_slice(&(done as u32).to_le_bytes());
    close.extend_from_slice(&[0, 0]);
    zip.write_all(&close).map_err(full)
}

/// Every program and library must carry Ollama's own signature, or that of a maker whose parts it ships.
fn signed(folder: &Path) -> Result<(), String> {
    let ask = "$ErrorActionPreference='Stop'; $n=0; Get-ChildItem -LiteralPath $env:SHEAF_LOOK -Recurse -File | Where-Object { $_.Extension -in '.exe','.dll' } | ForEach-Object { $s=Get-AuthenticodeSignature -LiteralPath $_.FullName; $who=$s.SignerCertificate.Subject; \
        $ok=if ($_.Name -eq 'ollama.exe') {'(^|, )O=Ollama Inc\\.(,|$)'} else {'(^|, )O=\"?(Ollama Inc\\.|Microsoft Corporation|NVIDIA Corporation)'}; if ($s.Status -ne 'Valid' -or $who -notmatch $ok) { Write-Output ($_.Name + ': ' + $s.Status + ', ' + $who); exit 1 }; $n++ }; if ($n -lt 2) { exit 1 }; exit 0";
    let o = quiet(system("WindowsPowerShell\\v1.0\\powershell.exe")).args(["-NoProfile", "-NonInteractive", "-Command", ask]).env("SHEAF_LOOK", folder).env_remove("PSModulePath").output().map_err(|e| e.to_string())?;
    if o.status.success() { Ok(()) } else { Err(format!("The download was not signed by Ollama, so Sheaf deleted it. {}", String::from_utf8_lossy(&o.stdout).trim())) }
}

fn own(home: &Path) -> PathBuf { home.join("ollama").join("current").join("ollama.exe") }
/// Ollama as it is on this computer: installed by itself, or by Sheaf.
pub fn here(home: &Path) -> Option<PathBuf> {
    let theirs = std::env::var_os("LOCALAPPDATA").map(|l| Path::new(&l).join("Programs").join("Ollama").join("ollama.exe"));
    theirs.into_iter().chain([own(home)]).find(|p| p.is_file())
}
pub fn answers() -> bool { TcpStream::connect_timeout(&SocketAddr::from(([127, 0, 0, 1], 11434)), Duration::from_millis(200)).is_ok() }

/// Says what it is doing and how far it is: the words, and a share of 1 when there is one.
pub fn get(home: &Path, told: &mut dyn FnMut(&str, Option<f64>)) -> Result<(), String> {
    STOP.store(false, Ordering::Relaxed);
    let root = home.join("ollama");
    let (zip, new, now) = (root.join("new.zip"), root.join("new"), root.join("current"));
    fs::create_dir_all(&root).map_err(|e| e.to_string())?;
    let _ = fs::remove_dir_all(&new);
    told("Finding Ollama", None);
    let url = format!("{RELEASES}/download/{}/{ZIP}", newest()?);
    let total = size(&url)?;
    let nvidia = system("nvcuda.dll").is_file();
    let r = (|| {
        fetch(&url, total, nvidia, &zip, &mut |done, all| told(&format!("Getting Ollama, {} of {} MB", done / 1_000_000, all / 1_000_000), Some(done as f64 / all.max(1) as f64)))?;
        told("Unpacking Ollama", None);
        fs::create_dir_all(&new).map_err(|e| e.to_string())?;
        let good = quiet(system("tar.exe")).arg("-xf").arg(&zip).arg("-C").arg(&new).stdout(Stdio::null()).stderr(Stdio::null()).status().is_ok_and(|s| s.success());
        if !good {
            return Err(format!("The download could not be unpacked. {AGAIN}"));
        }
        told("Checking who signed it", None);
        signed(&new)?;
        let _ = fs::remove_dir_all(&now);
        fs::rename(&new, &now).map_err(|e| e.to_string())
    })();
    let _ = fs::remove_file(&zip);
    if r.is_err() {
        let _ = fs::remove_dir_all(&new);
    }
    r
}

/// Ollama while Sheaf runs it. It ends with Sheaf, whatever way Sheaf ends, and so do the helpers it starts.
pub struct Running {
    child: Child,
    #[cfg(windows)]
    _job: Job,
}
impl Drop for Running {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}
#[cfg(windows)]
struct Job(windows::Win32::Foundation::HANDLE);
#[cfg(windows)]
unsafe impl Send for Job {}
#[cfg(windows)]
impl Drop for Job {
    fn drop(&mut self) {
        unsafe {
            let _ = windows::Win32::Foundation::CloseHandle(self.0);
        }
    }
}
#[cfg(windows)]
fn job(child: &Child) -> windows::core::Result<Job> {
    use std::os::windows::io::AsRawHandle;
    use windows::Win32::{Foundation::HANDLE, System::JobObjects::*};
    unsafe {
        let j = Job(CreateJobObjectW(None, windows::core::PCWSTR::null())?);
        let mut how = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
        how.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        SetInformationJobObject(j.0, JobObjectExtendedLimitInformation, &how as *const _ as *const _, size_of_val(&how) as u32)?;
        AssignProcessToJobObject(j.0, HANDLE(child.as_raw_handle()))?;
        Ok(j)
    }
}

/// Starts it and waits until it answers. Nothing when it runs already, started by someone else.
pub fn start(home: &Path) -> Result<Option<Running>, String> {
    if answers() {
        return Ok(None);
    }
    let program = here(home).ok_or("Ollama is not on this computer yet.")?;
    let mut c = quiet(program);
    c.arg("serve").env("OLLAMA_HOST", "127.0.0.1:11434").env("OLLAMA_NUM_PARALLEL", "2").env("OLLAMA_MAX_LOADED_MODELS", "1").env("OLLAMA_FLASH_ATTENTION", "1").env("OLLAMA_KV_CACHE_TYPE", "q8_0")
        .stdout(Stdio::null()).stderr(Stdio::null());
    let child = c.spawn().map_err(|e| format!("Ollama would not start: {e}"))?;
    #[cfg(windows)]
    let mut r = {
        let j = job(&child).map_err(|e| e.to_string())?;
        Running { child, _job: j }
    };
    #[cfg(not(windows))]
    let mut r = Running { child };
    let began = Instant::now();
    while began.elapsed() < Duration::from_secs(40) {
        if answers() {
            return Ok(Some(r));
        }
        if let Ok(Some(_)) = r.child.try_wait() {
            break;
        }
        std::thread::sleep(Duration::from_millis(250));
    }
    Err("Ollama did not start. Restart the computer and try again.".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn a_zip_is_fetched_in_pieces() {
        let Ok(url) = std::env::var("SHEAF_TEST_ZIP") else { return };
        let out = std::env::temp_dir().join("sheaf-small.zip");
        let (total, mut last) = (size(&url).unwrap(), 0);
        fetch(&url, total, false, &out, &mut |d, _| last = d).unwrap();
        assert!(last > 0 && last < total / 2, "{last} of {total}");
        fetch(&url, total, true, &out.with_extension("all.zip"), &mut |_, _| ()).unwrap();
        STOP.store(true, Ordering::Relaxed);
        assert_eq!(fetch(&url, total, true, &out.with_extension("no.zip"), &mut |_, _| ()).unwrap_err(), "Stopped.");
        STOP.store(false, Ordering::Relaxed);
    }
    #[test]
    fn only_what_this_computer_can_use() {
        for n in ["ollama.exe", "lib/ollama/ggml-base.dll", "lib/ollama/vulkan/ggml-vulkan.dll"] {
            assert!(wanted(n, false));
        }
        assert!(!wanted("lib/ollama/cuda_v13/ggml-cuda.dll", false) && wanted("lib/ollama/cuda_v13/ggml-cuda.dll", true));
        assert!(entries(b"PK\x01\x02", 9).is_none() && list_at(b"nothing here").is_none());
    }
}
