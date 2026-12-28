fn sum_squares(n: i64) -> i64 {
    let mut acc = 0_i64;
    for i in (1..=n).rev() { acc += i * i; }
    acc
}
fn main() {
    let mut acc = 0_i64;
    for n in (2_999_985_i64..=3_000_000_i64).rev().step_by(2) {
        acc += sum_squares(n) - sum_squares(n - 1);
    }
    println!("{}", std::hint::black_box(acc));
}
