package main

import "fmt"

func powI64(base int64, exponent int64) int64 {
    if exponent == 0 { return 1 }
    return base * powI64(base, exponent-1)
}
func main() {
    fmt.Println(powI64(3, 30))
}
