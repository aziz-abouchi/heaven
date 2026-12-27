fn main() {
    let n: i64 = std::hint::black_box(3_000_000);
    let mut acc: i64 = 0;
    for i in (1..=n).rev() { acc += i * i; }
    println!("{}", std::hint::black_box(acc));
}
