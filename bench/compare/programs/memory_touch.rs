use std::alloc::{GlobalAlloc, Layout, System};
fn main() {
    let n: usize = 16_000_000;
    let layout = Layout::array::<i64>(n).expect("layout");
    let ptr = unsafe { System.alloc(layout) as *mut i64 };
    if ptr.is_null() { std::process::exit(2); }
    for i in 0..n { unsafe { std::ptr::write_volatile(ptr.add(i), i as i64); } }
    let mut sum = 0_i64;
    for i in 0..n {
        sum += unsafe { std::ptr::read_volatile(ptr.add(i)) };
    }
    unsafe { System.dealloc(ptr as *mut u8, layout); }
    println!("{}", std::hint::black_box(sum));
}
