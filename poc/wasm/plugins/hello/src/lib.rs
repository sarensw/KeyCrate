//! A KeyCrate plugin in Rust: counts presses on its key, and fetches a page title over the
//! host's HTTP capability. `spin` and `hog` misbehave on purpose, to test the host's limits.

#[link(wasm_import_module = "keycrate")]
extern "C" {
    fn set_title(ptr: *const u8, len: usize);
    fn http_get(ptr: *const u8, len: usize) -> i32; // only linked when the user granted "network"
}

fn title(text: &str) {
    unsafe { set_title(text.as_ptr(), text.len()) }
}

/// The host writes responses into the plugin's memory: it asks for room here.
#[no_mangle]
pub extern "C" fn alloc(len: usize) -> *mut u8 {
    let mut buffer = Vec::<u8>::with_capacity(len);
    let pointer = buffer.as_mut_ptr();
    std::mem::forget(buffer);
    pointer
}

static mut PRESSES: u32 = 0;

#[no_mangle]
pub extern "C" fn on_press() {
    let presses = unsafe {
        PRESSES += 1;
        PRESSES
    };
    title(&format!("Pressed {presses}"));
}

#[no_mangle]
pub extern "C" fn fetch() {
    let url = "https://example.com";
    unsafe { http_get(url.as_ptr(), url.len()) };
}

/// The answer to `http_get`, some time later. The host owns nothing in here once it returns.
#[no_mangle]
pub extern "C" fn on_http(_id: i32, status: i32, ptr: *mut u8, len: usize) {
    let body = unsafe { Vec::from_raw_parts(ptr, len, len) };
    let text = String::from_utf8_lossy(&body);
    let page = text.split("<title>").nth(1).and_then(|rest| rest.split("</title>").next()).unwrap_or("no title");
    title(&format!("{page} ({status})"));
}

/// Never returns: the host's time limit has to stop it.
#[no_mangle]
pub extern "C" fn spin() {
    let mut n: u64 = 0;
    loop {
        n = std::hint::black_box(n.wrapping_add(1));
    }
}

/// Asks for 64 KiB pages until the host says no; returns how many it got.
#[no_mangle]
pub extern "C" fn hog() -> i32 {
    let mut pages = 0;
    while core::arch::wasm32::memory_grow(0, 16) != usize::MAX {
        pages += 16;
    }
    pages
}
