fn main() {
    let n: usize = 1_000_000;
    let mut values: Vec<i64> = Vec::with_capacity(n);
    for i in 0..n { values.push(i as i64); }
    std::hint::black_box(values.as_mut_ptr());
    let mut sum: i64 = 0;
    for i in 0..n {
        let value = unsafe { std::ptr::read_volatile(values.as_ptr().add(i)) };
        sum += value;
    }
    println!("{}", std::hint::black_box(sum));
}
