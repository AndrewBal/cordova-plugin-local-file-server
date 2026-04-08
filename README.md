# cordova-plugin-local-file-server

Serve local files via HTTP with range request support on iOS.

## Problem

On iOS WKWebView, playing large video files (200-500 MB dashcam recordings) crashes the app:

```
FileReader.readAsArrayBuffer(500MB) → Blob → URL.createObjectURL → OOM CRASH
```

## Solution

Serve the file via local HTTP. AVPlayer (behind `<video>` tag) uses range requests — reads file in chunks, ~0 MB RAM.

```
FFmpeg remux → file in cacheDirectory → GCDWebServer → http://127.0.0.1:PORT/video.mp4 → <video>
```

## Installation

### 1. Add the plugin

```bash
cordova plugin add /path/to/cordova-plugin-local-file-server
```

### 2. Add GCDWebServer to Podfile

In `platforms/ios/Podfile`:

```ruby
pod 'GCDWebServer', '~> 3.5'
```

If you already have GCDWebServer (e.g. from cordova-plugin-rtsp-hls-player), no changes needed.

### 3. Install pods

```bash
cd platforms/ios
pod install
```

## Usage

```javascript
// Serve a local file
LocalFileServer.serve(
    cordova.file.cacheDirectory + 'video_123.mp4',
    function(httpUrl) {
        // httpUrl = "http://127.0.0.1:54321/video_123.mp4"
        document.getElementById('videoPlayer').src = httpUrl;
    },
    function(err) {
        console.error('Failed to serve:', err);
    }
);

// Stop server when done
LocalFileServer.stop();
```

## License

MIT
