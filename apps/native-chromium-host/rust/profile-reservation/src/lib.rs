#![deny(unsafe_op_in_unsafe_fn)]

use std::ffi::c_void;
use std::os::raw::{c_int, c_uchar};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;

const ERROR_NONE: c_int = 0;
#[cfg(any(unix, windows))]
const ERROR_BUSY: c_int = 1;
const ERROR_UNSAFE: c_int = 2;
const ERROR_FAILED: c_int = 3;

#[cfg(unix)]
const MAX_PROFILE_PATH_BYTES: usize = 4096;
#[cfg(windows)]
const MAX_PROFILE_PATH_BYTES: usize = 32_760 * 4;
#[cfg(not(any(unix, windows)))]
const MAX_PROFILE_PATH_BYTES: usize = 32_760 * 4;

#[cfg(unix)]
mod platform {
    use super::{c_int, ERROR_BUSY, ERROR_FAILED, ERROR_UNSAFE};
    use sha2::{Digest, Sha256};
    use std::ffi::{c_void, CString, OsStr};
    use std::fs;
    use std::os::fd::{AsRawFd, FromRawFd, OwnedFd};
    use std::os::unix::ffi::OsStrExt;
    use std::path::Path;

    pub struct Reservation {
        parent_fd: OwnedFd,
        lock_fd: OwnedFd,
        parent_path: CString,
        lock_name: CString,
        parent_dev: libc::dev_t,
        parent_ino: libc::ino_t,
        lock_dev: libc::dev_t,
        lock_ino: libc::ino_t,
    }

    fn same(left: &libc::stat, right: &libc::stat) -> bool {
        left.st_dev == right.st_dev && left.st_ino == right.st_ino
    }

    fn private_directory(metadata: &libc::stat) -> bool {
        metadata.st_mode & libc::S_IFMT == libc::S_IFDIR
            && metadata.st_uid == unsafe { libc::geteuid() }
            && metadata.st_mode & 0o7777 == 0o700
    }

    fn private_lock(metadata: &libc::stat) -> bool {
        metadata.st_mode & libc::S_IFMT == libc::S_IFREG
            && metadata.st_uid == unsafe { libc::geteuid() }
            && metadata.st_nlink == 1
            && metadata.st_mode & 0o7777 == 0o600
            && metadata.st_size == 0
    }

    fn lock_name(path: &[u8]) -> CString {
        let digest = Sha256::digest(path);
        let mut name = Vec::with_capacity(b".kestrel-profile-".len() + 64 + b".lock".len());
        name.extend_from_slice(b".kestrel-profile-");
        const HEX: &[u8; 16] = b"0123456789abcdef";
        for byte in digest {
            name.push(HEX[(byte >> 4) as usize]);
            name.push(HEX[(byte & 0x0f) as usize]);
        }
        name.extend_from_slice(b".lock");
        CString::new(name).expect("generated lock name has no NUL bytes")
    }

    fn unsafe_path(path: &[u8]) -> bool {
        if path.is_empty() || path.len() > 4096 || path[0] != b'/' || path[path.len() - 1] == b'/' {
            return true;
        }
        path.iter().enumerate().any(|(index, byte)| {
            *byte < 32
                || *byte == 127
                || (*byte == 0xc2
                    && path
                        .get(index + 1)
                        .is_some_and(|next| (0x80..=0x9f).contains(next)))
                || *byte == 0
        })
    }

    fn stat_fd(fd: i32) -> Result<libc::stat, c_int> {
        let mut metadata = unsafe { std::mem::zeroed::<libc::stat>() };
        if unsafe { libc::fstat(fd, &mut metadata) } != 0 {
            return Err(ERROR_UNSAFE);
        }
        Ok(metadata)
    }

    fn stat_at(parent_fd: i32, name: &CString) -> Result<libc::stat, c_int> {
        let mut metadata = unsafe { std::mem::zeroed::<libc::stat>() };
        if unsafe {
            libc::fstatat(
                parent_fd,
                name.as_ptr(),
                &mut metadata,
                libc::AT_SYMLINK_NOFOLLOW,
            )
        } != 0
        {
            return Err(ERROR_UNSAFE);
        }
        Ok(metadata)
    }

    impl Reservation {
        pub fn acquire(path: &[u8]) -> Result<Box<Self>, c_int> {
            if unsafe_path(path) {
                return Err(ERROR_UNSAFE);
            }

            let requested = Path::new(OsStr::from_bytes(path));
            let canonical = fs::canonicalize(requested).map_err(|_| ERROR_UNSAFE)?;
            if canonical.as_os_str().as_bytes() != path {
                return Err(ERROR_UNSAFE);
            }

            let slash = path
                .iter()
                .rposition(|byte| *byte == b'/')
                .ok_or(ERROR_UNSAFE)?;
            if slash == 0 || slash + 1 == path.len() {
                return Err(ERROR_UNSAFE);
            }
            let parent_path = CString::new(&path[..slash]).map_err(|_| ERROR_UNSAFE)?;
            let child = CString::new(&path[slash + 1..]).map_err(|_| ERROR_UNSAFE)?;
            let parent_fd = unsafe {
                libc::open(
                    parent_path.as_ptr(),
                    libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC,
                )
            };
            if parent_fd < 0 {
                return Err(ERROR_UNSAFE);
            }
            let parent_fd = unsafe { OwnedFd::from_raw_fd(parent_fd) };

            let parent = stat_fd(parent_fd.as_raw_fd())?;
            let named_parent = {
                let mut metadata = unsafe { std::mem::zeroed::<libc::stat>() };
                if unsafe { libc::lstat(parent_path.as_ptr(), &mut metadata) } != 0 {
                    return Err(ERROR_UNSAFE);
                }
                metadata
            };
            if !private_directory(&parent)
                || !private_directory(&named_parent)
                || !same(&parent, &named_parent)
            {
                return Err(ERROR_UNSAFE);
            }

            let named_root = stat_at(parent_fd.as_raw_fd(), &child)?;
            if !private_directory(&named_root) {
                return Err(ERROR_UNSAFE);
            }
            let root_fd = unsafe {
                libc::openat(
                    parent_fd.as_raw_fd(),
                    child.as_ptr(),
                    libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC,
                )
            };
            if root_fd < 0 {
                return Err(ERROR_UNSAFE);
            }
            let root_fd = unsafe { OwnedFd::from_raw_fd(root_fd) };
            let root = stat_fd(root_fd.as_raw_fd())?;
            if !private_directory(&root) || !same(&root, &named_root) {
                return Err(ERROR_UNSAFE);
            }
            drop(root_fd);

            let lock_name = lock_name(path);
            let created = unsafe {
                libc::openat(
                    parent_fd.as_raw_fd(),
                    lock_name.as_ptr(),
                    libc::O_RDWR
                        | libc::O_CREAT
                        | libc::O_EXCL
                        | libc::O_NOFOLLOW
                        | libc::O_CLOEXEC
                        | libc::O_NONBLOCK,
                    0o600,
                )
            };
            let lock_fd = if created >= 0 {
                if unsafe { libc::fchmod(created, 0o600) } != 0 {
                    unsafe { libc::close(created) };
                    return Err(ERROR_FAILED);
                }
                created
            } else if std::io::Error::last_os_error().raw_os_error() == Some(libc::EEXIST) {
                unsafe {
                    libc::openat(
                        parent_fd.as_raw_fd(),
                        lock_name.as_ptr(),
                        libc::O_RDWR | libc::O_NOFOLLOW | libc::O_CLOEXEC | libc::O_NONBLOCK,
                    )
                }
            } else {
                -1
            };
            if lock_fd < 0 {
                return Err(ERROR_UNSAFE);
            }
            let lock_fd = unsafe { OwnedFd::from_raw_fd(lock_fd) };

            let lock = stat_fd(lock_fd.as_raw_fd())?;
            let named_lock = stat_at(parent_fd.as_raw_fd(), &lock_name)?;
            if !private_lock(&lock) || !private_lock(&named_lock) || !same(&lock, &named_lock) {
                return Err(ERROR_UNSAFE);
            }
            let root_after = stat_at(parent_fd.as_raw_fd(), &child)?;
            if !private_directory(&root_after) || !same(&root, &root_after) {
                return Err(ERROR_UNSAFE);
            }

            if unsafe { libc::flock(lock_fd.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
                let error = std::io::Error::last_os_error().raw_os_error();
                return Err(
                    if error == Some(libc::EWOULDBLOCK) || error == Some(libc::EAGAIN) {
                        ERROR_BUSY
                    } else {
                        ERROR_FAILED
                    },
                );
            }

            let reservation = Box::new(Self {
                parent_fd,
                lock_fd,
                parent_path,
                lock_name,
                parent_dev: parent.st_dev,
                parent_ino: parent.st_ino,
                lock_dev: lock.st_dev,
                lock_ino: lock.st_ino,
            });
            if !reservation.is_current() {
                return Err(ERROR_UNSAFE);
            }
            let root_after = stat_at(reservation.parent_fd.as_raw_fd(), &child)?;
            if !private_directory(&root_after) || !same(&root, &root_after) {
                return Err(ERROR_UNSAFE);
            }
            Ok(reservation)
        }

        pub fn is_current(&self) -> bool {
            let Ok(parent) = stat_fd(self.parent_fd.as_raw_fd()) else {
                return false;
            };
            let named_parent = {
                let mut metadata = unsafe { std::mem::zeroed::<libc::stat>() };
                if unsafe { libc::lstat(self.parent_path.as_ptr(), &mut metadata) } != 0 {
                    return false;
                }
                metadata
            };
            let Ok(lock) = stat_fd(self.lock_fd.as_raw_fd()) else {
                return false;
            };
            let Ok(named_lock) = stat_at(self.parent_fd.as_raw_fd(), &self.lock_name) else {
                return false;
            };
            private_directory(&parent)
                && private_directory(&named_parent)
                && same(&parent, &named_parent)
                && parent.st_dev == self.parent_dev
                && parent.st_ino == self.parent_ino
                && private_lock(&lock)
                && private_lock(&named_lock)
                && same(&lock, &named_lock)
                && lock.st_dev == self.lock_dev
                && lock.st_ino == self.lock_ino
        }
    }

    pub fn acquire(path: &[u8]) -> Result<Box<Reservation>, c_int> {
        Reservation::acquire(path)
    }

    pub unsafe fn is_current(handle: *const c_void) -> bool {
        !handle.is_null() && unsafe { (&*handle.cast::<Reservation>()).is_current() }
    }

    pub unsafe fn release(handle: *mut c_void) {
        if !handle.is_null() {
            drop(unsafe { Box::from_raw(handle.cast::<Reservation>()) });
        }
    }
}

#[cfg(windows)]
#[path = "windows.rs"]
mod platform;

#[cfg(not(any(unix, windows)))]
mod platform {
    use super::ERROR_FAILED;
    use std::ffi::c_void;
    use std::os::raw::c_int;

    pub struct Reservation;

    pub fn acquire(_path: &[u8]) -> Result<Box<Reservation>, c_int> {
        Err(ERROR_FAILED)
    }

    pub unsafe fn is_current(_handle: *const c_void) -> bool {
        false
    }

    pub unsafe fn release(_handle: *mut c_void) {}
}

/// Acquires a private profile fence and returns an opaque handle owned by the caller.
/// The profile must already exist as an owner-only directory next to an owner-only parent.
///
/// # Safety
/// When `path_length` is nonzero, `path` must point to that many readable bytes.
/// When `error` is non-null, it must point to a writable `c_int`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_profile_reservation_acquire(
    path: *const c_uchar,
    path_length: usize,
    error: *mut c_int,
) -> *mut c_void {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if path.is_null() || path_length == 0 || path_length > MAX_PROFILE_PATH_BYTES {
            return Err(ERROR_UNSAFE);
        }
        let path = unsafe { std::slice::from_raw_parts(path, path_length) };
        platform::acquire(path).map(|reservation| Box::into_raw(reservation).cast())
    }));
    match result {
        Ok(Ok(handle)) => {
            if !error.is_null() {
                unsafe { *error = ERROR_NONE };
            }
            handle
        }
        Ok(Err(code)) => {
            if !error.is_null() {
                unsafe { *error = code };
            }
            ptr::null_mut()
        }
        Err(_) => {
            if !error.is_null() {
                unsafe { *error = ERROR_FAILED };
            }
            ptr::null_mut()
        }
    }
}

/// Checks that the held fence and its parent still match the original objects.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_profile_reservation_is_current(handle: *const c_void) -> c_int {
    catch_unwind(AssertUnwindSafe(|| unsafe { platform::is_current(handle) }))
        .map(|current| i32::from(current))
        .unwrap_or(0)
}

/// Releases an opaque reservation returned by `kestrel_profile_reservation_acquire`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kestrel_profile_reservation_release(handle: *mut c_void) {
    let _ = catch_unwind(AssertUnwindSafe(|| unsafe { platform::release(handle) }));
}

#[cfg(test)]
mod ffi_tests {
    use super::{kestrel_profile_reservation_acquire, ERROR_UNSAFE, MAX_PROFILE_PATH_BYTES};

    #[test]
    fn ffi_rejects_oversized_paths_before_profile_resolution() {
        let oversized_path = vec![b'x'; MAX_PROFILE_PATH_BYTES + 1];
        let mut error = 0;
        let handle = unsafe {
            kestrel_profile_reservation_acquire(
                oversized_path.as_ptr(),
                oversized_path.len(),
                &mut error,
            )
        };
        assert!(handle.is_null());
        assert_eq!(error, ERROR_UNSAFE);
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::{platform, ERROR_BUSY, ERROR_UNSAFE};
    use sha2::{Digest, Sha256};
    use std::fs;
    use std::os::unix::fs::PermissionsExt;
    use std::path::{Path, PathBuf};
    use std::sync::atomic::{AtomicUsize, Ordering};

    static NEXT_TREE: AtomicUsize = AtomicUsize::new(0);

    struct TestTree(PathBuf);

    impl TestTree {
        fn new() -> Self {
            let id = NEXT_TREE.fetch_add(1, Ordering::Relaxed);
            let path = fs::canonicalize(std::env::temp_dir())
                .expect("resolve test temp directory")
                .join(format!(
                    "kestrel-profile-reservation-{}-{id}",
                    std::process::id()
                ));
            fs::create_dir(&path).expect("create test root");
            fs::set_permissions(&path, fs::Permissions::from_mode(0o700))
                .expect("secure test root");
            Self(path)
        }

        fn profile(&self) -> PathBuf {
            let parent = self.0.join("parent");
            let profile = parent.join("profile");
            fs::create_dir(&parent).expect("create private parent");
            fs::set_permissions(&parent, fs::Permissions::from_mode(0o700)).expect("secure parent");
            fs::create_dir(&profile).expect("create profile");
            fs::set_permissions(&profile, fs::Permissions::from_mode(0o700))
                .expect("secure profile");
            profile
        }

        fn lock(path: &Path) -> PathBuf {
            let digest = Sha256::digest(path.as_os_str().as_encoded_bytes());
            let mut name = String::from(".kestrel-profile-");
            for byte in digest {
                name.push_str(&format!("{byte:02x}"));
            }
            name.push_str(".lock");
            path.parent().expect("profile parent").join(name)
        }
    }

    impl Drop for TestTree {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn reservation_holds_exclusive_lock_and_releases_it_on_drop() {
        let tree = TestTree::new();
        let profile = tree.profile();
        let path = profile.as_os_str().as_encoded_bytes();
        let first = platform::acquire(path).expect("acquire private profile");
        assert!(first.is_current());
        assert_eq!(platform::acquire(path).err(), Some(ERROR_BUSY));
        drop(first);
        assert!(platform::acquire(path)
            .expect("reacquire after drop")
            .is_current());
    }

    #[test]
    fn reservation_detects_replaced_parent_and_lock() {
        let tree = TestTree::new();
        let profile = tree.profile();
        let parent = profile.parent().expect("profile parent");
        let held = platform::acquire(profile.as_os_str().as_encoded_bytes()).expect("acquire");
        let displaced_lock = parent.join("displaced-lock");
        fs::rename(TestTree::lock(&profile), &displaced_lock).expect("move held lock");
        fs::write(TestTree::lock(&profile), []).expect("replace lock");
        fs::set_permissions(TestTree::lock(&profile), fs::Permissions::from_mode(0o600))
            .expect("secure replacement");
        assert!(!held.is_current());
        drop(held);

        let held =
            platform::acquire(profile.as_os_str().as_encoded_bytes()).expect("acquire again");
        let moved_parent = tree.0.join("moved-parent");
        fs::rename(parent, &moved_parent).expect("move held parent");
        fs::create_dir(parent).expect("replace parent");
        fs::set_permissions(parent, fs::Permissions::from_mode(0o700))
            .expect("secure replacement parent");
        assert!(!held.is_current());
    }

    #[test]
    fn reservation_rejects_symlink_profile_and_nonprivate_directories() {
        let tree = TestTree::new();
        let profile = tree.profile();
        let parent = profile.parent().expect("profile parent");
        let real = parent.join("real-profile");
        fs::rename(&profile, &real).expect("rename profile");
        std::os::unix::fs::symlink(&real, &profile).expect("symlink profile");
        assert_eq!(
            platform::acquire(profile.as_os_str().as_encoded_bytes()).err(),
            Some(ERROR_UNSAFE)
        );
        fs::remove_file(&profile).expect("remove symlink");
        fs::rename(real, &profile).expect("restore profile");
        fs::set_permissions(&profile, fs::Permissions::from_mode(0o755))
            .expect("loosen profile permissions");
        assert_eq!(
            platform::acquire(profile.as_os_str().as_encoded_bytes()).err(),
            Some(ERROR_UNSAFE)
        );
    }

    #[test]
    fn reservation_rejects_and_preserves_unsafe_existing_lock_files() {
        let tree = TestTree::new();
        let profile = tree.profile();
        let lock = TestTree::lock(&profile);
        fs::write(&lock, b"keep").expect("write fixture");
        fs::set_permissions(&lock, fs::Permissions::from_mode(0o600)).expect("secure fixture");
        assert_eq!(
            platform::acquire(profile.as_os_str().as_encoded_bytes()).err(),
            Some(ERROR_UNSAFE)
        );
        assert_eq!(fs::read(lock).expect("read fixture"), b"keep");
    }

    #[test]
    fn reservation_rejects_control_bytes_and_noncanonical_paths() {
        let tree = TestTree::new();
        let profile = tree.profile();
        assert_eq!(
            platform::acquire(b"/tmp/invalid\npath").err(),
            Some(ERROR_UNSAFE)
        );
        assert_eq!(
            platform::acquire(b"/tmp/invalid-\xc2\x80").err(),
            Some(ERROR_UNSAFE)
        );
        let alias = profile.parent().expect("profile parent").join("alias");
        std::os::unix::fs::symlink(&profile, &alias).expect("symlink alias");
        assert_eq!(
            platform::acquire(alias.as_os_str().as_encoded_bytes()).err(),
            Some(ERROR_UNSAFE)
        );
        assert!(fs::metadata(&profile).expect("profile metadata").is_dir());
    }
}

#[cfg(all(test, not(any(unix, windows))))]
mod unsupported_platform_tests {
    use super::{platform, ERROR_FAILED};

    #[test]
    fn profile_reservation_fails_closed_until_a_native_implementation_exists() {
        assert_eq!(
            platform::acquire(b"C:\\Kestrel\\Profile").err(),
            Some(ERROR_FAILED)
        );
        assert!(!unsafe { platform::is_current(std::ptr::null()) });
    }
}
