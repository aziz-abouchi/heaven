package main

import "fmt"

func main() {
    var sum uint64
    for i := uint64(1); i <= 3_000_000; i++ {
        sum += i * i
    }
    fmt.Println(sum)
}
