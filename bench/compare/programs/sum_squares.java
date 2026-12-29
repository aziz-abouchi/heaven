public final class SumSquares {
    public static void main(String[] args) {
        long total = 0L;
        for (long i = 1L; i <= 3_000_000L; i++) {
            total += i * i;
        }
        System.out.println(total);
    }
}
