package main

import (
    "fmt"
    "os"
    "strconv"
)

func main() {
    n := uint64(3000000)
    if len(os.Args) > 1 {
        if parsed, err := strconv.ParseUint(os.Args[1], 10, 64); err == nil { n = parsed }
    }
    var acc uint64
    for i := n; i > 0; i-- { acc += i * i }
    fmt.Println(acc)
}
