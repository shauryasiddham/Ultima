#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Some Apple APIs (the audio engine, for one) report problems by throwing Objective-C exceptions, which Swift
/// can't catch and which end the app. This runs a block and turns such an exception into a message instead.
@interface ObjCSafety : NSObject
/// Runs `block`; returns nil if it finished, or the exception's reason if it threw.
+ (nullable NSString *)catching:(NS_NOESCAPE void (^)(void))block;
@end

NS_ASSUME_NONNULL_END
