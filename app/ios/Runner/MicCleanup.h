#import <Flutter/Flutter.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The iPhone app's own microphone clean-up, after the voice engine's (see MicCleanup.m). Turned on and off from Dart
/// on the `destinova/mic` channel (lib/audio_mode.dart).
@interface MicCleanup : NSObject

+ (void)startWithMessenger:(NSObject<FlutterBinaryMessenger> *)messenger NS_SWIFT_NAME(start(messenger:));

@end

NS_ASSUME_NONNULL_END
