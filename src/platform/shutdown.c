#define _POSIX_C_SOURCE 200809L

#if defined(_WIN32)

#include <windows.h>

static volatile LONG heaven_shutdown_flag = 0;

static BOOL WINAPI heaven_console_handler(DWORD event_type) {
    switch (event_type) {
        case CTRL_C_EVENT:
        case CTRL_BREAK_EVENT:
        case CTRL_CLOSE_EVENT:
        case CTRL_LOGOFF_EVENT:
        case CTRL_SHUTDOWN_EVENT:
            InterlockedExchange(&heaven_shutdown_flag, 1);
            return TRUE;
        default:
            return FALSE;
    }
}

int heaven_shutdown_install(void) {
    return SetConsoleCtrlHandler(heaven_console_handler, TRUE) ? 0 : -1;
}

int heaven_shutdown_requested(void) {
    return InterlockedCompareExchange(&heaven_shutdown_flag, 0, 0) != 0;
}

#elif defined(__unix__) || defined(__APPLE__)

#include <signal.h>
#include <string.h>

static volatile sig_atomic_t heaven_shutdown_flag = 0;

static void heaven_signal_handler(int signal_number) {
    (void)signal_number;
    heaven_shutdown_flag = 1;
}

int heaven_shutdown_install(void) {
    struct sigaction action;
    memset(&action, 0, sizeof(action));
    action.sa_handler = heaven_signal_handler;
    sigemptyset(&action.sa_mask);
    action.sa_flags = 0;

    if (sigaction(SIGINT, &action, 0) != 0) return -1;
    if (sigaction(SIGTERM, &action, 0) != 0) return -1;
    return 0;
}

int heaven_shutdown_requested(void) {
    return heaven_shutdown_flag != 0;
}

#else
#error "Heaven shutdown handler: plateforme native non prise en charge"
#endif
