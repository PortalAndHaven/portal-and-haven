#include "CHavenSystem.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>
#include <util.h>

#include <TargetConditionals.h>

// Only a Mac starts a program. An iPhone or an iPad cannot start a process.
#if TARGET_OS_OSX

static const int highest_fd_to_close = 4096;

static void close_quietly(int fd) {
    if (fd >= 0) {
        close(fd);
    }
}

static int set_close_on_exec(int fd) {
    int flags = fcntl(fd, F_GETFD);
    if (flags < 0) {
        return errno;
    }
    if (fcntl(fd, F_SETFD, flags | FD_CLOEXEC) < 0) {
        return errno;
    }
    return 0;
}

static int set_non_blocking(int fd) {
    int flags = fcntl(fd, F_GETFL);
    if (flags < 0) {
        return errno;
    }
    if (fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
        return errno;
    }
    return 0;
}

static void report_and_exit(int report_fd, int error) {
    ssize_t ignored = write(report_fd, &error, sizeof(error));
    (void)ignored;
    _exit(127);
}

// Only async-signal-safe calls are permitted here, because this runs after fork.
static void run_child(int slave,
                      int report_fd,
                      const char *path,
                      char *const argv[],
                      char *const envp[],
                      const char *working_directory) {
    if (setsid() < 0) {
        report_and_exit(report_fd, errno);
    }
    if (ioctl(slave, TIOCSCTTY, 0) < 0) {
        report_and_exit(report_fd, errno);
    }
    if (dup2(slave, STDIN_FILENO) < 0 || dup2(slave, STDOUT_FILENO) < 0 || dup2(slave, STDERR_FILENO) < 0) {
        report_and_exit(report_fd, errno);
    }

    for (int fd = STDERR_FILENO + 1; fd < highest_fd_to_close; fd++) {
        if (fd != report_fd) {
            close(fd);
        }
    }

    for (int signal_number = 1; signal_number < NSIG; signal_number++) {
        signal(signal_number, SIG_DFL);
    }
    sigset_t no_signals;
    sigemptyset(&no_signals);
    sigprocmask(SIG_SETMASK, &no_signals, NULL);

    if (working_directory != NULL && chdir(working_directory) < 0) {
        report_and_exit(report_fd, errno);
    }

    execve(path, argv, envp);
    report_and_exit(report_fd, errno);
}

static int read_child_error(int report_fd) {
    int child_error = 0;
    ssize_t count;
    do {
        count = read(report_fd, &child_error, sizeof(child_error));
    } while (count < 0 && errno == EINTR);

    if (count == (ssize_t)sizeof(child_error)) {
        return child_error;
    }
    return 0;
}

int haven_spawn_on_pty(const char *path,
                       char *const argv[],
                       char *const envp[],
                       const char *working_directory,
                       unsigned short columns,
                       unsigned short rows,
                       unsigned short width_px,
                       unsigned short height_px,
                       int *master_fd,
                       pid_t *child_pid) {
    int master = -1;
    int slave = -1;
    struct winsize size = {
        .ws_row = rows,
        .ws_col = columns,
        .ws_xpixel = width_px,
        .ws_ypixel = height_px,
    };

    if (openpty(&master, &slave, NULL, NULL, &size) < 0) {
        return errno;
    }

    // With IUTF8 the line editor of the kernel erases a whole character, not one byte.
    struct termios attributes;
    if (tcgetattr(slave, &attributes) == 0) {
        attributes.c_iflag |= IUTF8;
        tcsetattr(slave, TCSANOW, &attributes);
    }

    // The write end closes on a successful exec. So an empty read means that the program started.
    int report[2];
    if (pipe(report) < 0) {
        int error = errno;
        close_quietly(master);
        close_quietly(slave);
        return error;
    }
    int error = set_close_on_exec(report[1]);
    if (error != 0) {
        close_quietly(master);
        close_quietly(slave);
        close_quietly(report[0]);
        close_quietly(report[1]);
        return error;
    }

    pid_t pid = fork();
    if (pid < 0) {
        error = errno;
        close_quietly(master);
        close_quietly(slave);
        close_quietly(report[0]);
        close_quietly(report[1]);
        return error;
    }

    if (pid == 0) {
        close(report[0]);
        close(master);
        run_child(slave, report[1], path, argv, envp, working_directory);
    }

    close_quietly(slave);
    close_quietly(report[1]);

    int child_error = read_child_error(report[0]);
    close_quietly(report[0]);
    if (child_error != 0) {
        waitpid(pid, NULL, 0);
        close_quietly(master);
        return child_error;
    }

    error = set_close_on_exec(master);
    if (error == 0) {
        error = set_non_blocking(master);
    }
    if (error != 0) {
        kill(pid, SIGKILL);
        waitpid(pid, NULL, 0);
        close_quietly(master);
        return error;
    }

    *master_fd = master;
    *child_pid = pid;
    return 0;
}

#endif

int haven_set_window_size(int fd,
                          unsigned short columns,
                          unsigned short rows,
                          unsigned short width_px,
                          unsigned short height_px) {
    struct winsize size = {
        .ws_row = rows,
        .ws_col = columns,
        .ws_xpixel = width_px,
        .ws_ypixel = height_px,
    };
    if (ioctl(fd, TIOCSWINSZ, &size) < 0) {
        return errno;
    }
    return 0;
}

int haven_get_window_size(int fd,
                          unsigned short *columns,
                          unsigned short *rows,
                          unsigned short *width_px,
                          unsigned short *height_px) {
    struct winsize size;
    if (ioctl(fd, TIOCGWINSZ, &size) < 0) {
        return errno;
    }
    *columns = size.ws_col;
    *rows = size.ws_row;
    *width_px = size.ws_xpixel;
    *height_px = size.ws_ypixel;
    return 0;
}
