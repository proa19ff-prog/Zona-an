//! Only completed pieces may be evicted. Torrent names never become filesystem paths.
use anyhow::{Context, Result, ensure};
use librqbit::{
    ManagedTorrentShared, TorrentMetadata,
    storage::{BoxStorageFactory, StorageFactory, StorageFactoryExt, TorrentStorage},
};
use librqbit_core::lengths::ValidPieceIndex;
use lru::LruCache;
use std::{
    collections::HashMap,
    fs::File,
    io::{Read, Seek, SeekFrom, Write},
    path::Path,
    sync::{Arc, Mutex},
};

#[derive(Clone)]
pub(crate) struct Factory(pub Arc<Mutex<Cache>>);

impl StorageFactory for Factory {
    type Storage = Storage;
    fn create(&self, _: &ManagedTorrentShared, meta: &TorrentMetadata) -> Result<Storage> {
        Ok(Storage {
            cache: self.0.clone(),
            files: meta
                .file_infos
                .iter()
                .map(|f| (f.offset_in_torrent, f.len))
                .collect(),
        })
    }
    fn clone_box(&self) -> BoxStorageFactory {
        self.clone().boxed()
    }
}

pub(crate) struct Cache {
    file: File,
    piece: u64,
    slots: u64,
    used: u64,
    writing: HashMap<u64, u64>,
    complete: LruCache<u64, u64>,
    pub evictions: u64,
}
impl Cache {
    pub fn new(file: File, piece: u64, budget: u64) -> Result<Self> {
        ensure!(
            piece > 0 && budget >= piece,
            "cache is smaller than one piece"
        );
        Ok(Self {
            file,
            piece,
            slots: budget / piece,
            used: 0,
            writing: HashMap::new(),
            complete: LruCache::unbounded(),
            evictions: 0,
        })
    }
    fn slot(&mut self, key: u64, write: bool) -> Result<u64> {
        if let Some(slot) = self.writing.get(&key) {
            return Ok(*slot);
        }
        if !write {
            return self.complete.get(&key).copied().context("missing piece");
        }
        let slot = if let Some(slot) = self.complete.pop(&key) {
            slot
        } else if self.used < self.slots {
            self.used += 1;
            self.used - 1
        } else {
            let (_, slot) = self
                .complete
                .pop_lru()
                .context("all cache slots in flight")?;
            self.evictions += 1;
            slot
        };
        self.writing.insert(key, slot);
        Ok(slot)
    }
    fn finish(&mut self, key: u64) {
        if let Some(slot) = self.writing.remove(&key) {
            self.complete.put(key, slot);
        }
    }
    fn position(&mut self, offset: u64, write: bool) -> Result<u64> {
        let intra = offset % self.piece;
        let slot = self.slot(offset / self.piece, write)?;
        self.file.seek(SeekFrom::Start(slot * self.piece + intra))?;
        Ok(self.piece - intra)
    }
}

pub(crate) struct Storage {
    cache: Arc<Mutex<Cache>>,
    files: Vec<(u64, u64)>,
}
impl Storage {
    fn absolute(&self, id: usize, offset: u64, count: usize) -> Result<u64> {
        let &(start, len) = self.files.get(id).context("invalid file")?;
        ensure!(
            offset <= len && count as u64 <= len - offset,
            "outside file"
        );
        start.checked_add(offset).context("offset overflow")
    }
    fn lock(&self) -> Result<std::sync::MutexGuard<'_, Cache>> {
        self.cache.lock().map_err(|_| anyhow::anyhow!("cache lock"))
    }
}
impl TorrentStorage for Storage {
    fn init(&mut self, _: &ManagedTorrentShared, _: &TorrentMetadata) -> Result<()> {
        Ok(())
    }
    fn pread_exact(&self, id: usize, offset: u64, mut buf: &mut [u8]) -> Result<()> {
        let mut pos = self.absolute(id, offset, buf.len())?;
        let mut cache = self.lock()?;
        while !buf.is_empty() {
            let n = (cache.position(pos, false)? as usize).min(buf.len());
            cache.file.read_exact(&mut buf[..n])?;
            pos += n as u64;
            buf = &mut buf[n..];
        }
        Ok(())
    }
    fn pwrite_all(&self, id: usize, offset: u64, mut buf: &[u8]) -> Result<()> {
        let mut pos = self.absolute(id, offset, buf.len())?;
        let mut cache = self.lock()?;
        while !buf.is_empty() {
            let n = (cache.position(pos, true)? as usize).min(buf.len());
            cache.file.write_all(&buf[..n])?;
            pos += n as u64;
            buf = &buf[n..];
        }
        Ok(())
    }
    fn on_piece_completed(&self, id: ValidPieceIndex) -> Result<()> {
        self.lock()?.finish(u64::from(id.get()));
        Ok(())
    }
    fn remove_file(&self, _: usize, _: &Path) -> Result<()> {
        Ok(())
    }
    fn remove_directory_if_empty(&self, _: &Path) -> Result<()> {
        Ok(())
    }
    fn ensure_file_length(&self, _: usize, _: u64) -> Result<()> {
        Ok(())
    }
    fn take(&self) -> Result<Box<dyn TorrentStorage>> {
        Ok(Box::new(Self {
            cache: self.cache.clone(),
            files: self.files.clone(),
        }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn lru_respects_reads_and_capacity() -> Result<()> {
        let mut cache = Cache::new(tempfile::tempfile()?, 4, 9)?;
        for i in 0..2 {
            cache.position(4 * i, true)?;
            cache.file.write_all(&[i as u8; 4])?;
            cache.finish(i)
        }
        cache.position(0, false)?;
        cache.position(8, true)?;
        cache.file.write_all(&[2; 4])?;
        cache.finish(2);
        assert!(cache.position(4, false).is_err());
        assert_eq!(cache.file.metadata()?.len(), 8);
        assert_eq!(cache.evictions, 1);
        assert!(cache.position(0, false).is_ok());
        Ok(())
    }
    #[test]
    fn no_overwrite_in_flight() -> Result<()> {
        let mut cache = Cache::new(tempfile::tempfile()?, 4, 4)?;
        cache.position(0, true)?;
        assert!(cache.position(4, true).is_err());
        cache.finish(0);
        cache.position(4, true)?;
        Ok(())
    }
}
