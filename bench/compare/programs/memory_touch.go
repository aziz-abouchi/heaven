package main

import (
    "fmt"
    "runtime"
)

//go:noinline
func fill(values []uint64) {
    for i := range values { values[i] = uint64(i) }
}

//go:noinline
func checksum(values []uint64) uint64 {
    var sum uint64
    for _, value := range values { sum += value }
    return sum
}

func main() {
    values := make([]uint64, 1000000)
    fill(values)
    sum := checksum(values)
    runtime.KeepAlive(values)
    fmt.Println(sum)
}
