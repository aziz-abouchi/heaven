package main

import (
    "fmt"
    "runtime"
)

func main() {
    const n = 1_000_000
    values := make([]int64, n)
    for i := range values {
        values[i] = int64(i)
    }

    var sum int64
    for _, value := range values {
        sum += value
    }

    fmt.Println(sum)
    runtime.KeepAlive(values)
}
