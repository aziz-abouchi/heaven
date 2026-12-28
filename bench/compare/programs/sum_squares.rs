#[no_mangle]
pub static mut WORKLOAD_N: i64 = 3_000_000;

#[inline(never)]
#[no_mangle]
pub extern "C" fn sum_squares(n: i64) -> i64 {
    let mut acc = 0_i64;
    for i in (1..=n).rev() { acc += i * i; }
    acc
}

fn main() {
    let n = unsafe { std::ptr::read_volatile(std::ptr::addr_of!(WORKLOAD_N)) };
    let mut acc = 0_i64;
    for offset in (0_i64..16).step_by(2) {
        acc += sum_squares(n - offset) - sum_squares(n - offset - 1);
    }
    println!("{}", std::hint::black_box(acc));
}
