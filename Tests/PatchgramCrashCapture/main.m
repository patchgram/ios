#import <Foundation/Foundation.h>
#import "PatchgramCrashNative.h"
#include <signal.h>
#include <pthread.h>
#include <unistd.h>
static void *background(void *unused) { for (;;) sleep(1); return NULL; }
__attribute__((noinline)) static void fault(void) { *(volatile int *)(uintptr_t)0x1234 = 42; }
static void *crashWorker(void *unused) { fault(); return NULL; }
int main(int argc, char **argv) {
    @autoreleasepool {
        if (!PGCrashInstall(argv[1])) return 2;
        pthread_t thread; pthread_create(&thread, NULL, background, NULL);
        if (strcmp(argv[2], "clean") == 0) return 0;
        if (strcmp(argv[2], "exception") == 0) @throw [NSException exceptionWithName:@"CrashValidation" reason:@"deliberate exception" userInfo:nil];
        if (strcmp(argv[2], "segv") == 0) fault();
        if (strcmp(argv[2], "background") == 0) { pthread_create(&thread, NULL, crashWorker, NULL); pthread_join(thread,NULL); }
        raise(strcmp(argv[2], "trap") == 0 ? SIGTRAP : SIGABRT);
    }
}
