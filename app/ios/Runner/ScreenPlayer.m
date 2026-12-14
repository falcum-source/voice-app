#import "ScreenPlayer.h"
#import <AVKit/AVKit.h>
#import <flutter_webrtc/FlutterRTCVideoPlatformView.h>
#import <flutter_webrtc/FlutterWebRTCPlugin.h>

// The plugin's native view already renders WebRTC frames into an AVSampleBufferDisplayLayer,
// including software-decoded frames. It implements both RTCVideoRenderer methods.
@interface ScreenPlayerView : FlutterRTCVideoPlatformView <RTCVideoRenderer>
@end
@implementation ScreenPlayerView
@end

@interface ScreenPlayer () <AVPictureInPictureControllerDelegate>
@property(nonatomic, strong) AVPictureInPictureController *player;
@property(nonatomic, strong) ScreenPlayerView *video;
@property(nonatomic, strong) RTCVideoTrack *track;
@property(nonatomic) BOOL rendering;
@end

@implementation ScreenPlayer

+ (void)startWithMessenger:(NSObject<FlutterBinaryMessenger> *)messenger {
  ScreenPlayer *owner = [ScreenPlayer new];
  FlutterMethodChannel *channel = [FlutterMethodChannel methodChannelWithName:@"destinova/screenPlayer"
                                                            binaryMessenger:messenger];
  [channel setMethodCallHandler:^(FlutterMethodCall *call, FlutterResult result) {
    if (![call.method isEqualToString:@"watch"]) {
      result(FlutterMethodNotImplemented);
      return;
    }
    [owner watch:[call.arguments isKindOfClass:NSString.class] ? call.arguments : nil];
    result(nil);
  }];
}

- (void)watch:(NSString *)trackId {
  if (![AVPictureInPictureController isPictureInPictureSupported]) return;
  RTCMediaStreamTrack *track = trackId ? [FlutterWebRTCPlugin.sharedSingleton remoteTrackForId:trackId] : nil;
  if (_rendering) [_track removeRenderer:_video];
  _track = nil;
  if (![track isKindOfClass:RTCVideoTrack.class]) {
    _rendering = NO;
    _player.delegate = nil;
    _player.canStartPictureInPictureAutomaticallyFromInline = NO;
    [_player stopPictureInPicture];
    _player.contentSource = nil;
    _player = nil;
    [_video removeFromSuperview];
    _video = nil;
    return;
  }

  if (!_player) {
    UIView *source = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
      if (![scene isKindOfClass:UIWindowScene.class]) continue;
      for (UIWindow *window in ((UIWindowScene *)scene).windows) {
        if ([window.rootViewController isKindOfClass:FlutterViewController.class]) {
          source = window.rootViewController.view;
          break;
        }
      }
      if (source) break;
    }
    if (!source) return;
    AVPictureInPictureVideoCallViewController *call = [AVPictureInPictureVideoCallViewController new];
    call.preferredContentSize = CGSizeMake(640, 360);
    call.view.backgroundColor = UIColor.blackColor;
    _video = [[ScreenPlayerView alloc] initWithFrame:call.view.bounds];
    _video.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    for (CALayer *layer in _video.layer.sublayers) {
      if ([layer isKindOfClass:AVSampleBufferDisplayLayer.class]) {
        ((AVSampleBufferDisplayLayer *)layer).videoGravity = AVLayerVideoGravityResizeAspect;
      }
    }
    [call.view addSubview:_video];
    AVPictureInPictureControllerContentSource *content = [[AVPictureInPictureControllerContentSource alloc]
        initWithActiveVideoCallSourceView:source contentViewController:call];
    _player = [[AVPictureInPictureController alloc] initWithContentSource:content];
    _player.delegate = self;
    _player.canStartPictureInPictureAutomaticallyFromInline = YES;
  }
  _track = (RTCVideoTrack *)track;
  if (_rendering) [_track addRenderer:_video];
}

// Only render a second copy while the system player is visible.
- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)controller {
  _rendering = YES;
  [_track addRenderer:_video];
}

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)controller {
  if (_rendering) [_track removeRenderer:_video];
  _rendering = NO;
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller
    failedToStartPictureInPictureWithError:(NSError *)error {
  if (_rendering) [_track removeRenderer:_video];
  _rendering = NO;
}

@end
