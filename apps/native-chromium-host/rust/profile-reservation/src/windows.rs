use super::{c_int, ERROR_BUSY, ERROR_FAILED, ERROR_UNSAFE};
use sha2::{Digest, Sha256};
use std::ffi::c_void;
use std::fs;
use std::mem::{size_of, zeroed};
use std::os::windows::ffi::OsStrExt;
use std::os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle};
use std::path::{Path, PathBuf};
use std::ptr::{null, null_mut};
use windows_sys::Win32::Foundation::{
    GetLastError, LocalFree, ERROR_ALREADY_EXISTS, ERROR_FILE_EXISTS, ERROR_LOCK_VIOLATION,
    GENERIC_READ, GENERIC_WRITE, HANDLE, INVALID_HANDLE_VALUE,
};
use windows_sys::Win32::Security::Authorization::{GetSecurityInfo, SE_FILE_OBJECT};
use windows_sys::Win32::Security::{
    AclSizeInformation, EqualSid, GetAce, GetAclInformation, GetSecurityDescriptorDacl,
    GetSecurityDescriptorOwner, GetTokenInformation, IsValidAcl, IsValidSecurityDescriptor,
    IsValidSid, IsWellKnownSid, TokenUser, WinBuiltinAdministratorsSid, WinCreatorOwnerSid,
    WinLocalSystemSid, ACE_HEADER, ACL_SIZE_INFORMATION, DACL_SECURITY_INFORMATION,
    OWNER_SECURITY_INFORMATION, TOKEN_QUERY, TOKEN_USER,
};
use windows_sys::Win32::Storage::FileSystem::{
    CreateFileW, GetFileInformationByHandle, GetFileSizeEx, LockFileEx, BY_HANDLE_FILE_INFORMATION,
    CREATE_NEW, FILE_ATTRIBUTE_DIRECTORY, FILE_ATTRIBUTE_HIDDEN, FILE_ATTRIBUTE_REPARSE_POINT,
    FILE_FLAG_BACKUP_SEMANTICS, FILE_FLAG_OPEN_REPARSE_POINT, FILE_READ_ATTRIBUTES,
    FILE_SHARE_DELETE, FILE_SHARE_READ, FILE_SHARE_WRITE, LOCKFILE_EXCLUSIVE_LOCK,
    LOCKFILE_FAIL_IMMEDIATELY, OPEN_EXISTING,
};
use windows_sys::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};
use windows_sys::Win32::System::IO::OVERLAPPED;

const ACCESS_ALLOWED_ACE_TYPE: u8 = 0;
const ACCESS_DENIED_ACE_TYPE: u8 = 1;
const MAX_PROFILE_PATH_UNITS: usize = 32_760;
const SID_REVISION: u8 = 1;
const SID_MAX_SUB_AUTHORITIES: u8 = 15;
const SID_HEADER_SIZE: usize = 8;
const ACE_HEADER_SIZE: usize = size_of::<ACE_HEADER>();
const ACCESS_ALLOWED_ACE_SID_OFFSET: usize = ACE_HEADER_SIZE + size_of::<u32>();
const MAX_ACCESS_ALLOWED_ACE_SIZE: usize = ACCESS_ALLOWED_ACE_SID_OFFSET
    + SID_HEADER_SIZE
    + size_of::<u32>() * SID_MAX_SUB_AUTHORITIES as usize;

fn allowed_ace_sid_range(ace: &[u8]) -> Option<std::ops::Range<usize>> {
    if ace.len() < ACCESS_ALLOWED_ACE_SID_OFFSET + SID_HEADER_SIZE
        || ace[0] != ACCESS_ALLOWED_ACE_TYPE
        || u16::from_ne_bytes([ace[2], ace[3]]) as usize != ace.len()
    {
        return None;
    }

    let sid_start = ACCESS_ALLOWED_ACE_SID_OFFSET;
    let sid_header = ace.get(sid_start..sid_start + SID_HEADER_SIZE)?;
    let sub_authorities = sid_header[1];
    if sid_header[0] != SID_REVISION || sub_authorities > SID_MAX_SUB_AUTHORITIES {
        return None;
    }

    let sid_length = SID_HEADER_SIZE + size_of::<u32>() * sub_authorities as usize;
    let sid_end = sid_start.checked_add(sid_length)?;
    (sid_end == ace.len()).then_some(sid_start..sid_end)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct FileIdentity {
    volume: u32,
    index_high: u32,
    index_low: u32,
}

impl FileIdentity {
    fn from_info(info: &BY_HANDLE_FILE_INFORMATION) -> Self {
        Self {
            volume: info.dwVolumeSerialNumber,
            index_high: info.nFileIndexHigh,
            index_low: info.nFileIndexLow,
        }
    }
}

pub struct Reservation {
    parent: OwnedHandle,
    lock: OwnedHandle,
    parent_path: PathBuf,
    lock_path: PathBuf,
    user_token_information: Vec<usize>,
    parent_identity: FileIdentity,
    lock_identity: FileIdentity,
}

fn raw(handle: &OwnedHandle) -> HANDLE {
    handle.as_raw_handle()
}

fn wide_path(path: &Path) -> Result<Vec<u16>, c_int> {
    let mut wide = path.as_os_str().encode_wide().collect::<Vec<_>>();
    if wide.is_empty() || wide.contains(&0) || wide.len() > MAX_PROFILE_PATH_UNITS {
        return Err(ERROR_UNSAFE);
    }
    wide.push(0);
    Ok(wide)
}

fn canonical_profile(path: &[u8]) -> Result<(PathBuf, Vec<u8>), c_int> {
    if path.is_empty()
        || path.len() > MAX_PROFILE_PATH_UNITS * 4
        || path
            .iter()
            .any(|byte| *byte == 0 || *byte < 32 || *byte == 127)
    {
        #[cfg(test)]
        eprintln!("canonical profile rejected empty, oversized, or control-byte input");
        return Err(ERROR_UNSAFE);
    }
    let text = std::str::from_utf8(path).map_err(|_| {
        #[cfg(test)]
        eprintln!("canonical profile rejected non-UTF-8 input");
        ERROR_UNSAFE
    })?;
    let requested = PathBuf::from(text);
    if !requested.is_absolute() {
        #[cfg(test)]
        eprintln!("canonical profile rejected a non-absolute path");
        return Err(ERROR_UNSAFE);
    }
    let canonical = fs::canonicalize(&requested).map_err(|_| {
        #[cfg(test)]
        eprintln!("canonical profile filesystem resolution failed");
        ERROR_UNSAFE
    })?;
    let canonical_text = canonical.to_str().ok_or_else(|| {
        #[cfg(test)]
        eprintln!("canonical profile path is not UTF-8");
        ERROR_UNSAFE
    })?;
    let canonical_bytes = canonical_text.as_bytes().to_vec();
    if canonical_bytes != path
        || canonical.as_os_str().encode_wide().count() > MAX_PROFILE_PATH_UNITS
    {
        #[cfg(test)]
        eprintln!("canonical profile path differs from supplied path");
        return Err(ERROR_UNSAFE);
    }
    Ok((canonical, canonical_bytes))
}

fn open_path(
    path: &Path,
    access: u32,
    share_mode: u32,
    disposition: u32,
    flags: u32,
) -> Result<OwnedHandle, c_int> {
    let wide = wide_path(path)?;
    let handle = unsafe {
        CreateFileW(
            wide.as_ptr(),
            access,
            share_mode,
            null(),
            disposition,
            flags,
            null_mut(),
        )
    };
    if handle == INVALID_HANDLE_VALUE || handle.is_null() {
        #[cfg(test)]
        eprintln!("CreateFileW failed with {}", unsafe { GetLastError() });
        return Err(ERROR_UNSAFE);
    }
    Ok(unsafe { OwnedHandle::from_raw_handle(handle) })
}

fn open_directory(path: &Path) -> Result<OwnedHandle, c_int> {
    open_path(
        path,
        FILE_READ_ATTRIBUTES | windows_sys::Win32::Storage::FileSystem::READ_CONTROL,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
    )
}

fn file_info(handle: HANDLE) -> Result<BY_HANDLE_FILE_INFORMATION, c_int> {
    let mut info = unsafe { zeroed::<BY_HANDLE_FILE_INFORMATION>() };
    if unsafe { GetFileInformationByHandle(handle, &mut info) } == 0 {
        return Err(ERROR_FAILED);
    }
    Ok(info)
}

fn current_user_token_information() -> Result<Vec<usize>, c_int> {
    let mut token = null_mut();
    if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) } == 0
        || token.is_null()
    {
        return Err(ERROR_FAILED);
    }
    let token = unsafe { OwnedHandle::from_raw_handle(token) };
    let mut bytes_needed = 0u32;
    let _ =
        unsafe { GetTokenInformation(raw(&token), TokenUser, null_mut(), 0, &mut bytes_needed) };
    if bytes_needed < size_of::<TOKEN_USER>() as u32 {
        return Err(ERROR_FAILED);
    }
    let words_needed = (bytes_needed as usize).div_ceil(size_of::<usize>());
    let mut information = vec![0usize; words_needed];
    if unsafe {
        GetTokenInformation(
            raw(&token),
            TokenUser,
            information.as_mut_ptr().cast::<c_void>(),
            bytes_needed,
            &mut bytes_needed,
        )
    } == 0
    {
        return Err(ERROR_FAILED);
    }
    Ok(information)
}

fn user_sid(information: &[usize]) -> windows_sys::Win32::Security::PSID {
    unsafe { (*information.as_ptr().cast::<TOKEN_USER>()).User.Sid }
}

fn trusted_sid(
    sid: windows_sys::Win32::Security::PSID,
    user: windows_sys::Win32::Security::PSID,
) -> bool {
    if sid.is_null() || user.is_null() || unsafe { IsValidSid(sid) == 0 || IsValidSid(user) == 0 } {
        return false;
    }
    unsafe {
        EqualSid(sid, user) != 0
            || IsWellKnownSid(sid, WinLocalSystemSid) != 0
            || IsWellKnownSid(sid, WinBuiltinAdministratorsSid) != 0
            || IsWellKnownSid(sid, WinCreatorOwnerSid) != 0
    }
}

fn trusted_owner_sid(
    sid: windows_sys::Win32::Security::PSID,
    user: windows_sys::Win32::Security::PSID,
) -> bool {
    !sid.is_null()
        && !user.is_null()
        && unsafe {
            EqualSid(sid, user) != 0
                || IsWellKnownSid(sid, WinLocalSystemSid) != 0
                || IsWellKnownSid(sid, WinBuiltinAdministratorsSid) != 0
        }
}

fn private_acl(handle: HANDLE, token_information: &[usize]) -> bool {
    let mut owner = null_mut();
    let mut dacl = null_mut();
    let mut descriptor = null_mut();
    let status = unsafe {
        GetSecurityInfo(
            handle,
            SE_FILE_OBJECT,
            OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
            &mut owner,
            null_mut(),
            &mut dacl,
            null_mut(),
            &mut descriptor,
        )
    };
    if status != 0 || descriptor.is_null() {
        #[cfg(test)]
        eprintln!("GetSecurityInfo failed with {status}");
        if !descriptor.is_null() {
            unsafe {
                LocalFree(descriptor);
            }
        }
        return false;
    }

    let user = user_sid(token_information);
    let mut descriptor_owner = null_mut();
    let mut owner_defaulted = 0;
    let mut dacl_present = 0;
    let mut descriptor_dacl = null_mut();
    let mut dacl_defaulted = 0;
    let descriptor_valid = unsafe {
        IsValidSecurityDescriptor(descriptor) != 0
            && GetSecurityDescriptorOwner(descriptor, &mut descriptor_owner, &mut owner_defaulted)
                != 0
            && GetSecurityDescriptorDacl(
                descriptor,
                &mut dacl_present,
                &mut descriptor_dacl,
                &mut dacl_defaulted,
            ) != 0
    };
    let mut dacl_information = unsafe { zeroed::<ACL_SIZE_INFORMATION>() };
    let dacl_valid = descriptor_valid
        && dacl_present != 0
        && !descriptor_dacl.is_null()
        && unsafe { IsValidAcl(descriptor_dacl) != 0 }
        && unsafe {
            GetAclInformation(
                descriptor_dacl,
                (&mut dacl_information as *mut ACL_SIZE_INFORMATION).cast(),
                size_of::<ACL_SIZE_INFORMATION>() as u32,
                AclSizeInformation,
            ) != 0
        };
    let mut safe = descriptor_valid
        && !owner.is_null()
        && !user.is_null()
        && trusted_owner_sid(owner, user)
        && dacl_valid;

    #[cfg(test)]
    if !safe {
        eprintln!(
            "ACL rejected before ACE scan: descriptor_valid={descriptor_valid}, owner_matches={}, dacl_present={dacl_present}, dacl_is_null={}",
            trusted_owner_sid(owner, user),
            descriptor_dacl.is_null(),
        );
    }

    if safe {
        let count = dacl_information.AceCount;
        for index in 0..count {
            let mut ace_pointer = null_mut();
            if unsafe { GetAce(descriptor_dacl, index as u32, &mut ace_pointer) } == 0
                || ace_pointer.is_null()
            {
                safe = false;
                break;
            }
            // SAFETY: IsValidAcl validated the ACE table and GetAce succeeded
            // for this index in the validated AceCount, so the ACE header is
            // readable. Copying bytes avoids creating a Rust reference to
            // storage owned by the Windows security descriptor.
            let mut header = [0u8; ACE_HEADER_SIZE];
            unsafe {
                std::ptr::copy_nonoverlapping(
                    ace_pointer.cast::<u8>(),
                    header.as_mut_ptr(),
                    header.len(),
                );
            }
            let ace_size = u16::from_ne_bytes([header[2], header[3]]) as usize;
            if ace_size < ACE_HEADER_SIZE || ace_size % size_of::<u32>() != 0 {
                safe = false;
                break;
            }
            match header[0] {
                ACCESS_DENIED_ACE_TYPE => {}
                ACCESS_ALLOWED_ACE_TYPE => {
                    if ace_size > MAX_ACCESS_ALLOWED_ACE_SIZE
                        || ace_size < ACCESS_ALLOWED_ACE_SID_OFFSET + SID_HEADER_SIZE
                    {
                        safe = false;
                        break;
                    }
                    let mut ace = [0u8; MAX_ACCESS_ALLOWED_ACE_SIZE];
                    // SAFETY: IsValidAcl and GetAce validated this ACE, its
                    // header declares an aligned size within the bounded
                    // ACCESS_ALLOWED_ACE representation, and the ACL owns the
                    // bytes until the descriptor is freed below.
                    unsafe {
                        std::ptr::copy_nonoverlapping(
                            ace_pointer.cast::<u8>(),
                            ace.as_mut_ptr(),
                            ace_size,
                        );
                    }
                    let Some(sid_range) = allowed_ace_sid_range(&ace[..ace_size]) else {
                        safe = false;
                        break;
                    };
                    // SAFETY: the validated ACE contains the complete SID
                    // range checked above and remains owned by the descriptor.
                    let sid = unsafe {
                        ace_pointer
                            .cast::<u8>()
                            .add(sid_range.start)
                            .cast::<c_void>()
                    };
                    if !trusted_sid(sid, user) {
                        #[cfg(test)]
                        eprintln!("ACL rejected an untrusted allow ACE at index {index}");
                        safe = false;
                        break;
                    }
                }
                _ => {
                    // Unknown or conditional allow ACEs fail closed.
                    #[cfg(test)]
                    eprintln!("ACL rejected ACE type {} at index {index}", header[0]);
                    safe = false;
                    break;
                }
            }
        }
    }

    unsafe {
        LocalFree(descriptor);
    }
    safe
}

fn private_directory(
    handle: HANDLE,
    token_information: &[usize],
) -> Result<(BY_HANDLE_FILE_INFORMATION, FileIdentity), c_int> {
    let info = file_info(handle)?;
    if info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY == 0
        || info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT != 0
    {
        #[cfg(test)]
        eprintln!("private directory rejected by file attributes");
        return Err(ERROR_UNSAFE);
    }
    if !private_acl(handle, token_information) {
        #[cfg(test)]
        eprintln!("private directory rejected by ACL");
        return Err(ERROR_UNSAFE);
    }
    Ok((info, FileIdentity::from_info(&info)))
}

fn private_lock(
    handle: HANDLE,
    token_information: &[usize],
) -> Result<(BY_HANDLE_FILE_INFORMATION, FileIdentity), c_int> {
    let info = file_info(handle)?;
    let mut length = 0i64;
    if info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY != 0
        || info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT != 0
        || info.nNumberOfLinks != 1
        || unsafe { GetFileSizeEx(handle, &mut length) } == 0
        || length != 0
    {
        #[cfg(test)]
        eprintln!("private lock rejected by file attributes, links, or size");
        return Err(ERROR_UNSAFE);
    }
    if !private_acl(handle, token_information) {
        #[cfg(test)]
        eprintln!("private lock rejected by ACL");
        return Err(ERROR_UNSAFE);
    }
    Ok((info, FileIdentity::from_info(&info)))
}

fn open_or_create_lock(path: &Path, token_information: &[usize]) -> Result<OwnedHandle, c_int> {
    let access = GENERIC_READ
        | GENERIC_WRITE
        | FILE_READ_ATTRIBUTES
        | windows_sys::Win32::Storage::FileSystem::READ_CONTROL;
    let share = FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE;
    let wide = wide_path(path)?;
    let created = unsafe {
        CreateFileW(
            wide.as_ptr(),
            access,
            share,
            null(),
            CREATE_NEW,
            FILE_ATTRIBUTE_HIDDEN | FILE_FLAG_OPEN_REPARSE_POINT,
            null_mut(),
        )
    };
    let handle = if created != INVALID_HANDLE_VALUE && !created.is_null() {
        unsafe { OwnedHandle::from_raw_handle(created) }
    } else {
        let error = unsafe { GetLastError() };
        if error != ERROR_FILE_EXISTS && error != ERROR_ALREADY_EXISTS {
            #[cfg(test)]
            eprintln!("lock file creation failed with {error}");
            return Err(ERROR_UNSAFE);
        }
        let existing = unsafe {
            CreateFileW(
                wide.as_ptr(),
                access,
                share,
                null(),
                OPEN_EXISTING,
                FILE_ATTRIBUTE_HIDDEN | FILE_FLAG_OPEN_REPARSE_POINT,
                null_mut(),
            )
        };
        if existing == INVALID_HANDLE_VALUE || existing.is_null() {
            #[cfg(test)]
            eprintln!("opening existing lock file failed with {}", unsafe {
                GetLastError()
            });
            return Err(ERROR_UNSAFE);
        }
        unsafe { OwnedHandle::from_raw_handle(existing) }
    };
    private_lock(raw(&handle), token_information)?;
    Ok(handle)
}

fn lock_file_path(profile_path: &Path, canonical_bytes: &[u8]) -> PathBuf {
    let digest = Sha256::digest(canonical_bytes);
    let mut lock_name = String::from(".kestrel-profile-");
    for byte in digest {
        lock_name.push_str(&format!("{byte:02x}"));
    }
    lock_name.push_str(".lock");
    profile_path
        .parent()
        .expect("validated profile path has a parent")
        .join(lock_name)
}

impl Reservation {
    pub fn acquire(path: &[u8]) -> Result<Box<Self>, c_int> {
        let (profile_path, canonical_bytes) = canonical_profile(path)?;
        let profile_parent = profile_path.parent().ok_or(ERROR_UNSAFE)?;
        let profile_name = profile_path.file_name().ok_or(ERROR_UNSAFE)?;
        if profile_name.is_empty() {
            return Err(ERROR_UNSAFE);
        }
        let parent_path = fs::canonicalize(profile_parent).map_err(|_| ERROR_UNSAFE)?;
        if parent_path != profile_parent {
            #[cfg(test)]
            eprintln!("profile parent is not canonical");
            return Err(ERROR_UNSAFE);
        }

        let token_information = current_user_token_information()?;
        let parent = open_directory(&parent_path)?;
        let (_, parent_identity) = private_directory(raw(&parent), &token_information)?;
        let profile = open_directory(&profile_path)?;
        let (_, profile_identity) = private_directory(raw(&profile), &token_information)?;
        drop(profile);

        let lock_path = lock_file_path(&profile_path, &canonical_bytes);
        let lock = open_or_create_lock(&lock_path, &token_information)?;
        let (_, lock_identity) = private_lock(raw(&lock), &token_information)?;

        let mut overlapped = unsafe { zeroed::<OVERLAPPED>() };
        if unsafe {
            LockFileEx(
                raw(&lock),
                LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY,
                0,
                u32::MAX,
                u32::MAX,
                &mut overlapped,
            )
        } == 0
        {
            return Err(if unsafe { GetLastError() } == ERROR_LOCK_VIOLATION {
                ERROR_BUSY
            } else {
                ERROR_FAILED
            });
        }

        let profile_after = open_directory(&profile_path)?;
        let (_, profile_identity_after) =
            private_directory(raw(&profile_after), &token_information)?;
        if profile_identity_after != profile_identity {
            #[cfg(test)]
            eprintln!("profile directory identity changed during acquisition");
            return Err(ERROR_UNSAFE);
        }

        // The held fence belongs to the canonical profile path. A profile
        // directory replacement does not release that path-level reservation.
        let reservation = Box::new(Self {
            parent,
            lock,
            parent_path,
            lock_path,
            user_token_information: token_information,
            parent_identity,
            lock_identity,
        });
        if !reservation.is_current() {
            #[cfg(test)]
            eprintln!("reservation failed its initial current check");
            return Err(ERROR_UNSAFE);
        }
        Ok(reservation)
    }

    pub fn is_current(&self) -> bool {
        let Ok((_, parent_identity)) =
            private_directory(raw(&self.parent), &self.user_token_information)
        else {
            return false;
        };
        let Ok((lock_info, lock_identity)) =
            private_lock(raw(&self.lock), &self.user_token_information)
        else {
            return false;
        };
        if parent_identity != self.parent_identity
            || lock_identity != self.lock_identity
            || lock_info.nNumberOfLinks != 1
        {
            return false;
        }

        let Ok(named_parent) = open_directory(&self.parent_path) else {
            return false;
        };
        let Ok((_, named_parent_identity)) =
            private_directory(raw(&named_parent), &self.user_token_information)
        else {
            return false;
        };
        let Ok(named_lock) = open_path(
            &self.lock_path,
            FILE_READ_ATTRIBUTES | windows_sys::Win32::Storage::FileSystem::READ_CONTROL,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
            OPEN_EXISTING,
            FILE_ATTRIBUTE_HIDDEN | FILE_FLAG_OPEN_REPARSE_POINT,
        ) else {
            return false;
        };
        let Ok((_, named_lock_identity)) =
            private_lock(raw(&named_lock), &self.user_token_information)
        else {
            return false;
        };

        let current = named_parent_identity == self.parent_identity
            && named_lock_identity == self.lock_identity;
        current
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

#[cfg(test)]
mod tests {
    use super::{
        acquire, allowed_ace_sid_range, current_user_token_information, lock_file_path, user_sid,
        wide_path,
    };
    use crate::{ERROR_BUSY, ERROR_UNSAFE};
    use std::fs;
    use std::io::ErrorKind;
    use std::path::{Path, PathBuf};
    use std::ptr::{null, null_mut};
    use std::sync::atomic::{AtomicUsize, Ordering};
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Authorization::{
        SetEntriesInAclW, SetNamedSecurityInfoW, EXPLICIT_ACCESS_W, NO_MULTIPLE_TRUSTEE,
        SET_ACCESS, SE_FILE_OBJECT, TRUSTEE_IS_SID, TRUSTEE_IS_USER, TRUSTEE_W,
    };
    use windows_sys::Win32::Security::{
        CONTAINER_INHERIT_ACE, DACL_SECURITY_INFORMATION, OBJECT_INHERIT_ACE,
        OWNER_SECURITY_INFORMATION, PROTECTED_DACL_SECURITY_INFORMATION,
    };

    static NEXT_TREE: AtomicUsize = AtomicUsize::new(0);

    struct TestTree(PathBuf);

    impl TestTree {
        fn new() -> Self {
            let id = NEXT_TREE.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "kestrel-profile-reservation-{}-{id}",
                std::process::id()
            ));
            fs::create_dir(&path).expect("create private test root");
            set_private_test_acl(&path);
            Self(path)
        }

        fn profile(&self) -> PathBuf {
            let parent = self.0.join("parent");
            let profile = parent.join("profile");
            fs::create_dir(&parent).expect("create private parent");
            fs::create_dir(&profile).expect("create private profile");
            fs::canonicalize(profile).expect("canonicalize private profile")
        }
    }

    fn set_private_test_acl(path: &Path) {
        let token_information = current_user_token_information().expect("read current user SID");
        let user = user_sid(&token_information);
        let mut entry = EXPLICIT_ACCESS_W {
            grfAccessPermissions: 0x1000_0000,
            grfAccessMode: SET_ACCESS,
            grfInheritance: OBJECT_INHERIT_ACE | CONTAINER_INHERIT_ACE,
            Trustee: TRUSTEE_W {
                MultipleTrusteeOperation: NO_MULTIPLE_TRUSTEE,
                TrusteeForm: TRUSTEE_IS_SID,
                TrusteeType: TRUSTEE_IS_USER,
                ptstrName: user.cast(),
                ..Default::default()
            },
        };
        let mut acl = null_mut();
        assert_eq!(
            unsafe { SetEntriesInAclW(1, &mut entry, null(), &mut acl) },
            0,
            "build private test DACL"
        );
        let wide_path = wide_path(path).expect("encode test root path");
        let status = unsafe {
            SetNamedSecurityInfoW(
                wide_path.as_ptr(),
                SE_FILE_OBJECT,
                OWNER_SECURITY_INFORMATION
                    | DACL_SECURITY_INFORMATION
                    | PROTECTED_DACL_SECURITY_INFORMATION,
                user,
                null_mut(),
                acl,
                null_mut(),
            )
        };
        unsafe {
            LocalFree(acl.cast());
        }
        assert_eq!(status, 0, "set private test DACL");
    }

    fn set_null_dacl(path: &Path) {
        let wide_path = wide_path(path).expect("encode null-DACL test path");
        let status = unsafe {
            SetNamedSecurityInfoW(
                wide_path.as_ptr(),
                SE_FILE_OBJECT,
                DACL_SECURITY_INFORMATION,
                null_mut(),
                null_mut(),
                null_mut(),
                null_mut(),
            )
        };
        assert_eq!(status, 0, "set permissive null DACL");
    }

    impl Drop for TestTree {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn path_bytes(profile: &Path) -> &[u8] {
        profile.to_str().expect("UTF-8 temporary path").as_bytes()
    }

    fn one_sub_authority_allowed_ace() -> Vec<u8> {
        // ACCESS_ALLOWED_ACE header and mask followed by SID S-1-5-18.
        let mut ace = vec![0u8; 20];
        ace[0] = 0;
        let ace_size = ace.len() as u16;
        ace[2..4].copy_from_slice(&ace_size.to_ne_bytes());
        ace[8] = 1;
        ace[9] = 1;
        ace[14] = 5;
        ace[16..20].copy_from_slice(&18u32.to_ne_bytes());
        ace
    }

    #[test]
    fn validates_the_complete_allowed_ace_sid_before_reading_it() {
        let ace = one_sub_authority_allowed_ace();
        assert_eq!(allowed_ace_sid_range(&ace), Some(8..20));

        let mut truncated = ace.clone();
        truncated[2..4].copy_from_slice(&16u16.to_ne_bytes());
        truncated.truncate(16);
        assert_eq!(allowed_ace_sid_range(&truncated), None);

        let mut invalid_revision = ace.clone();
        invalid_revision[8] = 2;
        assert_eq!(allowed_ace_sid_range(&invalid_revision), None);

        let mut excessive_sub_authorities = ace.clone();
        excessive_sub_authorities[9] = 16;
        assert_eq!(allowed_ace_sid_range(&excessive_sub_authorities), None);
    }

    #[test]
    fn reservation_holds_exclusive_path_lock_and_releases_it_on_drop() {
        let tree = TestTree::new();
        let profile = tree.profile();
        let path = path_bytes(&profile);
        let first = acquire(path).expect("acquire private profile");
        assert!(first.is_current());
        assert_eq!(acquire(path).err(), Some(ERROR_BUSY));
        drop(first);
        assert!(acquire(path).expect("reacquire after drop").is_current());
    }

    #[test]
    fn rejects_a_null_dacl_that_grants_access_to_everyone() {
        let tree = TestTree::new();
        let profile = tree.profile();
        set_null_dacl(&profile);

        assert_eq!(acquire(path_bytes(&profile)).err(), Some(ERROR_UNSAFE));
    }

    #[test]
    fn profile_replacement_keeps_the_canonical_path_fenced() {
        let tree = TestTree::new();
        let profile = tree.profile();
        let parent = profile.parent().expect("profile parent");
        let path = path_bytes(&profile);
        let held = acquire(path).expect("acquire private profile");
        fs::rename(&profile, parent.join("moved-profile")).expect("move profile directory");
        fs::create_dir(&profile).expect("replace profile directory");
        assert!(held.is_current());
        assert_eq!(acquire(path).err(), Some(ERROR_BUSY));
    }

    #[test]
    fn replacing_lock_invalidates_the_held_fence_and_parent_replacement_is_safe() {
        let tree = TestTree::new();
        let profile = tree.profile();
        let parent = profile.parent().expect("profile parent");
        let path = path_bytes(&profile);
        let held = acquire(path).expect("acquire private profile");
        let lock = lock_file_path(&profile, path);
        fs::rename(&lock, parent.join("moved-lock")).expect("move lock path");
        fs::write(&lock, b"").expect("replace lock path");
        assert!(!held.is_current());
        drop(held);

        let held = acquire(path).expect("acquire again");
        // Windows may reject renaming a directory tree while its reservation is held.
        match fs::rename(parent, tree.0.join("moved-parent")) {
            Ok(()) => {
                fs::create_dir(profile.parent().expect("profile parent"))
                    .expect("replace parent path");
                assert!(!held.is_current());
            }
            Err(error) => {
                assert_eq!(
                    error.kind(),
                    ErrorKind::PermissionDenied,
                    "move parent path"
                );
                assert!(
                    held.is_current(),
                    "a rejected rename keeps the held path current"
                );
            }
        }
    }
}
