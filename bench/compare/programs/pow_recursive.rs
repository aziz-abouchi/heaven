fn pow_i64(base: i64, exponent: i64) -> i64 {
    if exponent == 0 { 1 } else { base * pow_i64(base, exponent - 1) }
}
fn main() {
    println!("{}", pow_i64(3, 30));
}
