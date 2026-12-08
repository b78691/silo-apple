// Demo-mode entry point for screenshots (Debug builds, `-LiveTVDemo`).
//
// Lives in the Live TV folder so no upstream file needs a hook: when the app
// starts with `-LiveTVDemo`, the first key window gets the Live TV demo
// screen (`LiveTVDemoLauncher`, Swift) as its root. Without the argument this
// does nothing.

#import <TargetConditionals.h>

#if TARGET_OS_TV
#import <UIKit/UIKit.h>

@interface LiveTVDemoLoader : NSObject
@end

@implementation LiveTVDemoLoader

+ (void)load {
    if (![[[NSProcessInfo processInfo] arguments] containsObject:@"-LiveTVDemo"]) {
        return;
    }
    __block id observer = nil;
    observer = [[NSNotificationCenter defaultCenter]
        addObserverForName:UIWindowDidBecomeKeyNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        Class launcher = NSClassFromString(@"LiveTVDemoLauncher");
        SEL install = NSSelectorFromString(@"installIn:");
        UIWindow *window = note.object;
        if (launcher != nil && [launcher respondsToSelector:install] && window != nil) {
            [[NSNotificationCenter defaultCenter] removeObserver:observer];
            ((void (*)(id, SEL, UIWindow *))[launcher methodForSelector:install])(launcher, install, window);
        }
    }];
}

@end
#endif
