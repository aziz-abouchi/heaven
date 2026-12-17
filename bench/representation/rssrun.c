/* rssrun : lance une commande et rapporte sur stderr "RSSRUN <ko> <secondes> <code>".
 *
 * Pourquoi un lanceur C : sous Linux, ru_maxrss d'un fils conserve le pic de RSS du processus
 * qui l'a forke (meme apres exec). Lance depuis Python (~14 Mo), tout programme semble peser au
 * moins 14 Mo et les petites mesures disparaissent. Ce lanceur pese environ 1 Mo.
 * Compilation : cc -O2 -o rssrun rssrun.c   (faite automatiquement par measure.py)
 */
#include <stdio.h>
#include <time.h>
#include <unistd.h>
#include <sys/resource.h>
#include <sys/wait.h>

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    pid_t p = fork();
    if (p == 0) {
        execvp(argv[1], argv + 1);
        _exit(127);
    }
    int st = 0;
    struct rusage ru;
    wait4(p, &st, 0, &ru);
    clock_gettime(CLOCK_MONOTONIC, &b);
    double s = (b.tv_sec - a.tv_sec) + (b.tv_nsec - a.tv_nsec) / 1e9;
    int code = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
    fprintf(stderr, "RSSRUN %ld %.6f %d\n", ru.ru_maxrss, s, code);
    return 0;
}
