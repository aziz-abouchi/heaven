let total = 0n;
for (let i = 1n; i <= 3_000_000n; i += 1n) {
    total += i * i;
}
process.stdout.write(total.toString() + "\n");
