//! Windows uses its system SHA-256 provider. No external crypto DLL is required.
use std::ffi::c_void;
use std::ptr;

type Provider = *mut c_void;
#[link(name = "bcrypt")]
unsafe extern "system" {
    fn BCryptOpenAlgorithmProvider(
        handle: *mut Provider,
        algorithm: *const u16,
        implementation: *const u16,
        flags: u32,
    ) -> i32;
    fn BCryptHash(
        handle: Provider,
        secret: *const u8,
        secret_len: u32,
        input: *const u8,
        input_len: u32,
        output: *mut u8,
        output_len: u32,
    ) -> i32;
    fn BCryptCloseAlgorithmProvider(handle: Provider, flags: u32) -> i32;
}

pub fn sha256(input: &[u8], output: &mut [u8; 32]) -> std::io::Result<()> {
    let size =
        u32::try_from(input.len()).map_err(|_| std::io::Error::other("Hash input too large"))?;
    let name: Vec<u16> = "SHA256\0".encode_utf16().collect();
    let mut provider = ptr::null_mut();
    // SAFETY: name is NUL-terminated UTF-16. The caller owns both buffers throughout
    // the synchronous call. There is no HMAC secret. Close even when hashing fails.
    unsafe {
        if BCryptOpenAlgorithmProvider(&mut provider, name.as_ptr(), ptr::null(), 0) < 0 {
            return Err(std::io::Error::other("Can't open Windows SHA-256 provider"));
        }
        let code = BCryptHash(
            provider,
            ptr::null(),
            0,
            input.as_ptr(),
            size,
            output.as_mut_ptr(),
            32,
        );
        let closed = BCryptCloseAlgorithmProvider(provider, 0);
        if code < 0 || closed < 0 {
            return Err(std::io::Error::other("Windows SHA-256 failed"));
        }
    }
    Ok(())
}

#[link(name = "bcrypt")]
unsafe extern "system" {
    fn BCryptCreateHash(
        p: Provider,
        h: *mut Provider,
        obj: *mut u8,
        n: u32,
        k: *const u8,
        len: u32,
        flags: u32,
    ) -> i32;
    fn BCryptHashData(h: Provider, b: *const u8, n: u32, flags: u32) -> i32;
    fn BCryptFinishHash(h: Provider, out: *mut u8, n: u32, flags: u32) -> i32;
    fn BCryptDestroyHash(h: Provider) -> i32;
}
pub struct State(Provider, Provider);
impl Drop for State {
    fn drop(&mut self) {
        unsafe {
            if !self.1.is_null() {
                BCryptDestroyHash(self.1);
            }
            if !self.0.is_null() {
                BCryptCloseAlgorithmProvider(self.0, 0);
            }
        }
    }
}
impl State {
    pub fn new() -> crate::Result<Self> {
        let mut s = Self(ptr::null_mut(), ptr::null_mut());
        let name: Vec<u16> = "SHA256\0".encode_utf16().collect();
        crate::check(
            unsafe { BCryptOpenAlgorithmProvider(&mut s.0, name.as_ptr(), ptr::null(), 0) } >= 0,
            "Cannot open SHA256",
        )?;
        crate::check(
            unsafe { BCryptCreateHash(s.0, &mut s.1, ptr::null_mut(), 0, ptr::null(), 0, 0) } >= 0,
            "Cannot start SHA256",
        )?;
        Ok(s)
    }
    pub fn update(&mut self, b: &[u8]) -> crate::Result<()> {
        crate::check(
            unsafe { BCryptHashData(self.1, b.as_ptr(), b.len().try_into()?, 0) } >= 0,
            "Checksum update failed",
        )
    }
    pub fn finish(&mut self, out: &mut [u8; 32]) -> crate::Result<()> {
        crate::check(
            unsafe { BCryptFinishHash(self.1, out.as_mut_ptr(), 32, 0) } >= 0,
            "Checksum failed",
        )
    }
}
