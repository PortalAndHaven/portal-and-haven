#include "CHavenSystem.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <unistd.h>

static int signal_pipe_read_end = -1;
static volatile sig_atomic_t signal_pipe_write_end = -1;

static void write_signal_number(int signal_number) {
    int saved_errno = errno;
    int fd = signal_pipe_write_end;
    if (fd >= 0) {
        unsigned char byte = (unsigned char)signal_number;
        ssize_t ignored = write(fd, &byte, 1);
        (void)ignored;
    }
    errno = saved_errno;
}

static int prepare_pipe_end(int fd) {
    int flags = fcntl(fd, F_GETFL);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
        return -1;
    }
    flags = fcntl(fd, F_GETFD);
    if (flags < 0 || fcntl(fd, F_SETFD, flags | FD_CLOEXEC) < 0) {
        return -1;
    }
    return 0;
}

int haven_signal_pipe(void) {
    if (signal_pipe_read_end >= 0) {
        return signal_pipe_read_end;
    }

    int ends[2];
    if (pipe(ends) < 0) {
        return -1;
    }
    if (prepare_pipe_end(ends[0]) < 0 || prepare_pipe_end(ends[1]) < 0) {
        int error = errno;
        close(ends[0]);
        close(ends[1]);
        errno = error;
        return -1;
    }

    signal_pipe_read_end = ends[0];
    signal_pipe_write_end = ends[1];
    return signal_pipe_read_end;
}

int haven_signal_watch(int signal_number) {
    struct sigaction action;
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_RESTART;
    action.sa_handler = write_signal_number;
    if (sigaction(signal_number, &action, NULL) < 0) {
        return errno;
    }
    return 0;
}

int haven_signal_ignore(int signal_number) {
    struct sigaction action;
    sigemptyset(&action.sa_mask);
    action.sa_flags = 0;
    action.sa_handler = SIG_IGN;
    if (sigaction(signal_number, &action, NULL) < 0) {
        return errno;
    }
    return 0;
}
