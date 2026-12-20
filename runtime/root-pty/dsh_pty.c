#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

static const char MAGIC[] = "DSH_ROOT_PTY_V1\n";

enum {
    FRAME_DATA = 0x01,
    FRAME_RESIZE = 0x02,
    FRAME_READY = 0x02,
    FRAME_SIGNAL = 0x03,
    FRAME_EXIT = 0x03,
    FRAME_CLOSE = 0x04,
};

#define MAX_IN_FRAME 65536u
#define MAX_OUT_CHUNK 16384u
#define MAX_EXIT_DRAIN_BYTES 65536u
#define PTY_OUT_CAP 262144u
#define CLOSE_GRACE_MS 500

static int g_sigchld_write_fd = -1;

static void on_sigchld(int sig) {
    (void)sig;
    int saved = errno;
    if (g_sigchld_write_fd >= 0) {
        uint8_t byte = 1;
        ssize_t ignored = write(g_sigchld_write_fd, &byte, 1);
        (void)ignored;
    }
    errno = saved;
}

static uint32_t read_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static uint16_t read_be16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

static void write_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xffu);
    p[1] = (uint8_t)((v >> 16) & 0xffu);
    p[2] = (uint8_t)((v >> 8) & 0xffu);
    p[3] = (uint8_t)(v & 0xffu);
}

static int set_nonblock(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0) return -1;
    return fcntl(fd, F_SETFL, flags | O_NONBLOCK);
}

static int write_all(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, p + off, len - off);
        if (n > 0) {
            off += (size_t)n;
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else {
            return -1;
        }
    }
    return 0;
}

static int write_frame(uint8_t type, const void *payload, uint32_t len) {
    uint8_t header[5];
    header[0] = type;
    write_be32(header + 1, len);
    if (write_all(STDOUT_FILENO, header, sizeof(header)) < 0) return -1;
    if (len > 0 && write_all(STDOUT_FILENO, payload, len) < 0) return -1;
    return 0;
}

static uint16_t clamp_u16(int v, uint16_t lo, uint16_t hi) {
    if (v < (int)lo) return lo;
    if (v > (int)hi) return hi;
    return (uint16_t)v;
}

static int64_t monotonic_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (int64_t)ts.tv_sec * 1000 + (int64_t)(ts.tv_nsec / 1000000);
}

static void kill_group_hard(pid_t child_pid) {
    if (child_pid > 1) {
        /* Target both the process group and direct PID in case teardown races before setsid(). */
        kill(-child_pid, SIGKILL);
        kill(child_pid, SIGKILL);
        int status = 0;
        while (waitpid(child_pid, &status, 0) < 0 && errno == EINTR) {}
    }
}

static int open_pty_master(char *slave_path, size_t slave_cap) {
    int master = open("/dev/ptmx", O_RDWR | O_NOCTTY | O_CLOEXEC);
    if (master < 0) return -1;
    int unlock = 0;
    if (ioctl(master, TIOCSPTLCK, &unlock) != 0) {
        close(master);
        return -1;
    }
    if (ptsname_r(master, slave_path, slave_cap) != 0) {
        unsigned int pty_num = 0;
        if (ioctl(master, TIOCGPTN, &pty_num) != 0) {
            close(master);
            return -1;
        }
        int n = snprintf(slave_path, slave_cap, "/dev/pts/%u", pty_num);
        if (n < 0 || (size_t)n >= slave_cap) {
            close(master);
            return -1;
        }
    }
    return master;
}

static void apply_winsize(int master, pid_t child_pid, uint16_t cols, uint16_t rows,
                          uint16_t xpx, uint16_t ypx, bool notify) {
    struct winsize ws;
    memset(&ws, 0, sizeof(ws));
    ws.ws_col = clamp_u16((int)cols, 2, 500);
    ws.ws_row = clamp_u16((int)rows, 1, 200);
    ws.ws_xpixel = xpx;
    ws.ws_ypixel = ypx;
    (void)ioctl(master, TIOCSWINSZ, &ws);
    if (notify && child_pid > 1) {
        pid_t fg = tcgetpgrp(master);
        if (fg > 1) kill(-fg, SIGWINCH);
        if (fg != child_pid) kill(-child_pid, SIGWINCH);
    }
}

static void deliver_signal(int master, pid_t child_pid, uint8_t sig) {
    if (child_pid <= 1) return;
    switch (sig) {
        case SIGINT:
        case SIGQUIT:
        case SIGTSTP: {
            pid_t fg = tcgetpgrp(master);
            if (fg > 1) kill(-fg, (int)sig);
            else kill(-child_pid, (int)sig);
            break;
        }
        case SIGHUP:
        case SIGTERM:
        case SIGKILL:
            kill(-child_pid, (int)sig);
            break;
        default:
            break;
    }
}

static void exec_child(const char *slave_path, const char *shell, const char *cwd) {
    signal(SIGPIPE, SIG_DFL);
    signal(SIGINT, SIG_DFL);
    signal(SIGQUIT, SIG_DFL);
    signal(SIGTERM, SIG_DFL);
    signal(SIGHUP, SIG_DFL);
    signal(SIGTSTP, SIG_DFL);
    signal(SIGWINCH, SIG_DFL);
    signal(SIGCHLD, SIG_DFL);

    if (setsid() < 0) _exit(126);
    int slave = open(slave_path, O_RDWR);
    if (slave < 0) _exit(126);
    (void)ioctl(slave, TIOCSCTTY, 0);

    if (dup2(slave, STDIN_FILENO) < 0 ||
        dup2(slave, STDOUT_FILENO) < 0 ||
        dup2(slave, STDERR_FILENO) < 0) {
        _exit(126);
    }
    if (slave > STDERR_FILENO) close(slave);

    if (cwd && cwd[0] == '/' && chdir(cwd) != 0) {
        if (chdir("/data/local/tmp") != 0) (void)chdir("/");
    } else if (!cwd || cwd[0] != '/') {
        if (chdir("/data/local/tmp") != 0) (void)chdir("/");
    }

    static const char *const keep_vars[] = {
        "ANDROID_ROOT", "ANDROID_DATA", "ANDROID_RUNTIME_ROOT",
        "ANDROID_ART_ROOT", "ANDROID_I18N_ROOT", "ANDROID_TZDATA_ROOT",
    };
    char *envp[20];
    size_t envc = 0;
    envp[envc++] = "TERM=xterm-256color";
    envp[envc++] = "COLORTERM=truecolor";
    envp[envc++] = "LANG=C.UTF-8";
    envp[envc++] = "HOME=/data/local/tmp";
    envp[envc++] = "TMPDIR=/data/local/tmp";
    envp[envc++] = "PATH=/system/bin:/system/xbin:/vendor/bin:/apex/com.android.runtime/bin:/sbin";

    char inherited_buf[6][256];
    for (size_t i = 0; i < sizeof(keep_vars) / sizeof(keep_vars[0]); i++) {
        const char *val = getenv(keep_vars[i]);
        if (val && val[0] == '/') {
            int n = snprintf(inherited_buf[i], sizeof(inherited_buf[i]), "%s=%s", keep_vars[i], val);
            if (n > 0 && (size_t)n < sizeof(inherited_buf[i])) {
                envp[envc++] = inherited_buf[i];
            }
        }
    }
    envp[envc] = NULL;

    char *argv[2];
    argv[0] = (char *)shell;
    argv[1] = NULL;
    execve(shell, argv, envp);
    _exit(127);
}

static bool drain_master_nonblock(int master) {
    uint8_t buf[MAX_OUT_CHUNK];
    size_t drained = 0;
    while (drained < MAX_EXIT_DRAIN_BYTES) {
        size_t want = sizeof(buf);
        if (MAX_EXIT_DRAIN_BYTES - drained < want) {
            want = MAX_EXIT_DRAIN_BYTES - drained;
        }
        ssize_t n = read(master, buf, want);
        if (n > 0) {
            drained += (size_t)n;
            if (write_frame(FRAME_DATA, buf, (uint32_t)n) < 0) return false;
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        return true;
    }
    return true;
}

static void send_exit_and_quit(int status) {
    int32_t exit_code = -1;
    uint32_t term_signal = 0;
    if (WIFEXITED(status)) {
        exit_code = WEXITSTATUS(status);
    } else if (WIFSIGNALED(status)) {
        term_signal = (uint32_t)WTERMSIG(status);
    }
    uint8_t payload[8];
    write_be32(payload, (uint32_t)exit_code);
    write_be32(payload + 4, term_signal);
    (void)write_frame(FRAME_EXIT, payload, sizeof(payload));
}

int main(int argc, char **argv) {
    const char *shell = "/system/bin/sh";
    const char *cwd = "/data/local/tmp";
    uint16_t cols = 80;
    uint16_t rows = 24;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--shell") == 0 && i + 1 < argc) {
            shell = argv[++i];
        } else if (strcmp(argv[i], "--cwd") == 0 && i + 1 < argc) {
            cwd = argv[++i];
        } else if (strcmp(argv[i], "--cols") == 0 && i + 1 < argc) {
            cols = clamp_u16(atoi(argv[++i]), 2, 500);
        } else if (strcmp(argv[i], "--rows") == 0 && i + 1 < argc) {
            rows = clamp_u16(atoi(argv[++i]), 1, 200);
        }
    }

    if (shell[0] != '/' || access(shell, X_OK) != 0) {
        return 2;
    }

    signal(SIGPIPE, SIG_IGN);

    int sig_pipe[2] = {-1, -1};
    if (pipe2(sig_pipe, O_NONBLOCK | O_CLOEXEC) != 0) {
        return 3;
    }
    g_sigchld_write_fd = sig_pipe[1];

    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_sigchld;
    sa.sa_flags = SA_RESTART | SA_NOCLDSTOP;
    if (sigaction(SIGCHLD, &sa, NULL) != 0) {
        return 4;
    }

    char slave_path[128];
    int master = open_pty_master(slave_path, sizeof(slave_path));
    if (master < 0) {
        return 5;
    }
    apply_winsize(master, 0, cols, rows, 0, 0, false);

    pid_t child_pid = fork();
    if (child_pid < 0) {
        close(master);
        return 6;
    }
    if (child_pid == 0) {
        close(sig_pipe[0]);
        close(sig_pipe[1]);
        exec_child(slave_path, shell, cwd);
    }

    if (set_nonblock(master) != 0 || set_nonblock(STDIN_FILENO) != 0) {
        kill_group_hard(child_pid);
        close(master);
        return 7;
    }

    if (write_all(STDOUT_FILENO, MAGIC, sizeof(MAGIC) - 1) < 0) {
        kill_group_hard(child_pid);
        close(master);
        return 8;
    }
    uint8_t ready_payload[8];
    write_be32(ready_payload, (uint32_t)getuid());
    write_be32(ready_payload + 4, (uint32_t)child_pid);
    if (write_frame(FRAME_READY, ready_payload, sizeof(ready_payload)) < 0) {
        kill_group_hard(child_pid);
        close(master);
        return 9;
    }

    static uint8_t in_buf[5 + MAX_IN_FRAME];
    size_t in_len = 0;

    static uint8_t pty_out[PTY_OUT_CAP];
    size_t pty_out_off = 0;
    size_t pty_out_len = 0;

    static uint8_t read_chunk[MAX_OUT_CHUNK];

    bool closing = false;
    int64_t close_deadline = 0;
    bool child_exited = false;
    int child_status = 0;
    bool master_eof = false;

    while (!child_exited) {
        int timeout_ms = -1;
        if (closing) {
            int64_t now = monotonic_ms();
            if (now >= close_deadline) {
                kill_group_hard(child_pid);
                child_exited = true;
                child_status = SIGKILL;
                break;
            }
            timeout_ms = (int)(close_deadline - now);
        } else if (master_eof) {
            timeout_ms = 50;
        }

        struct pollfd fds[3];
        // Wait for stdin frames only when the PTY output queue has room for a full frame.
        bool can_read_stdin = !closing && (PTY_OUT_CAP - pty_out_len >= MAX_IN_FRAME);
        fds[0].fd = STDIN_FILENO;
        fds[0].events = can_read_stdin ? POLLIN : 0;
        fds[0].revents = 0;

        fds[1].fd = master_eof ? -1 : master;
        fds[1].events = (short)(POLLIN | (pty_out_len > 0 ? POLLOUT : 0));
        fds[1].revents = 0;

        fds[2].fd = sig_pipe[0];
        fds[2].events = POLLIN;
        fds[2].revents = 0;

        int rc = poll(fds, 3, timeout_ms);
        if (rc < 0) {
            if (errno == EINTR) continue;
            kill_group_hard(child_pid);
            close(master);
            return 10;
        }

        // Control pipe closed or broken: tear down the entire root process group immediately.
        if (fds[0].revents & (POLLERR | POLLNVAL)) {
            kill_group_hard(child_pid);
            close(master);
            return 0;
        }
        if (fds[0].revents & POLLIN) {
            ssize_t n = read(STDIN_FILENO, in_buf + in_len, sizeof(in_buf) - in_len);
            if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) {
                kill_group_hard(child_pid);
                close(master);
                return 0;
            }
            if (n > 0) {
                in_len += (size_t)n;
                size_t pos = 0;
                while (in_len - pos >= 5) {
                    uint8_t ftype = in_buf[pos];
                    uint32_t flen = read_be32(in_buf + pos + 1);
                    if (flen > MAX_IN_FRAME) {
                        kill_group_hard(child_pid);
                        close(master);
                        return 0;
                    }
                    if (in_len - pos < 5 + (size_t)flen) break;
                    const uint8_t *payload = in_buf + pos + 5;
                    pos += 5 + (size_t)flen;

                    if (ftype == FRAME_DATA) {
                        if (flen > 0 && !master_eof) {
                            if (pty_out_off > 0 && pty_out_off + pty_out_len + flen > PTY_OUT_CAP) {
                                memmove(pty_out, pty_out + pty_out_off, pty_out_len);
                                pty_out_off = 0;
                            }
                            if (pty_out_off + pty_out_len + flen <= PTY_OUT_CAP) {
                                memcpy(pty_out + pty_out_off + pty_out_len, payload, flen);
                                pty_out_len += flen;
                            }
                        }
                    } else if (ftype == FRAME_RESIZE && flen == 8) {
                        uint16_t c = read_be16(payload);
                        uint16_t r = read_be16(payload + 2);
                        uint16_t xpx = read_be16(payload + 4);
                        uint16_t ypx = read_be16(payload + 6);
                        apply_winsize(master, child_pid, c, r, xpx, ypx, true);
                    } else if (ftype == FRAME_SIGNAL && flen == 1) {
                        deliver_signal(master, child_pid, payload[0]);
                    } else if (ftype == FRAME_CLOSE) {
                        if (!closing) {
                            closing = true;
                            close_deadline = monotonic_ms() + CLOSE_GRACE_MS;
                            if (child_pid > 1) {
                                if (kill(-child_pid, SIGHUP) < 0 && errno == ESRCH) {
                                    kill(child_pid, SIGHUP);
                                }
                            }
                        }
                    }
                }
                if (pos > 0) {
                    memmove(in_buf, in_buf + pos, in_len - pos);
                    in_len -= pos;
                }
            }
        } else if (fds[0].revents & POLLHUP) {
            kill_group_hard(child_pid);
            close(master);
            return 0;
        }

        if (!master_eof && (fds[1].revents & POLLOUT) && pty_out_len > 0) {
            ssize_t n = write(master, pty_out + pty_out_off, pty_out_len);
            if (n > 0) {
                pty_out_off += (size_t)n;
                pty_out_len -= (size_t)n;
                if (pty_out_len == 0) pty_out_off = 0;
            } else if (n < 0 && errno != EAGAIN && errno != EINTR) {
                master_eof = true;
            }
        }

        if (!master_eof && (fds[1].revents & (POLLIN | POLLHUP | POLLERR))) {
            for (;;) {
                ssize_t n = read(master, read_chunk, sizeof(read_chunk));
                if (n > 0) {
                    if (write_frame(FRAME_DATA, read_chunk, (uint32_t)n) < 0) {
                        kill_group_hard(child_pid);
                        close(master);
                        return 0;
                    }
                    continue;
                }
                if (n < 0 && errno == EINTR) continue;
                if (n < 0 && errno == EAGAIN) break;
                // EOF or EIO on PTY master means the slave side is closed.
                master_eof = true;
                break;
            }
        }

        if (fds[2].revents & POLLIN) {
            uint8_t sink[32];
            while (read(sig_pipe[0], sink, sizeof(sink)) > 0) {}
        }

        pid_t reaped = waitpid(child_pid, &child_status, WNOHANG);
        if (reaped == child_pid) {
            child_exited = true;
        } else if (master_eof && !closing) {
            // Slave closed; allow a short grace window before forcing teardown.
            closing = true;
            close_deadline = monotonic_ms() + CLOSE_GRACE_MS;
        }
    }

    if (!master_eof) {
        (void)drain_master_nonblock(master);
    }
    close(master);
    close(sig_pipe[0]);
    close(sig_pipe[1]);
    send_exit_and_quit(child_status);
    return 0;
}
