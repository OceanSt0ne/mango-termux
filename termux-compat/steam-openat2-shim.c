#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/syscall.h>
#include <unistd.h>

#ifndef __NR_openat2
#define __NR_openat2 437
#endif

typedef long (*next_syscall_fn)(long number, long a1, long a2, long a3,
                                long a4, long a5, long a6);

static next_syscall_fn cached_syscall;
static _Thread_local int resolving_syscall;

long syscall(long number, ...)
{
    if (number == __NR_openat2) {
        errno = ENOSYS;
        return -1;
    }

    va_list ap;

    va_start(ap, number);
    long a1 = va_arg(ap, long);
    long a2 = va_arg(ap, long);
    long a3 = va_arg(ap, long);
    long a4 = va_arg(ap, long);
    long a5 = va_arg(ap, long);
    long a6 = va_arg(ap, long);
    va_end(ap);

    next_syscall_fn next = __atomic_load_n(&cached_syscall, __ATOMIC_ACQUIRE);
    if (next == NULL) {
        if (resolving_syscall) {
            errno = ENOSYS;
            return -1;
        }
        resolving_syscall = 1;
        next = (next_syscall_fn)dlsym(RTLD_NEXT, "syscall");
        if (next != NULL)
            __atomic_store_n(&cached_syscall, next, __ATOMIC_RELEASE);
        resolving_syscall = 0;
    }
    if (next == NULL) {
        errno = ENOSYS;
        return -1;
    }
    return next(number, a1, a2, a3, a4, a5, a6);
}

int openat2(int dirfd, const char *pathname, void *how, size_t size)
{
    (void)dirfd;
    (void)pathname;
    (void)how;
    (void)size;
    errno = ENOSYS;
    return -1;
}
