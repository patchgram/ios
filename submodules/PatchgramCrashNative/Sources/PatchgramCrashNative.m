#import "PatchgramCrashNative.h"
#import <Foundation/Foundation.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>
#include <sys/utsname.h>
#include <sys/ucontext.h>
#include <time.h>
#include <unistd.h>
#if __has_include(<ptrauth.h>)
#include <ptrauth.h>
#endif

// Derived from the PatchgramCrashCapture removed in d60ef95779. No Swift runtime,
// Foundation, symbol lookup or heap allocation is used by the fatal signal handler.
// Mach thread enumeration/state reads are best effort, not POSIX async-signal-safe.
// Other threads remain running: suspending one holding a kernel/runtime lock can
// deadlock a crash recorder. Their snapshots are explicitly marked non-atomic.
#define BZ_MAX_IMAGES 2048
#define BZ_MAX_FRAMES 128
#define BZ_MAX_THREADS 512
static int bzFD = -1;
static thread_t bzMainThread;
static atomic_flag bzHandling = ATOMIC_FLAG_INIT;
static unsigned char bzAlternateStack[128 * 1024] __attribute__((aligned(16)));
static NSUncaughtExceptionHandler *bzPreviousExceptionHandler;
static const int bzSignals[] = { SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP, SIGSYS };
typedef struct {
    uintptr_t header, start, end;
    intptr_t slide;
    uint8_t uuid[16];
    char path[1024];
    _Atomic(bool) active;
} PGImage;
static PGImage bzImages[BZ_MAX_IMAGES];
static _Atomic(unsigned) bzImageCount;
static _Atomic(unsigned) bzImageOverflow;

static void bzWrite(const char *bytes, size_t size) {
    while (size) {
        ssize_t n = write(bzFD, bytes, size);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        bytes += n; size -= (size_t)n;
    }
}
#define BZ_TEXT(s) bzWrite(s, sizeof(s) - 1)
static void bzNumber(uint64_t value, unsigned radix) {
    char buffer[32]; unsigned i = sizeof(buffer);
    do { unsigned digit = value % radix; buffer[--i] = "0123456789abcdef"[digit]; value /= radix; } while (value);
    bzWrite(buffer + i, sizeof(buffer) - i);
}
static void bzHex(uint64_t n) { BZ_TEXT("0x"); bzNumber(n, 16); }
static void bzField(const char *name, size_t size, uint64_t n) { bzWrite(name, size); BZ_TEXT("="); bzHex(n); BZ_TEXT("\n"); }
#define BZ_FIELD(name, value) bzField(name, sizeof(name)-1, (uint64_t)(value))
static uintptr_t bzCodeAddress(uintptr_t value) {
#if __has_feature(ptrauth_calls)
    return (uintptr_t)ptrauth_strip((void *)value, ptrauth_key_return_address);
#else
    return value;
#endif
}
static uintptr_t bzDataAddress(uintptr_t value) {
#if __has_feature(ptrauth_calls)
    return (uintptr_t)ptrauth_strip((void *)value, ptrauth_key_process_independent_data);
#else
    return value;
#endif
}

// dyld invokes these while healthy, including for images loaded after installation.
// Publish immutable records only after initialization; never reuse a removed slot.
static void bzImageAdded(const struct mach_header *header, intptr_t slide) {
    if (header->magic != MH_MAGIC_64) return;
    unsigned index = atomic_load_explicit(&bzImageCount, memory_order_relaxed);
    if (index >= BZ_MAX_IMAGES) { atomic_fetch_add(&bzImageOverflow, 1); return; }
    PGImage *image = &bzImages[index];
    image->header = (uintptr_t)header; image->slide = slide;
    const struct mach_header_64 *h = (const void *)header;
    const uint8_t *cursor = (const uint8_t *)(h + 1);
    const uint8_t *end = cursor + h->sizeofcmds;
    for (uint32_t i = 0; i < h->ncmds && cursor + sizeof(struct load_command) <= end; i++) {
        const struct load_command *lc = (const void *)cursor;
        if (lc->cmdsize < sizeof(*lc) || lc->cmdsize > (size_t)(end - cursor)) break;
        if (lc->cmd == LC_UUID && lc->cmdsize >= sizeof(struct uuid_command)) memcpy(image->uuid, ((const struct uuid_command *)lc)->uuid, 16);
        if (lc->cmd == LC_SEGMENT_64 && lc->cmdsize >= sizeof(struct segment_command_64)) {
            const struct segment_command_64 *seg = (const void *)lc;
            if (seg->initprot & VM_PROT_EXECUTE) {
                image->start = seg->vmaddr + slide; image->end = image->start + seg->vmsize;
            }
        }
        cursor += lc->cmdsize;
    }
    for (uint32_t i = 0, count = _dyld_image_count(); i < count; i++) {
        if (_dyld_get_image_header(i) == header) {
            const char *path = _dyld_get_image_name(i);
            if (path) strlcpy(image->path, path, sizeof(image->path));
            break;
        }
    }
    atomic_store_explicit(&image->active, true, memory_order_relaxed);
    atomic_store_explicit(&bzImageCount, index + 1, memory_order_release);
}
static void bzImageRemoved(const struct mach_header *header, intptr_t slide) {
    unsigned count = atomic_load_explicit(&bzImageCount, memory_order_acquire);
    for (unsigned i = 0; i < count; i++) if (bzImages[i].header == (uintptr_t)header) atomic_store(&bzImages[i].active, false);
}
static void bzFrame(uintptr_t raw) {
    uintptr_t address = bzCodeAddress(raw);
    BZ_TEXT("frame address="); bzHex(address); BZ_TEXT(" raw="); bzHex(raw);
    unsigned count = atomic_load_explicit(&bzImageCount, memory_order_acquire);
    for (unsigned i = 0; i < count; i++) {
        const PGImage *image = &bzImages[i];
        if (atomic_load(&image->active) && address >= image->start && address < image->end) {
            BZ_TEXT(" image="); bzNumber(i, 10);
            BZ_TEXT(" image_offset="); bzHex(address - image->header);
            BZ_TEXT(" unslid="); bzHex(address - image->slide); break;
        }
    }
    BZ_TEXT("\n");
}
static void bzWalk(uintptr_t fp, uintptr_t sp) {
    // Read through the kernel, never dereference an untrusted stack pointer.
    // Frame-pointer unwinding can be incomplete for optimized/frameless code.
    for (unsigned i = 0; i < BZ_MAX_FRAMES; i++) {
        fp = bzDataAddress(fp);
        if (!fp) { BZ_TEXT("unwind_end=null_frame\n"); return; }
        if ((fp & (sizeof(uintptr_t)-1)) || fp < sp || fp - sp > 16 * 1024 * 1024) { BZ_TEXT("unwind_end=invalid_frame\n"); return; }
        uintptr_t record[2]; vm_size_t size = 0;
        kern_return_t result = vm_read_overwrite(mach_task_self(), fp, sizeof(record), (vm_address_t)record, &size);
        if (result != KERN_SUCCESS || size != sizeof(record)) { BZ_TEXT("unwind_end=unreadable_frame\n"); return; }
        if (!record[1]) { BZ_TEXT("unwind_end=null_return\n"); return; }
        bzFrame(record[1]);
        uintptr_t next = bzDataAddress(record[0]);
        if (next <= fp) { BZ_TEXT("unwind_end=nonincreasing_frame\n"); return; }
        fp = next;
    }
    BZ_TEXT("unwind_end=frame_limit\n");
}
#if defined(__arm64__)
static void bzState(const arm_thread_state64_t *state) {
    for (unsigned i = 0; i < 29; i++) { BZ_TEXT("x"); bzNumber(i, 10); BZ_TEXT("="); bzHex(state->__x[i]); BZ_TEXT("\n"); }
    uintptr_t pc = arm_thread_state64_get_pc(*state), lr = arm_thread_state64_get_lr(*state);
    uintptr_t fp = arm_thread_state64_get_fp(*state), sp = arm_thread_state64_get_sp(*state);
    BZ_FIELD("pc", pc); BZ_FIELD("lr", lr); BZ_FIELD("fp", fp); BZ_FIELD("sp", sp); BZ_FIELD("cpsr", state->__cpsr);
    bzFrame(pc); bzFrame(lr); bzWalk(fp, sp);
}
#elif defined(__x86_64__)
static void bzState(const x86_thread_state64_t *s) {
    BZ_FIELD("rax", s->__rax); BZ_FIELD("rbx", s->__rbx); BZ_FIELD("rcx", s->__rcx); BZ_FIELD("rdx", s->__rdx);
    BZ_FIELD("rdi", s->__rdi); BZ_FIELD("rsi", s->__rsi); BZ_FIELD("r8", s->__r8); BZ_FIELD("r9", s->__r9);
    BZ_FIELD("r10", s->__r10); BZ_FIELD("r11", s->__r11); BZ_FIELD("r12", s->__r12); BZ_FIELD("r13", s->__r13);
    BZ_FIELD("r14", s->__r14); BZ_FIELD("r15", s->__r15); BZ_FIELD("rip", s->__rip); BZ_FIELD("rsp", s->__rsp);
    BZ_FIELD("rbp", s->__rbp); BZ_FIELD("rflags", s->__rflags); bzFrame(s->__rip); bzWalk(s->__rbp, s->__rsp);
}
#endif
static void bzThreadInfo(thread_t thread) {
    BZ_FIELD("is_main_thread", thread == bzMainThread);
    thread_identifier_info_data_t identity; mach_msg_type_number_t count = THREAD_IDENTIFIER_INFO_COUNT;
    if (thread_info(thread, THREAD_IDENTIFIER_INFO, (thread_info_t)&identity, &count) == KERN_SUCCESS) {
        BZ_FIELD("thread_id", identity.thread_id); BZ_FIELD("dispatch_queue_address", identity.dispatch_qaddr);
    }
    thread_basic_info_data_t basic; count = THREAD_BASIC_INFO_COUNT;
    if (thread_info(thread, THREAD_BASIC_INFO, (thread_info_t)&basic, &count) == KERN_SUCCESS) {
        BZ_FIELD("run_state", basic.run_state); BZ_FIELD("suspend_count", basic.suspend_count);
        BZ_FIELD("cpu_usage", basic.cpu_usage); BZ_FIELD("user_seconds", basic.user_time.seconds);
        BZ_FIELD("system_seconds", basic.system_time.seconds);
    }
}
static void bzTaskInfo(void) {
    task_vm_info_data_t info; mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t result = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    BZ_FIELD("task_vm_info_result", result);
    if (result == KERN_SUCCESS) {
        BZ_FIELD("virtual_size_bytes", info.virtual_size); BZ_FIELD("resident_size_bytes", info.resident_size);
        BZ_FIELD("resident_peak_bytes", info.resident_size_peak); BZ_FIELD("physical_footprint_bytes", info.phys_footprint);
        BZ_FIELD("compressed_bytes", info.compressed); BZ_FIELD("compressed_peak_bytes", info.compressed_peak);
    }
}
static void bzThreads(void *context) {
    thread_t current = mach_thread_self();
    BZ_TEXT("---- crashed thread ----\n"); BZ_FIELD("mach_thread", current); bzThreadInfo(current);
    ucontext_t *uc = context;
    if (uc && uc->uc_mcontext) {
#if defined(__arm64__) || defined(__x86_64__)
        bzState(&uc->uc_mcontext->__ss);
#endif
#if defined(__arm64__)
        BZ_FIELD("fault_address_register", uc->uc_mcontext->__es.__far);
        BZ_FIELD("exception_syndrome", uc->uc_mcontext->__es.__esr);
        BZ_FIELD("exception_number", uc->uc_mcontext->__es.__exception);
        BZ_FIELD("fpsr", uc->uc_mcontext->__ns.__fpsr); BZ_FIELD("fpcr", uc->uc_mcontext->__ns.__fpcr);
        for (unsigned i = 0; i < 32; i++) {
            uint64_t words[2]; memcpy(words, &uc->uc_mcontext->__ns.__v[i], sizeof(words));
            BZ_TEXT("v"); bzNumber(i, 10); BZ_TEXT(" high="); bzHex(words[1]); BZ_TEXT(" low="); bzHex(words[0]); BZ_TEXT("\n");
        }
#endif
    }
    thread_act_array_t threads = NULL; mach_msg_type_number_t count = 0;
    kern_return_t result = task_threads(mach_task_self(), &threads, &count);
    BZ_FIELD("task_threads_result", result);
    if (result == KERN_SUCCESS) {
        BZ_FIELD("thread_count", count);
        for (unsigned i = 0; i < count; i++) {
            if (threads[i] != current && i < BZ_MAX_THREADS) {
                BZ_TEXT("---- thread snapshot (non-atomic) ----\n"); BZ_FIELD("mach_thread", threads[i]);
                bzThreadInfo(threads[i]); mach_msg_type_number_t n;
#if defined(__arm64__)
                arm_thread_state64_t state; n = ARM_THREAD_STATE64_COUNT;
                result = thread_get_state(threads[i], ARM_THREAD_STATE64, (thread_state_t)&state, &n);
#elif defined(__x86_64__)
                x86_thread_state64_t state; n = x86_THREAD_STATE64_COUNT;
                result = thread_get_state(threads[i], x86_THREAD_STATE64, (thread_state_t)&state, &n);
#endif
                BZ_FIELD("thread_state_result", result);
#if defined(__arm64__) || defined(__x86_64__)
                if (result == KERN_SUCCESS) bzState(&state);
#endif
            }
            mach_port_deallocate(mach_task_self(), threads[i]);
        }
        if (count > BZ_MAX_THREADS) BZ_TEXT("threads_truncated=true\n");
        vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(thread_t));
    }
    mach_port_deallocate(mach_task_self(), current);
}
static void bzImagesWrite(void) {
    BZ_TEXT("---- binary images ----\n");
    unsigned count = atomic_load_explicit(&bzImageCount, memory_order_acquire);
    for (unsigned i = 0; i < count; i++) {
        const PGImage *image = &bzImages[i];
        if (!atomic_load(&image->active)) continue;
        BZ_TEXT("image="); bzNumber(i, 10); BZ_TEXT(" load="); bzHex(image->header);
        BZ_TEXT(" text_start="); bzHex(image->start); BZ_TEXT(" text_end="); bzHex(image->end);
        BZ_TEXT(" slide="); bzHex(image->slide); BZ_TEXT(" uuid=");
        for (unsigned j = 0; j < 16; j++) { char hex[2] = { "0123456789abcdef"[image->uuid[j] >> 4], "0123456789abcdef"[image->uuid[j] & 15] }; bzWrite(hex, 2); }
        BZ_TEXT(" path="); size_t length = 0; while (length < sizeof(image->path) && image->path[length]) length++;
        bzWrite(image->path, length); BZ_TEXT("\n");
    }
    BZ_FIELD("image_overflow", atomic_load(&bzImageOverflow));
}
static void bzSignal(int number, siginfo_t *info, void *context) {
    if (!atomic_flag_test_and_set_explicit(&bzHandling, memory_order_relaxed)) {
        BZ_TEXT("\n---- fatal signal ----\nsignal "); bzNumber(number, 10); BZ_TEXT("\n");
        struct timespec now; if (clock_gettime(CLOCK_REALTIME, &now) == 0) { BZ_FIELD("timestamp_seconds", now.tv_sec); BZ_FIELD("timestamp_nanoseconds", now.tv_nsec); }
        if (info) { BZ_FIELD("signal_code", info->si_code); BZ_FIELD("signal_errno", info->si_errno); BZ_FIELD("fault_address", (uintptr_t)info->si_addr); }
        bzTaskInfo(); bzThreads(context); bzImagesWrite(); BZ_TEXT("---- report complete ----\n");
    }
    // Restore default disposition and re-deliver on this thread, allowing the OS report.
    struct sigaction action = {0}; action.sa_handler = SIG_DFL; sigemptyset(&action.sa_mask); sigaction(number, &action, NULL);
    raise(number);
}
static void bzException(NSException *exception) {
    // Best effort before abort, outside the signal handler. No userInfo or application logs.
    @try {
        NSString *text = [NSString stringWithFormat:@"\nexception %@\nreason %@\n---- exception call stack ----\n%@\n", exception.name, exception.reason ?: @"", [exception.callStackSymbols componentsJoinedByString:@"\n"]];
        NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding]; bzWrite(data.bytes, data.length);
        for (NSNumber *address in exception.callStackReturnAddresses) bzFrame(address.unsignedLongLongValue);
    } @catch (__unused NSException *failure) { BZ_TEXT("exception_details_unavailable=true\n"); }
    if (bzPreviousExceptionHandler && bzPreviousExceptionHandler != bzException) bzPreviousExceptionHandler(exception);
}
bool PGCrashInstall(const char *path) {
    if (bzFD >= 0) return true;
    bzFD = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (bzFD < 0) return false;
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"unknown";
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"unknown";
    struct utsname system; memset(&system, 0, sizeof(system)); uname(&system);
    NSString *header = [NSString stringWithFormat:@"Patchgram local crash report v2\napp_version=%@\nbuild=%@\nos=%@\nkernel=%s %s\nmachine=%s\npid=%d\nstarted=%f\nunwind=bounded frame-pointer walk; optimized frames may be unavailable\n", version, build, NSProcessInfo.processInfo.operatingSystemVersionString, system.sysname, system.release, system.machine, getpid(), NSDate.date.timeIntervalSince1970];
    NSData *data = [header dataUsingEncoding:NSUTF8StringEncoding]; bzWrite(data.bytes, data.length);
    if (pthread_main_np()) bzMainThread = mach_thread_self();
    _dyld_register_func_for_add_image(bzImageAdded); _dyld_register_func_for_remove_image(bzImageRemoved);
    stack_t stack = { .ss_sp = bzAlternateStack, .ss_size = sizeof(bzAlternateStack), .ss_flags = 0 };
    int stackResult = sigaltstack(&stack, NULL);
    BZ_FIELD("install_thread_altstack_result", stackResult);
    // Alternate stacks are per thread. This protects the installing (main) thread;
    // a stack overflow on another thread may remain uncapturable.
    struct sigaction action = {0}; action.sa_sigaction = bzSignal; action.sa_flags = SA_SIGINFO | SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    for (unsigned i = 0; i < sizeof(bzSignals)/sizeof(bzSignals[0]); i++) {
        if (sigaction(bzSignals[i], &action, NULL) != 0) { BZ_TEXT("signal_install_failed="); bzNumber(bzSignals[i], 10); BZ_TEXT("\n"); }
    }
    bzPreviousExceptionHandler = NSGetUncaughtExceptionHandler(); NSSetUncaughtExceptionHandler(bzException);
    return true;
}
