#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stddef.h>
#include <string.h>
#include <sys/types.h>

#define MANGO_PREFIX "/data/data/com.termux/files/usr"
#define SELF_ROOT "/proc/self/root"
#define SELF_ROOT_LEN (sizeof(SELF_ROOT) - 1)
#define PATH_BUF_SIZE 4096

typedef int (*open64_fn)(const char *, int, ...);
typedef int (*openat64_fn)(int, const char *, int, ...);
typedef int (*open64_2_fn)(const char *, int);
typedef int (*openat64_2_fn)(int, const char *, int);

static open64_fn cached_open64;
static openat64_fn cached_openat64;
static open64_2_fn cached_open64_2;
static openat64_2_fn cached_openat64_2;
static _Thread_local int resolving_next;

static const char *map_root_path(const char *pathname, char *buf, size_t bufsize)
{
    if (pathname == NULL)
        return pathname;
    if (strncmp(pathname, SELF_ROOT, SELF_ROOT_LEN) != 0)
        return pathname;

    const char *rest = pathname + SELF_ROOT_LEN;
    size_t prefix_len = sizeof(MANGO_PREFIX) - 1;

    if (*rest == '\0') {
        if (prefix_len >= bufsize)
            return pathname;
        memcpy(buf, MANGO_PREFIX, prefix_len + 1);
        return buf;
    }
    if (*rest != '/')
        return pathname;

    size_t rest_len = strlen(rest);
    if (prefix_len + rest_len >= bufsize)
        return pathname;
    memcpy(buf, MANGO_PREFIX, prefix_len);
    memcpy(buf + prefix_len, rest, rest_len + 1);
    return buf;
}

static void *resolve_next(const char *name)
{
    if (resolving_next)
        return NULL;
    resolving_next = 1;
    void *sym = dlsym(RTLD_NEXT, name);
    resolving_next = 0;
    return sym;
}

static mode_t read_open_mode(int flags, va_list ap)
{
    if ((flags & O_CREAT)
#ifdef O_TMPFILE
        || (flags & O_TMPFILE) == O_TMPFILE
#endif
    )
        return (mode_t)va_arg(ap, unsigned int);
    return 0;
}

int open64(const char *pathname, int flags, ...)
{
    char buf[PATH_BUF_SIZE];
    const char *path = map_root_path(pathname, buf, sizeof(buf));

    va_list ap;
    va_start(ap, flags);
    mode_t mode = read_open_mode(flags, ap);
    va_end(ap);

    open64_fn next = __atomic_load_n(&cached_open64, __ATOMIC_ACQUIRE);
    if (next == NULL) {
        next = (open64_fn)resolve_next("open64");
        if (next == NULL) {
            errno = ENOSYS;
            return -1;
        }
        __atomic_store_n(&cached_open64, next, __ATOMIC_RELEASE);
    }
    return next(path, flags, mode);
}

int __open64_2(const char *pathname, int flags)
{
    char buf[PATH_BUF_SIZE];
    const char *path = map_root_path(pathname, buf, sizeof(buf));

    open64_2_fn next = __atomic_load_n(&cached_open64_2, __ATOMIC_ACQUIRE);
    if (next == NULL) {
        next = (open64_2_fn)resolve_next("__open64_2");
        if (next == NULL) {
            errno = ENOSYS;
            return -1;
        }
        __atomic_store_n(&cached_open64_2, next, __ATOMIC_RELEASE);
    }
    return next(path, flags);
}

int openat64(int dirfd, const char *pathname, int flags, ...)
{
    char buf[PATH_BUF_SIZE];
    const char *path = map_root_path(pathname, buf, sizeof(buf));

    va_list ap;
    va_start(ap, flags);
    mode_t mode = read_open_mode(flags, ap);
    va_end(ap);

    openat64_fn next = __atomic_load_n(&cached_openat64, __ATOMIC_ACQUIRE);
    if (next == NULL) {
        next = (openat64_fn)resolve_next("openat64");
        if (next == NULL) {
            errno = ENOSYS;
            return -1;
        }
        __atomic_store_n(&cached_openat64, next, __ATOMIC_RELEASE);
    }
    return next(dirfd, path, flags, mode);
}

int __openat64_2(int dirfd, const char *pathname, int flags)
{
    char buf[PATH_BUF_SIZE];
    const char *path = map_root_path(pathname, buf, sizeof(buf));

    openat64_2_fn next = __atomic_load_n(&cached_openat64_2, __ATOMIC_ACQUIRE);
    if (next == NULL) {
        next = (openat64_2_fn)resolve_next("__openat64_2");
        if (next == NULL) {
            errno = ENOSYS;
            return -1;
        }
        __atomic_store_n(&cached_openat64_2, next, __ATOMIC_RELEASE);
    }
    return next(dirfd, path, flags);
}
