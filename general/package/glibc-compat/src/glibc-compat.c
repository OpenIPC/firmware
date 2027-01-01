/*
 * glibc-compat.c -- ABI shim that lets vendor binaries linked against
 * libc.so.6 (glibc) run on a musl rootfs.
 *
 * Hi3520DV200's vendor MPP (libmpi.so etc.) is glibc-linked, but glibc
 * itself can't run on the SoC's 3.0.8 kernel (glibc 2.38 requires kernel
 * >= 3.2). The cv100 musl pattern handles uClibc-linked vendors via
 * libuclibc-compat.so + libc.so.0 symlink; we mirror that for glibc.
 *
 * Symbols re-implemented here are the glibc-only ones used by the V200
 * MPP set: __xstat (struct stat ABI bridge) and __isoc99_sscanf, and by the
 * SigmaStar infinity3 (MSC313E) SDK libs: glibc's internal string names,
 * pthread_cleanup_push's cancel registration, mallinfo and backtrace.
 *
 * musl exports its own __xstat/__fxstat/__lxstat, filling its legacy
 * 104-byte struct; the vendor's buffer is glibc's 88-byte one. Lookup goes
 * in load order and musl appends libc when it is first NEEDED, so these only
 * win when the executable links -lglibc-compat ahead of libc.
 */

#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <semaphore.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

/*
 * glibc ARM 32-bit `struct stat` (from glibc-2.11 sys/stat.h, _STAT_VER
 * = 3, ABI used by V200 MPP). musl's struct stat has a different layout.
 * Copy the fields the vendor binary is most likely to read; zero the
 * rest. Vendor MPP only uses stat() for device-node existence checks
 * and st_mode bits, so the precise byte offsets of timespecs etc. are
 * not exercised on this ABI.
 */
#ifdef __aarch64__
/* glibc's aarch64 struct stat is the kernel's generic one, as musl's */
int __xstat(int ver, const char *path, struct stat *buf)
{
	(void)ver;
	return stat(path, buf);
}

int __lxstat(int ver, const char *path, struct stat *buf)
{
	(void)ver;
	return lstat(path, buf);
}

int __fxstat(int ver, int fd, struct stat *buf)
{
	(void)ver;
	return fstat(fd, buf);
}
#else
/*
 * glibc on ARM 32-bit defines st_atime/st_mtime/st_ctime as macros expanding
 * to st_atim.tv_sec etc. Build the structure with raw timestamp fields named
 * differently and fill the layout out manually so the layout the vendor reads
 * comes out at the right byte offsets.
 */
struct glibc_stat {
	uint64_t st_dev;
	uint16_t __pad1;
	uint32_t glibc_st_ino;
	uint32_t glibc_st_mode;
	uint32_t glibc_st_nlink;
	uint32_t glibc_st_uid;
	uint32_t glibc_st_gid;
	uint64_t st_rdev;
	uint16_t __pad2;
	int32_t  glibc_st_size;
	int32_t  glibc_st_blksize;
	int32_t  glibc_st_blocks;
	int32_t  glibc_st_atime_sec;
	uint32_t glibc_st_atime_nsec;
	int32_t  glibc_st_mtime_sec;
	uint32_t glibc_st_mtime_nsec;
	int32_t  glibc_st_ctime_sec;
	uint32_t glibc_st_ctime_nsec;
	uint32_t __unused4;
	uint32_t __unused5;
};

static int fill_stat(struct glibc_stat *gst, const struct stat *mst)
{
	memset(gst, 0, sizeof(*gst));
	gst->st_dev               = mst->st_dev;
	gst->glibc_st_ino         = mst->st_ino;
	gst->glibc_st_mode        = mst->st_mode;
	gst->glibc_st_nlink       = mst->st_nlink;
	gst->glibc_st_uid         = mst->st_uid;
	gst->glibc_st_gid         = mst->st_gid;
	gst->st_rdev              = mst->st_rdev;
	gst->glibc_st_size        = (int32_t)mst->st_size;
	gst->glibc_st_blksize     = (int32_t)mst->st_blksize;
	gst->glibc_st_blocks      = (int32_t)mst->st_blocks;
	gst->glibc_st_atime_sec   = (int32_t)mst->st_atim.tv_sec;
	gst->glibc_st_atime_nsec  = (uint32_t)mst->st_atim.tv_nsec;
	gst->glibc_st_mtime_sec   = (int32_t)mst->st_mtim.tv_sec;
	gst->glibc_st_mtime_nsec  = (uint32_t)mst->st_mtim.tv_nsec;
	gst->glibc_st_ctime_sec   = (int32_t)mst->st_ctim.tv_sec;
	gst->glibc_st_ctime_nsec  = (uint32_t)mst->st_ctim.tv_nsec;
	return 0;
}

int __xstat(int ver, const char *path, struct glibc_stat *buf)
{
	(void)ver;
	struct stat mst;
	int r = stat(path, &mst);
	if (r == 0)
		fill_stat(buf, &mst);
	return r;
}

int __lxstat(int ver, const char *path, struct glibc_stat *buf)
{
	(void)ver;
	struct stat mst;
	int r = lstat(path, &mst);
	if (r == 0)
		fill_stat(buf, &mst);
	return r;
}

int __fxstat(int ver, int fd, struct glibc_stat *buf)
{
	(void)ver;
	struct stat mst;
	int r = fstat(fd, &mst);
	if (r == 0)
		fill_stat(buf, &mst);
	return r;
}

#endif

int __isoc99_sscanf(const char *str, const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	int r = vsscanf(str, fmt, ap);
	va_end(ap);
	return r;
}

/* glibc's internal names for the public string functions */
char *__strdup(const char *s)
{
	return strdup(s);
}

char *__strndup(const char *s, size_t n)
{
	return strndup(s, n);
}

char *__strsep_g(char **stringp, const char *delim)
{
	return strsep(stringp, delim);
}

/*
 * pthread_cleanup_push/pop as compiled against glibc (libCam*, libISP, which
 * pthread_cancel their threads when a pipeline is torn down). The macro
 * __sigsetjmp()s into the buffer and registers it; when the thread is
 * cancelled or calls pthread_exit, glibc longjmps back there, the vendor code
 * runs its handler and calls __pthread_unwind_next to carry on to the next.
 *
 * musl runs its own cleanup chain on the way out, so each registered buffer
 * gets an entry on it whose handler does that longjmp. The entry lives in the
 * buffer's pad, which glibc keeps for its own bookkeeping and the vendor code
 * never touches. __sigsetjmp is musl's (glibc's is not exported), so the
 * saved context is musl's and its longjmp resumes it. musl takes an entry off
 * the chain before calling it and pthread_exit starts again from the chain,
 * so __pthread_unwind_next re-entering pthread_exit runs the remaining
 * handlers, glibc's and musl's alike. A thread that left by pthread_exit(v)
 * inside a cleanup region is joined as PTHREAD_CANCELED rather than v.
 */
struct glibc_unwind_buf {
	unsigned long long jb[32];	/* glibc __jmp_buf: int[64] */
	int mask_was_saved;
	union {
		void *pad[4];
		struct __ptcb cb;
	} priv;
};

/*
 * GCC sizes the jmp_buf by musl's type, signal mask included (392 bytes);
 * musl's longjmp reads only the saved registers at its start, all of them
 * inside glibc's 256-byte __jmp_buf.
 */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wstringop-overflow"
static void unwind_to_vendor(void *arg)
{
	struct glibc_unwind_buf *buf = arg;

	longjmp(*(jmp_buf *)buf->jb, 1);
}
#pragma GCC diagnostic pop

void __pthread_register_cancel(struct glibc_unwind_buf *buf)
{
	_pthread_cleanup_push(&buf->priv.cb, unwind_to_vendor, buf);
}

void __pthread_unregister_cancel(struct glibc_unwind_buf *buf)
{
	_pthread_cleanup_pop(&buf->priv.cb, 0);
}

void __pthread_unwind_next(struct glibc_unwind_buf *buf)
{
	(void)buf;
	pthread_exit(PTHREAD_CANCELED);
}

/* infinity3 libmi's memory and crash reports: report nothing, never crash */
struct glibc_mallinfo {
	int arena, ordblks, smblks, hblks, hblkhd;
	int usmblks, fsmblks, uordblks, fordblks, keepcost;
};

struct glibc_mallinfo mallinfo(void)
{
	struct glibc_mallinfo mi = { 0 };

	return mi;
}

int backtrace(void **buffer, int size)
{
	(void)buffer;
	(void)size;
	return 0;
}

char **backtrace_symbols(void *const *buffer, int size)
{
	(void)buffer;
	return calloc(size > 0 ? size : 1, sizeof(char *));
}

/*
 * pthread_create() as glibc's callers know it: the new thread finds its own
 * handle where the caller asked for it. glibc stores the handle before the
 * thread starts, musl after, so a vendor thread that names itself through the
 * stored handle could pass NULL to pthread_setname_np() and crash. Here the
 * thread waits until musl has stored it; it must not store the handle itself,
 * which may be a local variable of a caller that has returned by then. A vendor
 * library gets this by rename-import.py; musl's own callers keep musl's.
 */
struct vendor_thread {
	void *(*start)(void *);
	void *arg;
	sem_t stored;
};

static void *vendor_thread_run(void *p)
{
	struct vendor_thread *t = p;
	void *(*const start)(void *) = t->start;
	void *const arg = t->arg;

	while (sem_wait(&t->stored) && errno == EINTR)
		;
	sem_destroy(&t->stored);
	free(t);
	return start(arg);
}

int glibc_thcreate(pthread_t *handle, const pthread_attr_t *attr,
		   void *(*start)(void *), void *arg)
{
	struct vendor_thread *t = malloc(sizeof(*t));
	int err;

	if (!t)
		return EAGAIN;
	t->start = start;
	t->arg = arg;
	sem_init(&t->stored, 0, 0);
	err = pthread_create(handle, attr, vendor_thread_run, t);
	if (err) {
		sem_destroy(&t->stored);
		free(t);
		return err;
	}
	sem_post(&t->stored);
	return 0;
}

/*
 * lseek with glibc's 32-bit off_t. No vendor library calls this by name:
 * rename-import.py points a blob's own lseek import here (infinity3's
 * libOMX_AVQE_A, which moves the playback DMA pointer with it), because an
 * lseek interposed for every caller could not tell a glibc call (offset in
 * r1, whence in r2) from a musl one (offset in r2:r3, whence on the stack).
 */
long lse32(int fd, long offset, int whence)
{
	off_t r = lseek(fd, offset, whence);

	if (r != (long)r) {
		errno = EOVERFLOW;
		return -1;
	}
	return r;
}

/*
 * mmap for the same libraries, renamed the same way (mmap -> mm32): their
 * offset is a 32-bit off_t in the sixth argument slot, which musl's mmap reads
 * as the low half of a 64-bit one from the next slot. The static mmap in
 * glibc-compat-static.c guesses between the two slots and maps the wrong
 * physical address when both look page-aligned (seen on infinity3: the
 * encoder's output buffers mapped at address 0, the boot ROM).
 */
void *mm32(void *addr, size_t len, int prot, int flags, int fd, long offset)
{
	return mmap(addr, len, prot, flags, fd, (off_t)(unsigned long)offset);
}

#ifdef __aarch64__
#include <signal.h>
#include <sys/socket.h>

long _IO_ftell(FILE *fp)
{
	return ftell(fp);
}

int __close(int fd)
{
	return close(fd);
}

int __connect(int fd, const struct sockaddr *addr, socklen_t len)
{
	return connect(fd, addr, len);
}

pid_t __getpid(void)
{
	return getpid();
}

void *__mempcpy(void *dst, const void *src, size_t n)
{
	return mempcpy(dst, src, n);
}

int __pthread_key_create(pthread_key_t *key, void (*destructor)(void *))
{
	return pthread_key_create(key, destructor);
}

int __pthread_mutex_lock(pthread_mutex_t *m)
{
	return pthread_mutex_lock(m);
}

int __pthread_mutex_unlock(pthread_mutex_t *m)
{
	return pthread_mutex_unlock(m);
}

int __sigaction(int sig, const struct sigaction *act, struct sigaction *old)
{
	return sigaction(sig, act, old);
}

int __socket(int domain, int type, int protocol)
{
	return socket(domain, type, protocol);
}

int __vfprintf_chk(FILE *fp, int flag, const char *fmt, va_list ap)
{
	(void)flag;
	return vfprintf(fp, fmt, ap);
}

#endif

#ifdef __LP64__
#undef mmap64
void *mmap64(void *addr, size_t len, int prot, int flags, int fd, off_t off)
{
	return mmap(addr, len, prot, flags, fd, off);
}
#endif
