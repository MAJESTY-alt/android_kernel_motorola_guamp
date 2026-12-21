#ifndef GUAMP_KSU_LINUX_4_19_COMPAT_H
#define GUAMP_KSU_LINUX_4_19_COMPAT_H

#include <linux/version.h>
#include <linux/string.h>

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 4, 0)
#ifndef SECCOMP_ARCH_NATIVE_NR
#include <asm/unistd.h>
#define SECCOMP_ARCH_NATIVE_NR __NR_syscalls
#endif

#ifndef static_assert
#define __GUAMP_STATIC_ASSERT_JOIN_INNER(a, b) a##b
#define __GUAMP_STATIC_ASSERT_JOIN(a, b) __GUAMP_STATIC_ASSERT_JOIN_INNER(a, b)
#define static_assert(condition, message) \
	typedef char __GUAMP_STATIC_ASSERT_JOIN(__guamp_static_assert_, __LINE__)[(condition) ? 1 : -1]
#endif

#ifndef strscpy_pad
#define strscpy_pad(dst, src, count)                         \
	({                                                    \
		size_t __guamp_count = (count);               \
		ssize_t __guamp_ret = strscpy((dst), (src), __guamp_count); \
		size_t __guamp_len = strnlen((dst), __guamp_count); \
		if (__guamp_len < __guamp_count)              \
			memset((dst) + __guamp_len, 0, __guamp_count - __guamp_len); \
		__guamp_ret;                                   \
	})
#endif

#ifndef fallthrough
#define fallthrough do { } while (0)
#endif

#define copy_from_kernel_nofault(dst, src, size) probe_kernel_read(dst, src, size)
#define copy_to_kernel_nofault(dst, src, size) probe_kernel_write(dst, src, size)
#define copy_from_user_nofault(dst, src, size) probe_user_read(dst, src, size)
#define copy_to_user_nofault(dst, src, size) probe_user_write(dst, src, size)

#ifndef strncpy_from_user_nofault
#define strncpy_from_user_nofault(dst, src, count)                       \
	({                                                                 \
		long __guamp_nofault_ret;                                  \
		pagefault_disable();                                       \
		__guamp_nofault_ret = strncpy_from_user(dst, src, count);  \
		pagefault_enable();                                        \
		__guamp_nofault_ret;                                       \
	})
#endif
#endif

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 10, 0)
#ifndef TWA_RESUME
#define TWA_RESUME true
#endif
#endif

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 4, 0)
#define selinux_cred(cred) ((struct task_security_struct *)(cred)->security)
#define selinux_inode(inode) ((struct inode_security_struct *)(inode)->i_security)
#endif

#endif
