#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import "HFLog.h"

static NSString *HFCrashLogPath(void) {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:@"hyperfloat-crash.log"];
}

static void HFHandleException(NSException *exception) {
    NSArray<NSString *> *stack = NSThread.callStackSymbols;
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"HyperFloat caught %@: %@\n", exception.name, exception.reason];
    for (NSString *frame in stack) {
        if (s.length > 8000) break;
        [s appendFormat:@"%@\n", frame];
    }
    NSLog(@"[HyperFloat] %@", s);
    [s writeToFile:HFCrashLogPath() atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    HFLogOverlay([s substringToIndex:MIN(s.length, 1200)]);
}

void HFInstallCrashHandler(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSSetUncaughtExceptionHandler(&HFHandleException);
    });
}
