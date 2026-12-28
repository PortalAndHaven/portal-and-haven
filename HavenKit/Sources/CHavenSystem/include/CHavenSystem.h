#ifndef C_HAVEN_SYSTEM_H
#define C_HAVEN_SYSTEM_H

#include <TargetConditionals.h>
#include <stdbool.h>
#include <sys/types.h>

#if TARGET_OS_OSX
#include <xpc/xpc.h>
#endif

/// Starts a program on a new pseudo-terminal.
///
/// The program becomes the leader of a new session and the pseudo-terminal becomes its
/// controlling terminal. `master_fd` is non-blocking and closes on exec.
///
/// Returns 0 on success. Returns the errno value of the step that failed otherwise. Only on macOS.
int haven_spawn_on_pty(const char *path,
                       char *const argv[],
                       char *const envp[],
                       const char *working_directory,
                       unsigned short columns,
                       unsigned short rows,
                       unsigned short width_px,
                       unsigned short height_px,
                       int *master_fd,
                       pid_t *child_pid);

/// Sets the size of a pseudo-terminal. The kernel then sends SIGWINCH to the program.
/// Returns 0 on success or an errno value.
int haven_set_window_size(int fd,
                          unsigned short columns,
                          unsigned short rows,
                          unsigned short width_px,
                          unsigned short height_px);

/// Reads the size of a terminal. Returns 0 on success or an errno value.
int haven_get_window_size(int fd,
                          unsigned short *columns,
                          unsigned short *rows,
                          unsigned short *width_px,
                          unsigned short *height_px);

/// Creates the pipe that receives one byte, the signal number, for each watched signal.
/// Returns the read end, or -1 with errno set. A second call returns the same read end.
int haven_signal_pipe(void);

/// Makes a signal write its number to the pipe of `haven_signal_pipe`.
/// Returns 0 on success or an errno value.
int haven_signal_watch(int signal_number);

/// Makes the process ignore a signal. Returns 0 on success or an errno value.
int haven_signal_ignore(int signal_number);

/// Makes macOS give an error when this process cannot read an item of the keychain. Without this,
/// macOS shows a question to the user. A program in the background must not do that.
/// Returns 0 on success or a status of the Security framework. Only on macOS.
int haven_keychain_never_asks(void);

#if TARGET_OS_OSX
/// True when an XPC message came from a program with this signing identifier and with the developer team
/// of this process. It looks at the program that runs. So it also works after an update replaced the file
/// of that program.
bool haven_message_is_from(xpc_object_t message, const char *signing_identifier);
#endif

#endif
