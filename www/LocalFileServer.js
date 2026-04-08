/**
 * LocalFileServer
 * 
 * Serves local files via HTTP with range request support.
 * Solves iOS WKWebView OOM crash when playing large videos.
 *
 * Usage:
 *   LocalFileServer.serve(filePath, function(httpUrl) {
 *       videoElement.src = httpUrl; // http://127.0.0.1:PORT/video.mp4
 *   }, function(err) {
 *       console.error(err);
 *   });
 *
 *   LocalFileServer.stop();
 */

var exec = require('cordova/exec');

var LocalFileServer = {

    /**
     * Start serving a local file via HTTP.
     * Returns URL like http://127.0.0.1:PORT/filename.mp4
     * AVPlayer uses range requests — file is streamed from disk, not loaded into RAM.
     *
     * @param {string} filePath - file:// URL or absolute path to local file
     * @param {Function} success - receives HTTP URL string
     * @param {Function} error - receives error message string
     */
    serve: function(filePath, success, error) {
        exec(success, error, 'LocalFileServer', 'serve', [filePath]);
    },

    /**
     * Stop the file server and free the port.
     *
     * @param {Function} [success]
     * @param {Function} [error]
     */
    stop: function(success, error) {
        exec(success || function(){}, error || function(){}, 'LocalFileServer', 'stop', []);
    },


    startHlsRemux: function(tsUrl, success, error) {
        exec(success, error, 'LocalFileServer', 'startHlsRemux', [tsUrl]);
    },

    stopHlsRemux: function(success, error) {
        exec(success || function(){}, error || function(){}, 'LocalFileServer', 'stopHlsRemux', []);
    },
};

module.exports = LocalFileServer;
