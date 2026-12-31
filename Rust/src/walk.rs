use crate::{child, directory, errno, guarded, metadata};
use libc::{c_char, c_void, stat};
use serde::Deserialize;
use std::collections::HashSet;
use std::ffi::CStr;
use std::os::fd::AsRawFd;
use std::ptr;
use std::time::Instant;

const SF_DATALESS: u32 = 0x40000000; // Darwin sys/stat.h

#[repr(C)]
#[derive(Clone, Copy)]
enum Event {
    Check,
    AcceptDirectory,
    Enter,
    Leave,
    File,
    Error,
    Depth,
    Replaced,
    Folder,
}

type Visitor = extern "C" fn(*mut c_void, Event, *const c_char, *const stat, i64, i64) -> i32;

#[repr(C)]
struct Totals {
    skipped: i64,
    observed: i64,
    bytes: i64,
}

#[derive(Default)]
struct Session {
    seen: HashSet<(i32, u64)>,
    observed: HashSet<(i32, u64)>,
    folders: HashSet<(i32, u64)>,
}

#[derive(Deserialize)]
struct Plan {
    #[serde(default)]
    inventory: bool,
    files: bool,
    system: bool,
    measure: bool,
    containers: bool,
    cutoff: i64,
    interval: f64,
    rules: Option<Vec<Vec<String>>>,
    excluded: Vec<Vec<String>>,
    paths: HashSet<String>,
    protected: HashSet<String>,
    extensions: Option<HashSet<String>>,
}

// A star matches the suffix of exactly one component. Navigation may stop
// before a rule ends, but file eligibility requires the entire prefix.
fn matches(rule: &[String], path: &[String], next: Option<&str>, complete: bool) -> bool {
    if complete && rule.len() > path.len() + usize::from(next.is_some()) {
        return false;
    }
    rule.iter()
        .zip(path.iter().map(String::as_str).chain(next))
        .all(|(pattern, value)| match pattern.strip_suffix('*') {
            Some(prefix) => value.starts_with(prefix),
            None => pattern == value,
        })
}

struct Stream(*mut libc::DIR);
impl Stream {
    fn open(fd: i32) -> Result<Self, i32> {
        let copy = unsafe { libc::dup(fd) };
        if copy < 0 {
            return Err(errno());
        }
        let stream = unsafe { libc::fdopendir(copy) };
        if stream.is_null() {
            let err = errno();
            unsafe {
                libc::close(copy);
            }
            return Err(err);
        }
        Ok(Self(stream))
    }

    fn next(&mut self) -> Result<Option<&CStr>, i32> {
        // readdir owns the returned bytes until the next call on this stream.
        unsafe {
            *libc::__error() = 0;
            let item = libc::readdir(self.0);
            if item.is_null() {
                let code = *libc::__error();
                return if code == 0 { Ok(None) } else { Err(code) };
            }
            Ok(Some(CStr::from_ptr(ptr::addr_of!((*item).d_name).cast())))
        }
    }
}
impl Drop for Stream {
    fn drop(&mut self) {
        unsafe {
            libc::closedir(self.0);
        }
    }
}

struct Walk<'a> {
    session: &'a mut Session,
    plan: Option<Plan>,
    totals: &'a mut Totals,
    context: *mut c_void,
    visitor: Visitor,
    uid: u32,
    device: i32,
    minimum: i64,
    path: Vec<String>,
    visited: i64,
    last: Instant,
    cancelled: bool,
}

impl Walk<'_> {
    fn send(&self, event: Event, name: Option<&CStr>, info: Option<&stat>, a: i64, b: i64) -> bool {
        (self.visitor)(
            self.context,
            event,
            name.map_or(ptr::null(), CStr::as_ptr),
            info.map_or(ptr::null(), ptr::from_ref),
            a,
            b,
        ) != 0
    }

    fn fail(&self, name: Option<&CStr>, code: i32) {
        self.send(Event::Error, name, None, code.into(), 0);
    }

    fn check(&mut self) -> bool {
        let interval = self.plan.as_ref().map_or(0.2, |p| p.interval);
        if interval > 0.0 && self.visited % 64 != 0 {
            return false;
        }
        let report = self.last.elapsed().as_secs_f64() >= interval;
        if report {
            self.last = Instant::now();
        }
        self.cancelled = self.send(
            Event::Check,
            None,
            None,
            if report { self.visited } else { -1 },
            self.totals.bytes,
        );
        self.cancelled
    }

    fn walk(&mut self, fd: i32, node: &stat) {
        let personal = self.plan.is_none();
        if self.path.len() + usize::from(personal) >= 128 {
            self.send(Event::Depth, None, None, 0, 0);
            return;
        }
        if personal && !self.session.folders.insert((node.st_dev, node.st_ino)) {
            return;
        }
        let mut stream = match Stream::open(fd) {
            Ok(value) => value,
            Err(e) => return self.fail(None, e),
        };
        let rules = self.plan.as_ref().and_then(|p| p.rules.as_ref());
        let matched = rules
            .and_then(|list| list.iter().find(|r| matches(r, &self.path, None, true)))
            .map(Vec::len);
        let inside = rules.is_none() || matched.is_some();
        let measure = self
            .plan
            .as_ref()
            .is_some_and(|p| p.measure)
            .then_some(matched)
            .flatten();
        let system = self.plan.as_ref().is_some_and(|p| p.system);
        while !self.cancelled {
            let raw = match stream.next() {
                Ok(Some(value)) => value,
                Ok(None) => return,
                Err(e) => return self.fail(None, e),
            };
            let Ok(name) = raw.to_str() else { continue };
            if name == "." || name == ".." || (personal && name.starts_with('.')) {
                continue;
            }
            self.visited += 1;
            if self.check() {
                return;
            }
            if let Some(plan) = self.plan.as_ref().filter(|p| !p.inventory) {
                if !inside
                    && !plan
                        .rules
                        .iter()
                        .flatten()
                        .any(|r| matches(r, &self.path, Some(name), false))
                {
                    continue;
                }
                let folded = name.to_lowercase();
                if plan.protected.contains(&folded)
                    || folded.starts_with("nugetscratch")
                    || plan
                        .excluded
                        .iter()
                        .any(|r| matches(r, &self.path, Some(name), true))
                    || (!plan.paths.is_empty()
                        && plan.paths.contains(
                            &self
                                .path
                                .iter()
                                .map(String::as_str)
                                .chain([name])
                                .collect::<Vec<_>>()
                                .join("/")
                                .to_lowercase(),
                        ))
                {
                    self.totals.skipped += 1;
                    continue;
                }
                if plan.containers
                    && plan.rules.is_none()
                    && (1..4).contains(&self.path.len())
                    && name != ["Data", "Library", "Caches"][self.path.len() - 1]
                {
                    continue;
                }
            }
            let info = match child(fd, raw) {
                Ok(value) => value,
                Err(e) => {
                    self.fail(Some(raw), e);
                    continue;
                }
            };
            if (!system && info.st_uid != self.uid)
                || info.st_dev != self.device
                || info.st_flags & (SF_DATALESS | if personal { libc::UF_HIDDEN } else { 0 }) != 0
            {
                self.totals.skipped += 1;
                continue;
            }
            match info.st_mode & libc::S_IFMT {
                libc::S_IFDIR => {
                    if personal && !self.send(Event::AcceptDirectory, Some(raw), None, 0, 0) {
                        self.totals.skipped += 1;
                        continue;
                    }
                    let next = match directory(fd, raw) {
                        Ok(value) => value,
                        Err(e) => {
                            self.fail(Some(raw), e);
                            continue;
                        }
                    };
                    let opened = match metadata(next.as_raw_fd()) {
                        Ok(value) => value,
                        Err(e) => {
                            self.fail(Some(raw), e);
                            continue;
                        }
                    };
                    if opened.st_dev != info.st_dev || opened.st_ino != info.st_ino {
                        self.send(Event::Replaced, Some(raw), None, 0, 0);
                        continue;
                    }
                    self.send(Event::Enter, Some(raw), Some(&opened), 0, 0);
                    self.path.push(name.to_owned());
                    self.walk(next.as_raw_fd(), &opened);
                    self.path.pop();
                    self.send(Event::Leave, None, None, 0, 0);
                }
                libc::S_IFREG
                    if !self
                        .plan
                        .as_ref()
                        .is_some_and(|p| p.containers && self.path.len() < 4) =>
                {
                    if inside {
                        self.file(raw, name, &info, measure);
                    }
                }
                _ => self.totals.skipped += 1,
            }
        }
    }

    fn file(&mut self, raw: &CStr, name: &str, info: &stat, measure: Option<usize>) {
        let key = (info.st_dev, info.st_ino);
        let bytes = info.st_blocks.max(0).saturating_mul(512);
        if let Some(p) = &self.plan {
            if p.inventory {
                self.totals.observed += 1;
                self.totals.bytes += bytes;
                return;
            }
            if let Some(extensions) = &p.extensions {
                let ext = std::path::Path::new(name)
                    .extension()
                    .and_then(|s| s.to_str())
                    .unwrap_or_default();
                if !extensions.contains(&ext.to_lowercase()) {
                    self.totals.skipped += 1;
                    return;
                }
            }
            if info.st_flags == 0 && self.session.observed.insert(key) {
                self.totals.observed += 1;
                self.totals.bytes += bytes;
                if let Some(depth) = measure.filter(|_| bytes > 0) {
                    self.send(Event::Folder, None, None, depth as i64, bytes);
                }
            }
            if !p.files {
                return;
            }
            if info.st_nlink != 1
                || info.st_flags != 0
                || info.st_size <= 0
                || bytes == 0
                || info.st_mtime >= p.cutoff
                || info.st_atime >= p.cutoff
                || self.session.seen.contains(&key)
            {
                self.totals.skipped += 1;
                return;
            }
        } else {
            if info.st_nlink != 1 || info.st_flags & !libc::UF_COMPRESSED != 0 || info.st_size <= 0
            {
                self.totals.skipped += 1;
                return;
            }
            self.totals.observed += 1;
            if bytes < self.minimum || self.session.seen.contains(&key) {
                return;
            }
        }
        if self.send(Event::File, Some(raw), Some(info), bytes, 0) {
            self.session.seen.insert(key);
        }
    }
}

#[no_mangle]
extern "C" fn lm_session() -> *mut Session {
    Box::into_raw(Box::default())
}

#[no_mangle]
unsafe extern "C" fn lm_free(session: *mut Session) {
    if !session.is_null() {
        drop(Box::from_raw(session));
    }
}

#[no_mangle]
unsafe extern "C" fn lm_walk(
    session: *mut Session,
    fd: i32,
    plan: *const u8,
    len: usize,
    minimum: i64,
    totals: *mut Totals,
    visitor: Visitor,
    context: *mut c_void,
) -> i32 {
    guarded(|| {
        if session.is_null() || fd < 0 || totals.is_null() || context.is_null() {
            return Err(libc::EINVAL);
        }
        let root = metadata(fd)?;
        let plan = if plan.is_null() {
            None
        } else {
            Some(
                serde_json::from_slice(std::slice::from_raw_parts(plan, len))
                    .map_err(|_| libc::EINVAL)?,
            )
        };
        let mut walk = Walk {
            session: &mut *session,
            plan,
            minimum,
            totals: &mut *totals,
            visitor,
            context,
            uid: libc::getuid(),
            device: root.st_dev,
            path: Vec::new(),
            visited: 0,
            last: Instant::now(),
            cancelled: false,
        };
        walk.walk(fd, &root);
        Ok(())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn wildcard_requires_every_level_for_eligibility() {
        let rule = vec!["Profile *".to_owned(), "Cache".to_owned()];
        let path = vec!["Profile 4".to_owned()];
        assert!(matches(&rule, &path, None, false));
        assert!(!matches(&rule, &path, None, true));
        assert!(matches(&rule, &path, Some("Cache"), true));
        assert!(!matches(&rule, &path, Some("CacheX"), true));
        assert!(!matches(&rule, &path, Some("Backup"), false));
    }
}
