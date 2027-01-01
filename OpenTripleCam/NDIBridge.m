// NDIBridge.m
// Thin layer between the Swift code and the NDI library.
//
// USAGE
//   See NDIBridge.h. NDI_HX is set by the target: 1 needs the NDI Advanced SDK, 0 the standard NDI SDK.

#import "NDIBridge.h"
#import <AVFoundation/AVFoundation.h>
#import "AnnexB.h"

#if NDI_HX
#if !__has_include(<Processing.NDI.Advanced.h>)
#error "NDI Advanced SDK not found. Install it, or correct the build setting NDI_SDK of target OpenTripleCam HX."
#endif
#include <Processing.NDI.Lib.h>
#include <Processing.NDI.Advanced.h>
#else
#if !__has_include(<Processing.NDI.Lib.h>)
#error "NDI SDK for Apple not found. Install it, or correct the build setting NDI_SDK of target OpenTripleCam Full."
#endif
#include <Processing.NDI.Lib.h>
#endif

struct tc_sender {
    NDIlib_send_instance_t ndi;
    uint8_t *buffer;      // reused for every picture, the sending calls are synchronous
    size_t capacity;
};

bool tc_is_hx(void) { return NDI_HX; }
bool tc_start(void) { return NDIlib_initialize(); }

static bool reserve(tc_sender *s, size_t size) {
    if (size <= s->capacity) return true;
    uint8_t *bigger = realloc(s->buffer, size + size / 4);
    if (!bigger) return false;
    s->buffer = bigger;
    s->capacity = size + size / 4;
    return true;
}

tc_sender *tc_sender_create(const char *name, const char *config_json) {
    // The camera sets the pace, so NDI must not wait between pictures.
    NDIlib_send_create_t settings = { .p_ndi_name = name, .p_groups = NULL, .clock_video = false, .clock_audio = false };
#if NDI_HX
    NDIlib_send_instance_t ndi = NDIlib_send_create_v2(&settings, config_json);
#else
    (void)config_json;
    NDIlib_send_instance_t ndi = NDIlib_send_create(&settings);
#endif
    if (!ndi) return NULL;
    tc_sender *s = calloc(1, sizeof(tc_sender));
    if (!s) { NDIlib_send_destroy(ndi); return NULL; }
    s->ndi = ndi;
    return s;
}

void tc_sender_destroy(tc_sender *s) {
    NDIlib_send_destroy(s->ndi);
    free(s->buffer);
    free(s);
}

int tc_sender_receivers(tc_sender *s) { return NDIlib_send_get_no_connections(s->ndi, 0); }

static NDIlib_video_frame_v2_t frame_of(int width, int height, int fps) {
    NDIlib_video_frame_v2_t f = { 0 };
    f.xres = width;
    f.yres = height;
    f.frame_rate_N = fps * 1000;
    f.frame_rate_D = 1000;
    f.picture_aspect_ratio = height > 0 ? (float)width / (float)height : 0;
    f.frame_format_type = NDIlib_frame_format_type_progressive;
    f.timecode = NDIlib_send_timecode_synthesize;
    return f;
}

#if NDI_HX

static NDIlib_FourCC_video_type_e code_of(bool hevc, bool preview) {
    if (hevc) return (NDIlib_FourCC_video_type_e)(preview ? NDIlib_FourCC_video_type_ex_HEVC_lowest_bandwidth
                                                          : NDIlib_FourCC_video_type_ex_HEVC_highest_bandwidth);
    return (NDIlib_FourCC_video_type_e)(preview ? NDIlib_FourCC_video_type_ex_H264_lowest_bandwidth
                                                : NDIlib_FourCC_video_type_ex_H264_highest_bandwidth);
}

bool tc_sender_needs_key(tc_sender *s, bool hevc, bool preview) {
    NDIlib_video_frame_v2_t f = frame_of(0, 0, 30);
    f.FourCC = code_of(hevc, preview);
    return NDIlib_send_is_keyframe_required(s->ndi, &f);
}

static OSStatus parameter_set(CMFormatDescriptionRef format, bool hevc, size_t index,
                              const uint8_t **bytes, size_t *size, size_t *count, int *prefix) {
    return hevc ? CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, index, bytes, size, count, prefix)
                : CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, index, bytes, size, count, prefix);
}

int tc_sender_send_packet(tc_sender *s, CMSampleBufferRef sample, bool hevc, bool preview, int fps) {
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
    CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
    if (!block || !format) return -1;
    CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(format);
    size_t body = CMBlockBufferGetDataLength(block);

    bool key = true;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, false);
    if (attachments && CFArrayGetCount(attachments) > 0) {
        CFDictionaryRef first = CFArrayGetValueAtIndex(attachments, 0);
        CFBooleanRef notSync = CFDictionaryGetValue(first, kCMSampleAttachmentKey_NotSync);
        key = !(notSync && CFBooleanGetValue(notSync));
    }

    // Key frames carry the parameter sets twice: in front of the picture and as extra data behind it.
    size_t count = 0, extra = 0;
    int prefix = 0;
    if (parameter_set(format, hevc, 0, NULL, NULL, &count, &prefix) != noErr || prefix != 4) return -1;
    if (key) {
        for (size_t i = 0; i < count; i++) {
            size_t length = 0;
            if (parameter_set(format, hevc, i, NULL, &length, NULL, NULL) != noErr) return -1;
            extra += 4 + length;
        }
    }

    const size_t header = sizeof(NDIlib_compressed_packet_t);
    const size_t total = header + extra + body + extra;
    if (body == 0 || total > INT32_MAX || !reserve(s, total)) return -1;

    uint8_t *front = s->buffer + header;
    if (key) {
        uint8_t *to = front;
        for (size_t i = 0; i < count; i++) {
            const uint8_t *bytes = NULL;
            size_t length = 0;
            if (parameter_set(format, hevc, i, &bytes, &length, NULL, NULL) != noErr) return -1;
            const uint8_t start[4] = { 0, 0, 0, 1 };
            memcpy(to, start, 4);
            memcpy(to + 4, bytes, length);
            to += 4 + length;
        }
        memcpy(front + extra + body, front, extra);
    }
    if (CMBlockBufferCopyDataBytes(block, 0, body, front + extra) != kCMBlockBufferNoErr) return -1;
    if (!annexb_in_place(front + extra, body)) return -1;

    // Both times in units of 100 ns. The encoder does not reorder, so they are equal.
    int64_t pts = CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(sample), 10000000, kCMTimeRoundingMethod_Default).value;
    NDIlib_compressed_packet_t *packet = (NDIlib_compressed_packet_t *)s->buffer;
    memset(packet, 0, header);
    packet->version = NDIlib_compressed_packet_version_0;
    packet->fourCC = hevc ? NDIlib_compressed_FourCC_type_HEVC : NDIlib_compressed_FourCC_type_H264;
    packet->pts = pts;
    packet->dts = pts;
    packet->flags = key ? NDIlib_compressed_packet_flags_keyframe : NDIlib_compressed_packet_flags_none;
    packet->data_size = (uint32_t)(extra + body);
    packet->extra_data_size = (uint32_t)extra;

    NDIlib_video_frame_v2_t f = frame_of(size.width, size.height, fps);
    f.FourCC = code_of(hevc, preview);
    f.p_data = s->buffer;
    f.data_size_in_bytes = (int)total;
    NDIlib_send_send_video_v2(s->ndi, &f);
    return (int)total;
}

#else

bool tc_sender_needs_key(tc_sender *s, bool hevc, bool preview) { return false; }
int tc_sender_send_packet(tc_sender *s, CMSampleBufferRef sample, bool hevc, bool preview, int fps) { return -1; }

#endif

int tc_sender_send_pixels(tc_sender *s, CVPixelBufferRef pixels, int fps) {
    if (CVPixelBufferGetPixelFormatType(pixels) != kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) return -1;
    if (CVPixelBufferLockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return -1;
    const int width = (int)CVPixelBufferGetWidth(pixels), height = (int)CVPixelBufferGetHeight(pixels);
    uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(pixels, 0), *chroma = CVPixelBufferGetBaseAddressOfPlane(pixels, 1);
    const size_t a = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0), b = CVPixelBufferGetBytesPerRowOfPlane(pixels, 1);
    int sent = -1;

    NDIlib_video_frame_v2_t f = frame_of(width, height, fps);
    f.FourCC = NDIlib_FourCC_video_type_NV12;
    if (luma && chroma && a == b && chroma == luma + a * height) {
        f.p_data = luma;                          // both planes already lie as NDI expects them
        f.line_stride_in_bytes = (int)a;
    } else if (luma && chroma && reserve(s, (size_t)width * height * 3 / 2)) {
        for (int y = 0; y < height; y++) memcpy(s->buffer + (size_t)y * width, luma + (size_t)y * a, width);
        for (int y = 0; y < height / 2; y++) memcpy(s->buffer + (size_t)(height + y) * width, chroma + (size_t)y * b, width);
        f.p_data = s->buffer;
        f.line_stride_in_bytes = width;
    }
    if (f.p_data) {
        NDIlib_send_send_video_v2(s->ndi, &f);
        sent = width * height * 3 / 2;
    }
    CVPixelBufferUnlockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
    return sent;
}

NSString *tc_name_interrupted(void) { return AVCaptureSessionWasInterruptedNotification; }
NSString *tc_name_interruption_ended(void) { return AVCaptureSessionInterruptionEndedNotification; }
NSString *tc_name_runtime_error(void) { return AVCaptureSessionRuntimeErrorNotification; }
