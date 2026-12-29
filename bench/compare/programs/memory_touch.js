const values = new BigInt64Array(1_000_000);
for (let i = 0; i < values.length; i++) {
    values[i] = BigInt(i);
}
let checksum = 0n;
for (const value of values) {
    checksum += value;
}
process.stdout.write(checksum.toString() + "\n");
