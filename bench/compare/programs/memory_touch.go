package main

import (
    "fmt"
    "os"
    "strconv"
)

func main() {
    n := 1000000
    if len(os.Args) > 1 {
        if parsed, err := strconv.Atoi(os.Args[1]); err == nil && parsed > 0 { n = parsed }
    }
    values := make([]uint64, n)
    for i := range values { values[i] = uint64(i) }
    var sum uint64
    for _, value := range values { sum += value }
    fmt.Println(sum)
}
