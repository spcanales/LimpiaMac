use crate::{child, directory, errno, guarded, metadata};
use libc::{c_char, c_void};
use sha2::{Digest, Sha256};
use std::ffi::{CStr, CString};
use std::io::Read;
use std::os::fd::{AsRawFd, BorrowedFd};

#[no_mangle]
unsafe extern "C" fn lm_sha256(
    fd: i32,
    size: i64,
    output: *mut u8,
    cancel: extern "C" fn(*mut c_void) -> i32,
    context: *mut c_void,
) -> i32 {
    guarded(|| {
        if fd < 0 || size < 0 || output.is_null() {
            return Err(libc::EINVAL);
        }
        // The caller pins and revalidates the original descriptor and resource fork.
        let mut file = std::fs::File::from(
            BorrowedFd::borrow_raw(fd)
                .try_clone_to_owned()
                .map_err(|_| errno())?,
        );
        let mut buffer = vec![0u8; 1024 * 1024];
        let mut hash = Sha256::new();
        let mut left = size;
        loop {
            if cancel(context) != 0 {
                return Err(libc::ECANCELED);
            }
            match file.read(&mut buffer) {
                Ok(0) => break,
                Ok(n) => {
                    left -= n as i64;
                    if left < 0 {
                        return Err(libc::ESTALE);
                    }
                    hash.update(&buffer[..n]);
                }
                Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(e) => return Err(e.raw_os_error().unwrap_or(libc::EIO)),
            }
        }
        if left != 0 {
            return Err(libc::ESTALE);
        }
        output.copy_from_nonoverlapping(hash.finalize().as_ptr(), 32);
        Ok(())
    })
}

#[repr(C)]
struct Stamp {
    device: i32,
    inode: u64,
    size: i64,
    mtime: i64,
    mnsec: i64,
    ctime: i64,
    cnsec: i64,
    allocated: i64,
    cutoff: i64,
}

fn component(name: &[u8]) -> Result<CString, i32> {
    if matches!(name, b"" | b"." | b"..") || name.contains(&b'/') {
        return Err(libc::EINVAL);
    }
    CString::new(name).map_err(|_| libc::EINVAL)
}

fn remove(root: &[u8], relative: &[u8], chain: &[u64], stamp: &Stamp) -> Result<(), i32> {
    let root = root.strip_prefix(b"/").ok_or(libc::EINVAL)?;
    let mut dir = directory(libc::AT_FDCWD, c"/")?;
    for part in root.split(|&b| b == b'/') {
        dir = directory(dir.as_raw_fd(), &component(part)?)?;
    }
    let uid = unsafe { libc::getuid() };
    let mut parts = relative.split(|&b| b == b'/');
    let mut name = None;
    for &inode in chain {
        let info = metadata(dir.as_raw_fd())?;
        if info.st_dev != stamp.device || info.st_ino != inode || info.st_uid != uid {
            return Err(libc::ESTALE);
        }
        let part = component(parts.next().ok_or(libc::EINVAL)?)?;
        if parts.clone().next().is_none() {
            name = Some(part);
        } else {
            dir = directory(dir.as_raw_fd(), &part)?;
        }
    }
    let name = name.ok_or(libc::EINVAL)?;
    let info = child(dir.as_raw_fd(), &name)?;
    if info.st_mode & libc::S_IFMT != libc::S_IFREG
        || info.st_nlink != 1
        || info.st_flags != 0
        || info.st_uid != uid
        || info.st_dev != stamp.device
        || info.st_ino != stamp.inode
        || info.st_size <= 0
        || info.st_size != stamp.size
        || info.st_blocks <= 0
        || info.st_blocks.checked_mul(512) != Some(stamp.allocated)
        || info.st_mtime != stamp.mtime
        || info.st_mtime_nsec != stamp.mnsec
        || info.st_ctime != stamp.ctime
        || info.st_ctime_nsec != stamp.cnsec
        || info.st_atime >= stamp.cutoff
        || info.st_mtime >= stamp.cutoff
    {
        return Err(libc::ESTALE);
    }
    if unsafe { libc::unlinkat(dir.as_raw_fd(), name.as_ptr(), 0) } != 0 {
        return Err(errno());
    }
    Ok(())
}

#[no_mangle]
unsafe extern "C" fn lm_remove(
    root: *const c_char,
    relative: *const c_char,
    directories: *const u64,
    depth: usize,
    stamp: *const Stamp,
) -> i32 {
    guarded(|| {
        if root.is_null()
            || relative.is_null()
            || directories.is_null()
            || stamp.is_null()
            || !(1..=128).contains(&depth)
        {
            return Err(libc::EINVAL);
        }
        remove(
            CStr::from_ptr(root).to_bytes(),
            CStr::from_ptr(relative).to_bytes(),
            std::slice::from_raw_parts(directories, depth),
            &*stamp,
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn components_are_single_relative_names() {
        for name in ["", "/", ".", "..", "../data", "a/b", "a\0b"] {
            assert!(component(name.as_bytes()).is_err());
        }
        assert!(component("música.cache".as_bytes()).is_ok());
    }
}
