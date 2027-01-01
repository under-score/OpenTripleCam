// NDIBridge.h
// Thin layer between the Swift code and the NDI library.
//
// USAGE
//   Built by both targets of OpenTripleCam.xcodeproj:
//     OpenTripleCam HX     NDI_HX=1, needs the NDI Advanced SDK, sends H.264 or HEVC packets
//     OpenTripleCam Full   NDI_HX=0, needs the standard NDI SDK, sends pictures (full NDI)
//   Call tc_start() once, then one tc_sender for each camera.
//   All calls for one sender must come from the same serial queue.

#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#include <stdbool.h>

typedef struct tc_sender tc_sender;

/// True when this build sends NDI HX.
bool tc_is_hx(void);
/// Starts the NDI library. False when the library refuses this processor.
bool tc_start(void);

/// config_json carries the vendor ID and is only used by the HX build. It may be NULL.
tc_sender *_Nullable tc_sender_create(const char *_Nonnull name, const char *_Nullable config_json);
void tc_sender_destroy(tc_sender *_Nonnull sender);
/// Number of devices that currently receive this stream.
int tc_sender_receivers(tc_sender *_Nonnull sender);
/// True when a receiver needs a key frame to start decoding. Always false in the full NDI build.
bool tc_sender_needs_key(tc_sender *_Nonnull sender, bool hevc, bool preview);

/// Sends one compressed picture. Returns the number of bytes, or -1 when it was not sent.
int tc_sender_send_packet(tc_sender *_Nonnull sender, CMSampleBufferRef _Nonnull sample, bool hevc, bool preview, int fps);
/// Sends one 4:2:0 picture (NV12). Returns the number of bytes handed over, or -1.
int tc_sender_send_pixels(tc_sender *_Nonnull sender, CVPixelBufferRef _Nonnull pixels, int fps);

/// Names of the camera notifications, whose Swift spelling differs between Xcode versions.
NSString *_Nonnull tc_name_interrupted(void);
NSString *_Nonnull tc_name_interruption_ended(void);
NSString *_Nonnull tc_name_runtime_error(void);
