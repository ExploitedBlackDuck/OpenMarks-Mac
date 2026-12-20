use crate::Result;
#[cfg(not(windows))]
use std::ffi::c_void;
#[cfg(windows)]
#[path = "windows_hash.rs"]
mod windows_hash;
#[cfg(all(target_os = "macos", not(feature = "libcrypto")))]
unsafe extern "C" {
    fn CC_SHA256(data: *const c_void, len: u32, out: *mut u8) -> *mut u8;
}
#[cfg(all(not(windows), any(not(target_os = "macos"), feature = "libcrypto")))]
#[link(name = "crypto")]
unsafe extern "C" {
    fn SHA256(data: *const c_void, len: usize, out: *mut u8) -> *mut u8;
}
pub fn digest(data: &[u8]) -> Result<String> {
    let mut out = [0u8; 32];
    // The platform digest writes exactly 32 bytes and doesn't retain either pointer.
    #[cfg(all(target_os = "macos", not(feature = "libcrypto")))]
    let result = unsafe {
        CC_SHA256(
            data.as_ptr().cast(),
            data.len().try_into()?,
            out.as_mut_ptr(),
        )
    };
    #[cfg(all(not(windows), any(not(target_os = "macos"), feature = "libcrypto")))]
    let result = unsafe { SHA256(data.as_ptr().cast(), data.len(), out.as_mut_ptr()) };
    #[cfg(windows)]
    windows_hash::sha256(data, &mut out)?;
    #[cfg(not(windows))]
    if result.is_null() {
        return Err("Checksum failed".into());
    }
    use std::fmt::Write;
    Ok(out.iter().fold(String::new(), |mut s, b| {
        write!(s, "{b:02x}").unwrap();
        s
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sha256_vectors() -> Result<()> {
        assert_eq!(
            digest(b"")?,
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );
        assert_eq!(
            digest(b"abc")?,
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        Ok(())
    }
}

// Keep the memory cost independent of the size of a recovery generation.
fn stream(mut input: impl std::io::Read) -> Result<String> {
    let mut state = incremental::State::new()?;
    let mut chunk = [0u8; 65536];
    loop {
        match input.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => state.update(&chunk[..n])?,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e.into()),
        }
    }
    let mut output = [0; 32];
    state.finish(&mut output)?;
    Ok(output.iter().map(|b| format!("{b:02x}")).collect())
}
pub fn file_digest(path: &std::path::Path) -> Result<String> {
    stream(std::fs::File::open(path)?)
}
#[cfg(all(target_os = "macos", not(feature = "libcrypto")))]
mod incremental {
    use crate::{Result, check};
    // CommonDigest.h declares count[2], hash[8], wbuf[16] as CC_LONG.
    #[repr(C)]
    pub struct State([u32; 26]);
    unsafe extern "C" {
        fn CC_SHA256_Init(c: *mut State) -> i32;
        fn CC_SHA256_Update(c: *mut State, b: *const u8, n: u32) -> i32;
        fn CC_SHA256_Final(out: *mut u8, c: *mut State) -> i32;
    }
    impl State {
        pub fn new() -> Result<Self> {
            let mut s = Self([0; 26]);
            check(
                unsafe { CC_SHA256_Init(&mut s) } == 1,
                "Checksum initialization failed",
            )?;
            Ok(s)
        }
        pub fn update(&mut self, b: &[u8]) -> Result<()> {
            check(
                unsafe { CC_SHA256_Update(self, b.as_ptr(), b.len().try_into()?) } == 1,
                "Checksum update failed",
            )
        }
        pub fn finish(&mut self, out: &mut [u8; 32]) -> Result<()> {
            check(
                unsafe { CC_SHA256_Final(out.as_mut_ptr(), self) } == 1,
                "Checksum failed",
            )
        }
    }
}
#[cfg(all(not(windows), any(not(target_os = "macos"), feature = "libcrypto")))]
mod incremental {
    use crate::{Result, check};
    use std::ffi::c_void;
    type Ptr = *mut c_void;
    pub struct State(Ptr);
    #[link(name = "crypto")]
    unsafe extern "C" {
        fn EVP_MD_CTX_new() -> Ptr;
        fn EVP_MD_CTX_free(c: Ptr);
        fn EVP_sha256() -> Ptr;
        fn EVP_DigestInit_ex(c: Ptr, md: Ptr, engine: Ptr) -> i32;
        fn EVP_DigestUpdate(c: Ptr, b: *const u8, n: usize) -> i32;
        fn EVP_DigestFinal_ex(c: Ptr, out: *mut u8, n: *mut u32) -> i32;
    }
    impl Drop for State {
        fn drop(&mut self) {
            unsafe { EVP_MD_CTX_free(self.0) }
        }
    }
    impl State {
        pub fn new() -> Result<Self> {
            let s = Self(unsafe { EVP_MD_CTX_new() });
            check(
                !s.0.is_null()
                    && unsafe { EVP_DigestInit_ex(s.0, EVP_sha256(), std::ptr::null_mut()) } == 1,
                "Checksum initialization failed",
            )?;
            Ok(s)
        }
        pub fn update(&mut self, b: &[u8]) -> Result<()> {
            check(
                unsafe { EVP_DigestUpdate(self.0, b.as_ptr(), b.len()) } == 1,
                "Checksum update failed",
            )
        }
        pub fn finish(&mut self, out: &mut [u8; 32]) -> Result<()> {
            let mut n = 0;
            check(
                unsafe { EVP_DigestFinal_ex(self.0, out.as_mut_ptr(), &mut n) } == 1 && n == 32,
                "Checksum failed",
            )
        }
    }
}
#[cfg(windows)]
use windows_hash as incremental;
#[test]
fn streamed_checksums_match_existing_format() -> Result<()> {
    for n in [0, 1, 65535, 65536, 65537, 210028] {
        let bytes: Vec<u8> = (0..n).map(|x| (x % 251) as u8).collect();
        assert_eq!(stream(&bytes[..])?, digest(&bytes)?);
    }
    Ok(())
}
