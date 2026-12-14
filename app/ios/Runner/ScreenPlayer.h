#import <Flutter/Flutter.h>

@interface ScreenPlayer : NSObject
+ (void)startWithMessenger:(NSObject<FlutterBinaryMessenger> * _Nonnull)messenger
    NS_SWIFT_NAME(start(messenger:));
@end
