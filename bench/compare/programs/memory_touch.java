public final class MemoryTouch {
    public static void main(String[] args) {
        long[] values = new long[1_000_000];
        for (int i = 0; i < values.length; i++) {
            values[i] = i;
        }
        long checksum = 0L;
        for (long value : values) {
            checksum += value;
        }
        System.out.println(checksum);
    }
}
