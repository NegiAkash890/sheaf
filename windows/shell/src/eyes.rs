// What Windows itself can do with pictures: read the words in them, and draw the pages of a PDF. Nothing leaves the computer.
use windows::core::{Interface, Result, HSTRING};
use windows::Data::Pdf::{PdfDocument, PdfPageRenderOptions};
use windows::Graphics::Imaging::{BitmapAlphaMode, BitmapDecoder, BitmapEncoder, BitmapInterpolationMode, BitmapPixelFormat, SoftwareBitmap, BitmapTransform, ColorManagementMode, ExifOrientationMode};
use windows::Media::Ocr::OcrEngine;
use windows::Storage::FileProperties::{ThumbnailMode, ThumbnailOptions, ThumbnailType};
use windows::Storage::Streams::{Buffer, DataReader, IRandomAccessStream, InMemoryRandomAccessStream};
use windows::Storage::{FileAccessMode, StorageFile};

fn file(path: &str) -> Result<StorageFile> {
    StorageFile::GetFileFromPathAsync(&HSTRING::from(path.replace('/', "\\")))?.join()
}

/// A picture the right way up, its longer side no longer than `most`.
fn picture(path: &str, most: u32, alpha: BitmapAlphaMode) -> Result<SoftwareBitmap> {
    let decoder = BitmapDecoder::CreateAsync(&file(path)?.OpenAsync(FileAccessMode::Read)?.join()?)?.join()?;
    let (w, h) = (decoder.PixelWidth()?, decoder.PixelHeight()?);
    let by = (most as f64 / w.max(h) as f64).min(1.0);
    let change = BitmapTransform::new()?;
    change.SetScaledWidth(((w as f64 * by) as u32).max(1))?;
    change.SetScaledHeight(((h as f64 * by) as u32).max(1))?;
    decoder
        .GetSoftwareBitmapTransformedAsync(BitmapPixelFormat::Bgra8, alpha, &change, ExifOrientationMode::RespectExifOrientation, ColorManagementMode::DoNotColorManage)?
        .join()
}

/// A small JPEG of a picture, for a model on this computer that can see.
pub fn jpeg(path: &str, side: u32) -> Result<Vec<u8>> {
    let stream = InMemoryRandomAccessStream::new()?;
    let encoder = BitmapEncoder::CreateAsync(BitmapEncoder::JpegEncoderId()?, &stream)?.join()?;
    encoder.SetSoftwareBitmap(&picture(path, side, BitmapAlphaMode::Ignore)?)?;
    encoder.FlushAsync()?.join()?;
    all(&stream.cast()?)
}

/// The middle of a picture, 224 by 224 points, three bytes each, for Sheaf's own small model of what pictures show.
pub fn points(path: &str) -> Result<Vec<u8>> {
    const SIDE: u32 = 224;
    let decoder = BitmapDecoder::CreateAsync(&file(path)?.OpenAsync(FileAccessMode::Read)?.join()?)?.join()?;
    let (w, h) = (decoder.PixelWidth()?.max(1), decoder.PixelHeight()?.max(1));
    let by = SIDE as f64 / w.min(h) as f64;
    let change = BitmapTransform::new()?;
    change.SetScaledWidth(((w as f64 * by).round() as u32).max(SIDE))?;
    change.SetScaledHeight(((h as f64 * by).round() as u32).max(SIDE))?;
    change.SetInterpolationMode(BitmapInterpolationMode::Fant)?;
    let small = decoder
        .GetSoftwareBitmapTransformedAsync(BitmapPixelFormat::Bgra8, BitmapAlphaMode::Ignore, &change, ExifOrientationMode::RespectExifOrientation, ColorManagementMode::DoNotColorManage)?
        .join()?;
    let (w, h) = (small.PixelWidth()? as usize, small.PixelHeight()? as usize);
    let store = Buffer::Create((w * h * 4) as u32)?;
    small.CopyToBuffer(&store)?;
    let mut all = vec![0u8; store.Length()? as usize];
    DataReader::FromBuffer(&store)?.ReadBytes(&mut all)?;
    let side = SIDE as usize;
    if w < side || h < side || all.len() < w * h * 4 {
        return Ok(vec![]);
    }
    let (left, top) = ((w - side) / 2, (h - side) / 2);
    let mut out = Vec::with_capacity(side * side * 3);
    for y in 0..side {
        for x in 0..side {
            let p = ((top + y) * w + left + x) * 4;
            out.extend_from_slice(&[all[p + 2], all[p + 1], all[p]]);
        }
    }
    Ok(out)
}

/// This program works without a window while it reads, and Windows would keep such a one on the slow cores.
pub fn full_speed() {
    use windows::Win32::System::Threading::{GetCurrentProcess, ProcessPowerThrottling, SetProcessInformation, PROCESS_POWER_THROTTLING_EXECUTION_SPEED, PROCESS_POWER_THROTTLING_STATE};
    let how = PROCESS_POWER_THROTTLING_STATE { Version: 1, ControlMask: PROCESS_POWER_THROTTLING_EXECUTION_SPEED, StateMask: 0 };
    let _ = unsafe { SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &how as *const _ as *const _, std::mem::size_of_val(&how) as u32) };
}

/// The words in a picture, a line for each line.
pub fn read(path: &str) -> Result<String> {
    // Windows takes pictures up to a size; 2,600 dots are plenty for anything a person can read.
    let picture = picture(path, OcrEngine::MaxImageDimension()?.min(2600), BitmapAlphaMode::Premultiplied)?;
    let found = OcrEngine::TryCreateFromUserProfileLanguages()?.RecognizeAsync(&picture)?.join()?;
    let mut out = String::new();
    for line in found.Lines()? {
        out.push_str(&line.Text()?.to_string());
        out.push('\n');
    }
    Ok(out)
}

/// One page of a PDF as a PNG, and how many pages there are. Pages are counted from 0.
pub fn page(path: &str, number: u32, width: u32) -> Result<(Vec<u8>, u32)> {
    let doc = PdfDocument::LoadFromFileAsync(&file(path)?)?.join()?;
    let count = doc.PageCount()?;
    let sheet = doc.GetPage(number.min(count.saturating_sub(1)))?;
    let (options, stream) = (PdfPageRenderOptions::new()?, InMemoryRandomAccessStream::new()?);
    options.SetDestinationWidth(width)?;
    sheet.RenderWithOptionsToStreamAsync(&stream, &options)?.join()?;
    Ok((all(&stream.cast()?)?, count))
}

fn all(stream: &IRandomAccessStream) -> Result<Vec<u8>> {
    let size = stream.Size()? as u32;
    let reader = DataReader::CreateDataReader(&stream.GetInputStreamAt(0)?)?;
    reader.LoadAsync(size)?.join()?;
    let mut bytes = vec![0u8; size as usize];
    reader.ReadBytes(&mut bytes)?;
    Ok(bytes)
}

/// The small picture Explorer shows for a file: a frame of a film, the first page of a letter. Nothing when Explorer has only an icon.
pub fn small(path: &str, width: u32) -> Result<Option<(String, Vec<u8>)>> {
    let t = file(path)?.GetThumbnailAsync(ThumbnailMode::SingleItem, width, ThumbnailOptions::ResizeThumbnail)?.join()?;
    if t.Type()? != ThumbnailType::Image || t.Size()? < 100 {
        return Ok(None);
    }
    Ok(Some((t.ContentType()?.to_string(), all(&t.cast()?)?)))
}

/// The words in a document that Windows has a reader for: its search uses the same ones. Old Word, Excel and PowerPoint files come with
/// Windows. Such a reader wants a thread of its own, and when one breaks, only this helper program goes with it.
pub fn words(path: &str) -> String {
    let path = HSTRING::from(path.replace('/', "\\"));
    std::thread::spawn(move || unsafe { filtered(&path) }.unwrap_or_default()).join().unwrap_or_default()
}
unsafe fn filtered(path: &HSTRING) -> Result<String> {
    use windows::Win32::Storage::IndexServer::{IFilter, LoadIFilter, CHUNK_TEXT, FILTER_E_EMBEDDING_UNAVAILABLE, FILTER_E_LINK_UNAVAILABLE, FILTER_S_LAST_TEXT, STAT_CHUNK};
    use windows::Win32::System::Com::{CoInitializeEx, COINIT_APARTMENTTHREADED};
    const MOST: usize = 1_000_000;
    let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
    let mut found = std::ptr::null_mut();
    LoadIFilter(path, None, &mut found)?;
    let reader = IFilter::from_raw(found);
    let mut flags = 0u32;
    // Paragraphs, lines, hyphens and blanks in one spelling each; only the text itself.
    windows::core::HRESULT(reader.Init(1 | 2 | 4 | 8, &[], &mut flags)).ok()?;
    let (mut out, mut room, mut odd) = (String::new(), [0u16; 4096], 0);
    while out.len() < MOST {
        let mut chunk = STAT_CHUNK::default();
        let said = windows::core::HRESULT(reader.GetChunk(&mut chunk));
        if said == FILTER_E_EMBEDDING_UNAVAILABLE || said == FILTER_E_LINK_UNAVAILABLE {
            odd += 1;
            if odd > 1000 { break }
            continue;
        }
        if said.is_err() { break }
        if chunk.flags.0 & CHUNK_TEXT.0 == 0 { continue }
        match chunk.breakType.0 { 0 => {} 1 => out.push(' '), _ => out.push('\n') }
        while out.len() < MOST {
            let mut n = room.len() as u32 - 1;
            let said = windows::core::HRESULT(reader.GetText(&mut n, windows::core::PWSTR(room.as_mut_ptr())));
            if said.is_err() { break }
            out.push_str(&String::from_utf16_lossy(&room[..(n as usize).min(room.len())]).replace(['\0', '\r'], ""));
            if said == FILTER_S_LAST_TEXT { break }
        }
    }
    Ok(out)
}
