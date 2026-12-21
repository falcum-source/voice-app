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

static char suspensionContext;

@interface ScreenPlayer () <AVPictureInPictureControllerDelegate>
@property(nonatomic, strong) AVPictureInPictureController *player;
@property(nonatomic, strong) ScreenPlayerView *video;
@property(nonatomic, strong) RTCVideoTrack *track;
@property(nonatomic) BOOL inPlayer;
@property(nonatomic) BOOL rendering;
@property(nonatomic, strong) FlutterMethodChannel *channel;
@end

@implementation ScreenPlayer

+ (void)startWithMessenger:(NSObject<FlutterBinaryMessenger> *)messenger {
  ScreenPlayer *owner = [ScreenPlayer new];
  FlutterMethodChannel *channel = [FlutterMethodChannel methodChannelWithName:@"destinova/screenPlayer"
                                                            binaryMessenger:messenger];
  owner.channel = channel;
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
  if (![track isKindOfClass:RTCVideoTrack.class]) {
    [self stopRendering];
    _track = nil;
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
  if (_rendering) [_track removeRenderer:_video];
  _track = (RTCVideoTrack *)track;
  if (_rendering) [_track addRenderer:_video];
}

// The system can suspend PiP without closing it. Flutter may also stop
// producing frames in the background, so layout can't tell us this.
- (void)updateRendering {
  BOOL visible = _inPlayer && !_player.pictureInPictureSuspended && _track != nil;
  if (_rendering == visible) return;
  _rendering = visible;
  if (visible) [_track addRenderer:_video];
  else [_track removeRenderer:_video];
  [_channel invokeMethod:@"active" arguments:@(visible)];
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
  if (context == &suspensionContext) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (object == self.player) [self updateRendering];
    });
    return;
  }
  [super observeValueForKeyPath:path ofObject:object change:change context:context];
}

- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)controller {
  if (controller != _player || _inPlayer || !_track) return;
  _inPlayer = YES;
  [controller addObserver:self forKeyPath:@"pictureInPictureSuspended" options:0 context:&suspensionContext];
  [self updateRendering];
}

- (void)stopRendering {
  if (!_inPlayer) return;
  _inPlayer = NO;
  [_player removeObserver:self forKeyPath:@"pictureInPictureSuspended" context:&suspensionContext];
  [self updateRendering];
}

- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)controller {
  if (controller == _player) [self stopRendering];
}

- (void)pictureInPictureController:(AVPictureInPictureController *)controller
    failedToStartPictureInPictureWithError:(NSError *)error {
  if (controller == _player) [self stopRendering];
}

@end
