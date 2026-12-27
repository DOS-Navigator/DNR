//! Variables that every thread has for itself. Free Pascal links this library, and does not know the usual
//! way, so the compiler asks here for the place of each. See ../../office.py.

use std::alloc::{Layout, alloc_zeroed};
use std::process::abort;
use std::ptr::copy_nonoverlapping;
use std::sync::atomic::{AtomicUsize, Ordering::AcqRel, Ordering::Acquire, Ordering::Relaxed};

#[repr(C)]
pub struct Own {
    size: usize,
    align: usize,
    /// counts the variables from 1
    number: AtomicUsize,
    first: *const u8,
}

static VARIABLES: AtomicUsize = AtomicUsize::new(1);
/// Where the system keeps one pointer for each thread; one more than its number, as 0 is one too
static KEY: AtomicUsize = AtomicUsize::new(0);

#[cfg(unix)]
mod system {
    #[cfg(target_os = "macos")]
    type Key = usize;
    #[cfg(target_os = "freebsd")]
    type Key = i32;
    #[cfg(target_os = "linux")]
    type Key = u32;
    unsafe extern "C" {
        fn pthread_key_create(key: *mut Key, end: Option<unsafe extern "C" fn(*mut u8)>) -> i32;
        fn pthread_key_delete(key: Key) -> i32;
        fn pthread_getspecific(key: Key) -> *mut u8;
        fn pthread_setspecific(key: Key, value: *const u8) -> i32;
    }
    pub fn new() -> Option<usize> {
        let mut k: Key = 0;
        (unsafe { pthread_key_create(&mut k, None) } == 0).then_some(k as usize)
    }
    pub fn drop(k: usize) {
        unsafe { pthread_key_delete(k as Key) };
    }
    pub fn get(k: usize) -> *mut u8 {
        unsafe { pthread_getspecific(k as Key) }
    }
    pub fn set(k: usize, p: *mut u8) -> bool {
        unsafe { pthread_setspecific(k as Key, p) == 0 }
    }
}

#[cfg(windows)]
mod system {
    unsafe extern "system" {
        fn TlsAlloc() -> u32;
        fn TlsFree(key: u32) -> i32;
        fn TlsGetValue(key: u32) -> *mut u8;
        fn TlsSetValue(key: u32, value: *mut u8) -> i32;
        fn GetLastError() -> u32;
        fn SetLastError(e: u32);
    }
    pub fn new() -> Option<usize> {
        let k = unsafe { TlsAlloc() };
        (k != u32::MAX).then_some(k as usize)
    }
    pub fn drop(k: usize) {
        unsafe { TlsFree(k as u32) };
    }
    pub fn get(k: usize) -> *mut u8 {
        // this forgets the last error, which somebody may be about to ask for
        unsafe {
            let e = GetLastError();
            let p = TlsGetValue(k as u32);
            SetLastError(e);
            p
        }
    }
    pub fn set(k: usize, p: *mut u8) -> bool {
        unsafe { TlsSetValue(k as u32, p) != 0 }
    }
}

fn key() -> usize {
    let k = KEY.load(Acquire);
    if k != 0 {
        return k - 1;
    }
    let Some(new) = system::new() else { abort() };
    match KEY.compare_exchange(0, new + 1, AcqRel, Acquire) {
        Ok(_) => new,
        Err(k) => {
            system::drop(new);
            k - 1
        }
    }
}

fn fresh(size: usize, align: usize) -> *mut u8 {
    let p = unsafe { alloc_zeroed(Layout::from_size_align_unchecked(size.max(1), align.max(1))) };
    if p.is_null() {
        abort();
    }
    p
}

/// A thread has a table with the places of its variables, which begins with its length. It stays when the
/// thread ends, as what is cleared away then may still look there; the tools start few threads, and end soon.
///
/// # Safety
/// Only code that the compiler makes calls this.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn __emutls_get_address(v: *const Own) -> *mut u8 {
    const WORD: usize = size_of::<usize>();
    let v = unsafe { &*v };
    let mut n = v.number.load(Acquire);
    if n == 0 {
        let new = VARIABLES.fetch_add(1, Relaxed);
        n = v.number.compare_exchange(0, new, AcqRel, Acquire).map_or_else(|there| there, |_| new);
    }
    let key = key();
    let mut table = system::get(key) as *mut usize;
    unsafe {
        let len = if table.is_null() { 0 } else { *table };
        if n >= len {
            let more = (n + 1).next_power_of_two().max(64);
            let wide = fresh(more * WORD, WORD) as *mut usize;
            if len > 0 {
                copy_nonoverlapping(table, wide, len);
            }
            *wide = more;
            if !system::set(key, wide as *mut u8) {
                abort();
            }
            table = wide;
        }
        let place = table.add(n);
        if *place == 0 {
            let p = fresh(v.size, v.align);
            if !v.first.is_null() {
                copy_nonoverlapping(v.first, p, v.size);
            }
            *place = p as usize;
        }
        *place as *mut u8
    }
}
