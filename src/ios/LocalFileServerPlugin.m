//
//  LocalFileServerPlugin.m
//  Serve local files via HTTP for WKWebView video playback
//
//  Solves iOS OOM crash: instead of loading 500MB video into RAM via
//  FileReader+Blob+URL.createObjectURL, serve it via local HTTP.
//  AVPlayer (behind <video> tag) uses range requests — reads file in chunks, ~0 MB RAM.
//

#import "LocalFileServerPlugin.h"

@implementation LocalFileServerPlugin

- (void)pluginInitialize {
    [super pluginInitialize];
    NSLog(@"[LocalFileServer] Plugin initialized");
}

#pragma mark - Serve local file via HTTP

- (void)serve:(CDVInvokedUrlCommand *)command {
    NSString *filePath = [command.arguments objectAtIndex:0];

    // Validate input
    if (!filePath || filePath.length == 0) {
        CDVPluginResult *res = [CDVPluginResult resultWithStatus:CDVCommandStatus_ERROR
                                                messageAsString:@"No file path provided"];
        [self.commandDelegate sendPluginResult:res callbackId:command.callbackId];
        return;
    }

    // Strip file:// prefix
    if ([filePath hasPrefix:@"file://"]) {
        filePath = [[NSURL URLWithString:filePath] path];
    }

    // Check file exists
    if (![[NSFileManager defaultManager] fileExistsAtPath:filePath]) {
        CDVPluginResult *res = [CDVPluginResult resultWithStatus:CDVCommandStatus_ERROR
                                                messageAsString:@"File not found"];
        [self.commandDelegate sendPluginResult:res callbackId:command.callbackId];
        return;
    }

    // Stop previous server if running
    if (self.fileServer && self.fileServer.isRunning) {
        [self.fileServer stop];
        [self.fileServer removeAllHandlers];
    }

    // Create server
    if (!self.fileServer) {
        self.fileServer = [[GCDWebServer alloc] init];
    }

    // Serve the directory containing the file, with range request support
    NSString *directory = [filePath stringByDeletingLastPathComponent];
    NSString *filename  = [filePath lastPathComponent];

    [self.fileServer addGETHandlerForBasePath:@"/"
                               directoryPath:directory
                               indexFilename:nil
                                    cacheAge:0
                          allowRangeRequests:YES];

    // Port 0 = OS picks a free port
    NSError *error = nil;
    BOOL started = [self.fileServer startWithOptions:@{
        GCDWebServerOption_Port: @(0),
        GCDWebServerOption_BindToLocalhost: @(YES),
        GCDWebServerOption_AutomaticallySuspendInBackground: @(NO)
    } error:&error];

    if (started && self.fileServer.isRunning) {
        NSUInteger port = self.fileServer.port;
        NSString *encodedFilename = [filename stringByAddingPercentEncodingWithAllowedCharacters:
                                     [NSCharacterSet URLPathAllowedCharacterSet]];
        NSString *url = [NSString stringWithFormat:@"http://127.0.0.1:%lu/%@",
                         (unsigned long)port, encodedFilename];

        NSLog(@"[LocalFileServer] Serving %@ → %@", filename, url);

        CDVPluginResult *res = [CDVPluginResult resultWithStatus:CDVCommandStatus_OK
                                                messageAsString:url];
        [self.commandDelegate sendPluginResult:res callbackId:command.callbackId];
    } else {
        NSString *errMsg = error ? error.localizedDescription : @"Unknown error";
        NSLog(@"[LocalFileServer] Failed to start: %@", errMsg);

        CDVPluginResult *res = [CDVPluginResult resultWithStatus:CDVCommandStatus_ERROR
                                                messageAsString:errMsg];
        [self.commandDelegate sendPluginResult:res callbackId:command.callbackId];
    }
}

#pragma mark - Stop server

- (void)stop:(CDVInvokedUrlCommand *)command {
    if (self.fileServer && self.fileServer.isRunning) {
        [self.fileServer stop];
        [self.fileServer removeAllHandlers];
        NSLog(@"[LocalFileServer] Stopped");
    }

    CDVPluginResult *res = [CDVPluginResult resultWithStatus:CDVCommandStatus_OK];
    [self.commandDelegate sendPluginResult:res callbackId:command.callbackId];
}

- (void)onAppTerminate {
    if (self.fileServer && self.fileServer.isRunning) {
        [self.fileServer stop];
    }
}

#pragma mark - HLS Remux (for inline <video> playback)

- (void)startHlsRemux:(CDVInvokedUrlCommand *)command {
    NSString *urlString = [command.arguments objectAtIndex:0];
    NSLog(@"[LocalFileServer] startHlsRemux: %@", urlString);
    
    if (!urlString || urlString.length == 0) {
        CDVPluginResult *res = [CDVPluginResult resultWithStatus:CDVCommandStatus_ERROR
                                                messageAsString:@"No URL"];
        [self.commandDelegate sendPluginResult:res callbackId:command.callbackId];
        return;
    }
    
    // Cancel previous FFmpeg session
    if (self.ffmpegSession) {
        [FFmpegKit cancel:self.ffmpegSession.getSessionId];
        self.ffmpegSession = nil;
        NSLog(@"[LocalFileServer] Previous FFmpeg session cancelled");
    }
    
    // Stop previous server
    if (self.fileServer && self.fileServer.isRunning) {
        [self.fileServer stop];
        [self.fileServer removeAllHandlers];
    }
    if (!self.fileServer) {
        self.fileServer = [[GCDWebServer alloc] init];
    }
    
    // HLS output directory
    NSString *hlsDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"playback_hls"];
    [[NSFileManager defaultManager] removeItemAtPath:hlsDir error:nil];
    [[NSFileManager defaultManager] createDirectoryAtPath:hlsDir
                              withIntermediateDirectories:YES attributes:nil error:nil];
    
    NSString *m3u8Path = [hlsDir stringByAppendingPathComponent:@"stream.m3u8"];
    
    // 1) Serve m3u8 with correct content-type and no-cache
    [self.fileServer addHandlerForMethod:@"GET" path:@"/stream.m3u8"
                            requestClass:[GCDWebServerRequest class]
                       asyncProcessBlock:^(GCDWebServerRequest *request, GCDWebServerCompletionBlock completionBlock) {
        NSData *data = [NSData dataWithContentsOfFile:m3u8Path];
        if (!data) {
            completionBlock([GCDWebServerResponse responseWithStatusCode:404]);
            return;
        }
        GCDWebServerDataResponse *resp = [GCDWebServerDataResponse responseWithData:data
                                                                        contentType:@"application/vnd.apple.mpegurl"];
        [resp setValue:@"no-cache, no-store, must-revalidate" forAdditionalHeader:@"Cache-Control"];
        [resp setValue:@"no-cache" forAdditionalHeader:@"Pragma"];
        [resp setValue:@"0" forAdditionalHeader:@"Expires"];
        completionBlock(resp);
    }];
    
    // 2) Serve segments from directory with range support
    [self.fileServer addGETHandlerForBasePath:@"/"
                               directoryPath:hlsDir
                               indexFilename:nil
                                    cacheAge:0
                          allowRangeRequests:YES];
    
    [self.fileServer startWithOptions:@{
        GCDWebServerOption_Port: @(0),
        GCDWebServerOption_BindToLocalhost: @(YES),
        GCDWebServerOption_AutomaticallySuspendInBackground: @(NO)
    } error:nil];
    
    NSUInteger port = self.fileServer.port;
    NSString *hlsUrl = [NSString stringWithFormat:@"http://127.0.0.1:%lu/stream.m3u8", (unsigned long)port];
    NSLog(@"[LocalFileServer] HLS URL: %@", hlsUrl);
    
    // Build FFmpeg command: TS → fMP4 HLS segments (no re-encoding)
    NSString *ffmpegCmd = [NSString stringWithFormat:
        @"-fflags +genpts "
        @"-i \"%@\" "
        @"-map 0:v:0 -map 0:a:0? "
        @"-c copy "
        @"-bsf:a aac_adtstoasc "
        @"-f hls "
        @"-hls_time 2 "
        @"-hls_list_size 0 "
        @"-hls_segment_type fmp4 "
        @"-hls_fmp4_init_filename \"init.mp4\" "
        @"-hls_flags independent_segments "
        @"\"%@\"",
        urlString, m3u8Path];
    
    NSLog(@"[LocalFileServer] FFmpeg cmd: %@", ffmpegCmd);
    
    // Start FFmpeg remux with retry logic
    NSString *callbackId = command.callbackId;
    __block int retryCount = 0;
    int maxRetries = 3;
    
    __weak LocalFileServerPlugin *weakSelf = self;
    
    void (^__block startFFmpeg)(void) = ^{
        LocalFileServerPlugin *strongSelf = weakSelf;
        if (!strongSelf) return;
        
        retryCount++;
        NSLog(@"[LocalFileServer] FFmpeg attempt %d/%d", retryCount, maxRetries);
        
        // Clean previous segments
        NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:hlsDir error:nil];
        for (NSString *f in files) {
            [[NSFileManager defaultManager] removeItemAtPath:[hlsDir stringByAppendingPathComponent:f] error:nil];
        }
        
        strongSelf.ffmpegSession = [FFmpegKit executeAsync:ffmpegCmd withCompleteCallback:^(FFmpegSession *session) {
            NSLog(@"[LocalFileServer] FFmpeg finished, state: %ld, attempt: %d", (long)[session getState], retryCount);
        }];
        
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSLog(@"[LocalFileServer] Waiting for HLS files...");
            BOOL ready = NO;

            NSString *playlistPath = [hlsDir stringByAppendingPathComponent:@"stream.m3u8"];
            NSString *playlistTmpPath = [hlsDir stringByAppendingPathComponent:@"stream.m3u8.tmp"];
            NSString *initPath = [hlsDir stringByAppendingPathComponent:@"init.mp4"];

            for (int i = 0; i < 100; i++) {
                [NSThread sleepForTimeInterval:0.1];

                BOOL initExists = [[NSFileManager defaultManager] fileExistsAtPath:initPath];
                BOOL playlistExists = [[NSFileManager defaultManager] fileExistsAtPath:playlistPath];
                BOOL playlistTmpExists = [[NSFileManager defaultManager] fileExistsAtPath:playlistTmpPath];

                BOOL hasM4SSegment = NO;
                NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:hlsDir error:nil];
                NSArray *debugFiles = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:hlsDir error:nil];
                NSLog(@"[LocalFileServer] HLS dir files: %@", debugFiles);
                for (NSString *file in files) {
                    if ([file.pathExtension.lowercaseString isEqualToString:@"m4s"]) {
                        hasM4SSegment = YES;
                        break;
                    }
                }

                if (initExists && hasM4SSegment && (playlistExists || playlistTmpExists)) {
                    ready = YES;
                    NSLog(@"[LocalFileServer] HLS ready after %.1fs", i * 0.1);
                    NSLog(@"[LocalFileServer] Sending HLS URL to JS: %@", hlsUrl);
                    break;
                }
            }

            if (ready) {
                CDVPluginResult *res = [CDVPluginResult resultWithStatus:CDVCommandStatus_OK
                                                        messageAsString:hlsUrl];
                [strongSelf.commandDelegate sendPluginResult:res callbackId:callbackId];
            } else if (retryCount < maxRetries) {
                NSLog(@"[LocalFileServer] Attempt %d failed, retrying in 1s...", retryCount);
                if (strongSelf.ffmpegSession) {
                    [FFmpegKit cancel:strongSelf.ffmpegSession.getSessionId];
                }
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC),
                               dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    startFFmpeg();
                });
            } else {
                NSLog(@"[LocalFileServer] All %d attempts failed", maxRetries);
                CDVPluginResult *res = [CDVPluginResult resultWithStatus:CDVCommandStatus_ERROR
                                                        messageAsString:@"Failed to prepare HLS"];
                [strongSelf.commandDelegate sendPluginResult:res callbackId:callbackId];
            }
        });
    };
    
    startFFmpeg();
}

- (void)stopHlsRemux:(CDVInvokedUrlCommand *)command {
    NSLog(@"[LocalFileServer] stopHlsRemux");
    
    // Cancel FFmpeg
    if (self.ffmpegSession) {
        [FFmpegKit cancel:self.ffmpegSession.getSessionId];
        self.ffmpegSession = nil;
        NSLog(@"[LocalFileServer] FFmpeg cancelled");
    }
    
    // Stop server
    if (self.fileServer && self.fileServer.isRunning) {
        [self.fileServer stop];
        [self.fileServer removeAllHandlers];
        NSLog(@"[LocalFileServer] Server stopped");
    }
    
    // Cleanup temp files
    NSString *hlsDir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"playback_hls"];
    [[NSFileManager defaultManager] removeItemAtPath:hlsDir error:nil];
    
    CDVPluginResult *res = [CDVPluginResult resultWithStatus:CDVCommandStatus_OK];
    [self.commandDelegate sendPluginResult:res callbackId:command.callbackId];
}

@end
