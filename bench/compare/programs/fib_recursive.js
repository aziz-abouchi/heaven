function fib(n) {
    if (n < 2) return n;
    return fib(n - 1) + fib(n - 2);
}

process.stdout.write(String(fib(30)) + "\n");
