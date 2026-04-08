#import <Cordova/CDV.h>
#import <GCDWebServer/GCDWebServer.h>
#import <GCDWebServer/GCDWebServerDataResponse.h>
#import <ffmpegkit/FFmpegKit.h>

@interface LocalFileServerPlugin : CDVPlugin

@property (nonatomic, strong) GCDWebServer *fileServer;
@property (nonatomic, strong) FFmpegSession *ffmpegSession;

- (void)serve:(CDVInvokedUrlCommand *)command;
- (void)stop:(CDVInvokedUrlCommand *)command;
- (void)startHlsRemux:(CDVInvokedUrlCommand *)command;
- (void)stopHlsRemux:(CDVInvokedUrlCommand *)command;

@end