// SPDX-License-Identifier: GPL-3.0-or-later
// Alternate-frame dual-viewport Metal split-screen compositor for WinMac.
// Opt-in via WINMAC_SPLIT_SCREEN=side_by_side or WINMAC_SPLIT_SCREEN=top_bottom.
// Draws Player 1 (eye 0) and Player 2 (eye 1) side-by-side or stacked onto the
// presented drawable using a single Metal command buffer and a crisp 2 px divider.

#ifndef WINMAC_SPLIT_SCREEN_H
#define WINMAC_SPLIT_SCREEN_H

#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

static id<MTLTexture> wm_split_eye_tex[2] = {nil, nil};
static NSUInteger wm_split_tex_w = 0, wm_split_tex_h = 0;
static MTLPixelFormat wm_split_tex_fmt = MTLPixelFormatInvalid;
static _Atomic int wm_split_active_eye = 0;
static volatile uint32_t *wm_split_eye_map = NULL;
static int wm_split_eye_fd = -1;

// Maps the 8-byte active-eye handoff file (`[0] = next_eye, [1] = frame_seq`) so the
// in-game camera script can switch between Player 1 (0) and Player 2 (1) cameras
// in lockstep with the Metal compositor.
static void wm_split_eye_publish(int next_eye, u64 frame)
{
    if (!wm_split_eye_map) {
        const char *path = getenv("WINMAC_SPLIT_EYE_FILE");
        if (!path || !path[0]) path = "/tmp/winmac_split_eye.bin";
        int fd = open(path, O_RDWR | O_CREAT, 0644);
        if (fd >= 0) {
            if (ftruncate(fd, 8) == 0) {
                void *m = mmap(NULL, 8, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
                if (m != MAP_FAILED) {
                    wm_split_eye_fd = fd;
                    wm_split_eye_map = (volatile uint32_t *)m;
                } else {
                    close(fd);
                }
            } else {
                close(fd);
            }
        }
    }
    if (wm_split_eye_map) {
        wm_split_eye_map[0] = (uint32_t)(next_eye & 1);
        wm_split_eye_map[1] = (uint32_t)frame;
    }
}

// 0 = off, 1 = side_by_side, 2 = top_bottom
static int wm_split_screen_mode(void)
{
    static int cached = -1;
    if (cached >= 0) return cached;
    const char *e = getenv("WINMAC_SPLIT_SCREEN");
    if (!e || !e[0] || !strcmp(e, "0") || !strcmp(e, "off")) {
        cached = 0;
    } else if (!strcmp(e, "top_bottom") || !strcmp(e, "vertical")) {
        cached = 2;
    } else if (!strcmp(e, "side_by_side") || !strcmp(e, "horizontal") || !strcmp(e, "1")) {
        cached = 1;
    } else {
        cached = 0;
    }
    if (cached > 0) {
        fprintf(stderr, "winmac_metal: split-screen compositor active (mode=%s)\n",
                cached == 2 ? "top_bottom" : "side_by_side");
    }
    return cached;
}

static BOOL wm_split_ensure_textures(id<MTLDevice> dev, NSUInteger w, NSUInteger h, MTLPixelFormat fmt)
{
    if (!dev || w == 0 || h == 0 || fmt == MTLPixelFormatInvalid) return NO;
    if (wm_split_eye_tex[0] && wm_split_eye_tex[1]
        && wm_split_tex_w == w && wm_split_tex_h == h && wm_split_tex_fmt == fmt) {
        return YES;
    }
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
                                                                                    width:w
                                                                                   height:h
                                                                                mipmapped:NO];
    desc.storageMode = MTLStorageModePrivate;
    desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    id<MTLTexture> t0 = [dev newTextureWithDescriptor:desc];
    id<MTLTexture> t1 = [dev newTextureWithDescriptor:desc];
    if (!t0 || !t1) return NO;
    wm_split_eye_tex[0] = t0;
    wm_split_eye_tex[1] = t1;
    wm_split_tex_w = w;
    wm_split_tex_h = h;
    wm_split_tex_fmt = fmt;
    return YES;
}

// Encodes the active frame into eye `frame & 1`, then composites both player
// viewports onto `target` with a 2 px dark divider. Returns YES if presented.
static BOOL wm_split_screen_present(id<CAMetalDrawable> drawable,
                                    id<MTLTexture> src,
                                    id<MTLRenderPipelineState> pipeline,
                                    u64 frame)
{
    const int mode = wm_split_screen_mode();
    if (!mode || !drawable || !src || !pipeline) return NO;
    id<MTLTexture> target = drawable.texture;
    if (!target) return NO;
    id<MTLDevice> dev = target.device ?: src.device;
    if (!dev) return NO;
    if (!wm_split_ensure_textures(dev, src.width, src.height, src.pixelFormat)) return NO;

    const int eye = (int)(frame & 1);
    atomic_store_explicit(&wm_split_active_eye, eye, memory_order_release);
    // Tell the camera script which player's camera to render for the NEXT frame.
    wm_split_eye_publish(eye ^ 1, frame + 1);

    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (!cb) return NO;

    // 1. Copy the newly rendered frame into the current player's eye buffer.
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    if (!blit) return NO;
    [blit copyFromTexture:src
              sourceSlice:0
              sourceLevel:0
             sourceOrigin:MTLOriginMake(0, 0, 0)
               sourceSize:MTLSizeMake(src.width, src.height, 1)
                toTexture:wm_split_eye_tex[eye]
         destinationSlice:0
         destinationLevel:0
        destinationOrigin:MTLOriginMake(0, 0, 0)];
    // On the very first frame, mirror eye 0 into eye 1 so the second half isn't blank.
    if (frame <= 1) {
        [blit copyFromTexture:src
                  sourceSlice:0
                  sourceLevel:0
                 sourceOrigin:MTLOriginMake(0, 0, 0)
                   sourceSize:MTLSizeMake(src.width, src.height, 1)
                    toTexture:wm_split_eye_tex[eye ^ 1]
             destinationSlice:0
             destinationLevel:0
            destinationOrigin:MTLOriginMake(0, 0, 0)];
    }
    [blit endEncoding];

    // 2. Composite both eyes onto the drawable with a 2 px divider bar.
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0.03, 0.03, 0.04, 1.0);

    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
    if (!enc) return NO;
    [enc setRenderPipelineState:pipeline];

    const double tw = (double)target.width;
    const double th = (double)target.height;
    const double gap = 2.0;

    MTLViewport vp0, vp1;
    if (mode == 2) {
        // Top / Bottom
        const double halfH = fmax(1.0, floor((th - gap) * 0.5));
        vp0 = (MTLViewport){ 0.0, 0.0, tw, halfH, 0.0, 1.0 };
        vp1 = (MTLViewport){ 0.0, halfH + gap, tw, fmax(1.0, th - (halfH + gap)), 0.0, 1.0 };
    } else {
        // Side-by-Side
        const double halfW = fmax(1.0, floor((tw - gap) * 0.5));
        vp0 = (MTLViewport){ 0.0, 0.0, halfW, th, 0.0, 1.0 };
        vp1 = (MTLViewport){ halfW + gap, 0.0, fmax(1.0, tw - (halfW + gap)), th, 0.0, 1.0 };
    }

    // Player 1 viewport
    set_picture_viewport(enc, vp0);
    [enc setFragmentTexture:wm_split_eye_tex[0] atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];

    // Player 2 viewport
    set_picture_viewport(enc, vp1);
    [enc setFragmentTexture:wm_split_eye_tex[1] atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];

    [enc endEncoding];
    [cb presentDrawable:drawable];
    [cb commit];
    return YES;
}

#endif // WINMAC_SPLIT_SCREEN_H
