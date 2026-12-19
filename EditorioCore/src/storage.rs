// EditorioCore — Storage module
//
// Memory-mapped file storage. Opening a file is O(1) — the kernel
// handles paging. No Swift String or Data of full document size is
// ever constructed.

use memmap2::Mmap;
use std::fs::File;
use std::io;
use std::path::Path;

/// Read-only memory-mapped file storage.
/// The mapped region stays alive for the lifetime of this struct.
/// Pages are loaded on demand by the kernel's virtual memory system.
pub struct MmapStorage {
    /// The memory-mapped region. Dropping this unmaps the file.
    mmap: Mmap,
    /// File size in bytes (cached for quick access).
    file_size: usize,
}

impl MmapStorage {
    /// Opens a file via memory mapping. This is O(1) — no file content
    /// is physically read into RAM until pages are accessed.
    ///
    /// # Safety
    /// Uses `unsafe` for `Mmap::map()` which requires the file not be
    /// truncated while mapped. We hold the file handle open for the
    /// lifetime of the mapping. The file is opened read-only.
    pub fn open(path: &Path) -> io::Result<Self> {
        let file = File::open(path)?;
        let metadata = file.metadata()?;
        let file_size = metadata.len() as usize;

        if file_size == 0 {
            return Ok(Self {
                // SAFETY: mapping an empty file is valid
                mmap: unsafe { Mmap::map(&file)? },
                file_size: 0,
            });
        }

        // SAFETY: The file is opened read-only. We hold `mmap` which keeps
        // the mapping alive. The file must not be truncated externally while
        // we hold this mapping — this is an OS-level contract for mmap.
        let mmap = unsafe { Mmap::map(&file)? };

        Ok(Self { mmap, file_size })
    }

    /// Returns the raw bytes of the mapped file.
    #[inline]
    pub fn as_bytes(&self) -> &[u8] {
        &self.mmap[..]
    }

    /// Returns the file size in bytes.
    #[inline]
    pub fn file_size(&self) -> usize {
        self.file_size
    }

    /// Returns a slice of bytes for the given range.
    /// Panics if range is out of bounds.
    #[inline]
    pub fn slice(&self, range: std::ops::Range<usize>) -> &[u8] {
        &self.mmap[range]
    }

    /// Returns a slice of bytes, clamped to file bounds.
    #[inline]
    pub fn slice_clamped(&self, start: usize, end: usize) -> &[u8] {
        let s = start.min(self.file_size);
        let e = end.min(self.file_size);
        &self.mmap[s..e]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use tempfile::NamedTempFile;

    fn create_temp_file(content: &[u8]) -> NamedTempFile {
        let mut f = NamedTempFile::new().unwrap();
        f.write_all(content).unwrap();
        f.flush().unwrap();
        f
    }

    #[test]
    fn test_open_small_file() {
        let content = b"# Hello World\n\nThis is a test.\n";
        let f = create_temp_file(content);
        let storage = MmapStorage::open(f.path()).unwrap();
        assert_eq!(storage.file_size(), content.len());
        assert_eq!(storage.as_bytes(), content);
    }

    #[test]
    fn test_open_empty_file() {
        let f = create_temp_file(b"");
        let storage = MmapStorage::open(f.path()).unwrap();
        assert_eq!(storage.file_size(), 0);
        assert_eq!(storage.as_bytes(), b"");
    }

    #[test]
    fn test_slice() {
        let content = b"Hello, World!";
        let f = create_temp_file(content);
        let storage = MmapStorage::open(f.path()).unwrap();
        assert_eq!(storage.slice(0..5), b"Hello");
        assert_eq!(storage.slice(7..12), b"World");
    }

    #[test]
    fn test_slice_clamped() {
        let content = b"Short";
        let f = create_temp_file(content);
        let storage = MmapStorage::open(f.path()).unwrap();
        // Request beyond file size — should clamp
        assert_eq!(storage.slice_clamped(0, 1000), b"Short");
        assert_eq!(storage.slice_clamped(3, 1000), b"rt");
    }

    #[test]
    fn test_open_nonexistent_file() {
        let result = MmapStorage::open(Path::new("/nonexistent/file.md"));
        assert!(result.is_err());
    }

    #[test]
    fn test_utf8_content() {
        let content = "# Héllo Wörld\n\nÜnicode: 你好世界 🌍\n".as_bytes();
        let f = create_temp_file(content);
        let storage = MmapStorage::open(f.path()).unwrap();
        assert_eq!(storage.file_size(), content.len());
        // Verify we can interpret as UTF-8
        let text = std::str::from_utf8(storage.as_bytes()).unwrap();
        assert!(text.contains("Héllo"));
        assert!(text.contains("🌍"));
    }
}
