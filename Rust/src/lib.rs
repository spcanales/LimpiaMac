//! macOS engine for the opt-in SwiftUI build. See Bridge/engine.h for the C ABI.
#![cfg(target_os = "macos")]

mod files;
mod walk;
use std::panic::{catch_unwind, AssertUnwindSafe};

fn guarded(operation: impl FnOnce() -> Result<(), i32>) -> i32 {
    match catch_unwind(AssertUnwindSafe(operation)) {
        Ok(Ok(())) => 0,
        Ok(Err(code)) => code,
        Err(_) => libc::EIO,
    }
}

fn errno() -> i32 {
    std::io::Error::last_os_error()
        .raw_os_error()
        .unwrap_or(libc::EIO)
}

fn metadata(fd: i32) -> Result<libc::stat, i32> {
    let mut info = std::mem::MaybeUninit::uninit();
    if unsafe { libc::fstat(fd, info.as_mut_ptr()) } != 0 {
        return Err(errno());
    }
    Ok(unsafe { info.assume_init() })
}

fn child(fd: i32, name: &std::ffi::CStr) -> Result<libc::stat, i32> {
    let mut info = std::mem::MaybeUninit::uninit();
    if unsafe {
        libc::fstatat(
            fd,
            name.as_ptr(),
            info.as_mut_ptr(),
            libc::AT_SYMLINK_NOFOLLOW,
        )
    } != 0
    {
        return Err(errno());
    }
    Ok(unsafe { info.assume_init() })
}

fn directory(fd: i32, name: &std::ffi::CStr) -> Result<std::os::fd::OwnedFd, i32> {
    use std::os::fd::{FromRawFd, OwnedFd};
    let next = unsafe {
        libc::openat(
            fd,
            name.as_ptr(),
            libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC,
        )
    };
    if next < 0 {
        return Err(errno());
    }
    Ok(unsafe { OwnedFd::from_raw_fd(next) })
}
