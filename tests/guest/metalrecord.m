// SPDX-License-Identifier: GPL-3.0-or-later

// Screen recording consumes both planes from the IOSurface after a Metal pass.
// A completed command buffer alone can hide a refused store. Read the same
// padded video-range surface after each primary to catch stale copies too.
//   scripts/test-gpu.sh /usr/local/bin/metalrecord
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurfaceRef.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Metal's YCBCR8_420_2P value from reims-vgpu's surface format mapping.
enum { kFormat = 500, kWidth = 1170, kHeight = 2610 };

static bool check(IOSurfaceRef surface, int color) {
  // BT.601 video range, in R, G, B clear order.
  static const int codes[][3] = {{81, 90, 240}, {145, 54, 34}, {41, 240, 110}};
  if (IOSurfaceLock(surface, kIOSurfaceLockReadOnly, NULL)) return false;
  bool ok = true;
  for (int plane = 0; plane < 2 && ok; ++plane) {
    const uint8_t* base = IOSurfaceGetBaseAddressOfPlane(surface, plane);
    size_t stride = IOSurfaceGetBytesPerRowOfPlane(surface, plane);
    if (!base || stride < kWidth) {
      ok = false;
      break;
    }
    for (int y = 0; y < (kHeight >> plane) && ok; ++y) {
      for (int x = 0; x < kWidth; ++x) {
        int got = base[y * stride + x];
        int want = codes[color][plane ? 1 + (x & 1) : 0];
        if (abs(got - want) > 1) {
          printf("metalrecord: clear %d plane %d at %d,%d got %d, expected %d\n",
                 color, plane, x, y, got, want);
          ok = false;
          break;
        }
      }
    }
  }
  return IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL) == 0 && ok;
}

static bool draw(IOSurfaceRef surface) {
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  id<MTLCommandQueue> queue = [device newCommandQueue];
  MTLTextureDescriptor* desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:(MTLPixelFormat)kFormat
                                                                               width:kWidth
                                                                              height:kHeight
                                                                           mipmapped:NO];
  desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
  desc.storageMode = MTLStorageModePrivate;
  id<MTLTexture> target = [device newTextureWithDescriptor:desc iosurface:surface plane:0];
  if (!target || !queue) return false;
  for (int i = 0; i < 3; ++i) {
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    MTLRenderPassDescriptor* pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(i == 0, i == 1, i == 2, 1);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
    if (!enc) return false;
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    if (cb.status != MTLCommandBufferStatusCompleted || !check(surface, i)) return false;
  }
  // Reusing a decoder's IOSurface must not change a live argument-buffer handle.
  const uint64_t initial = target.gpuResourceID._impl;
  if ((initial >> 48) != kFormat || ((initial >> 45) & 7) != 0) return false;
  CFStringRef values[] = {CFSTR("ITU_R_709_2"), CFSTR("ITU_R_2020")};
  for (unsigned i = 0; i < 2; ++i) {
    IOSurfaceSetValue(surface, CFSTR("IOSurfaceYCbCrMatrix"), values[i]);
    id<MTLTexture> next = [device newTextureWithDescriptor:desc iosurface:surface plane:0];
    if (!next || ((next.gpuResourceID._impl >> 45) & 7) != 2 * (i + 1) ||
        target.gpuResourceID._impl != initial) {
      printf("metalrecord: inconsistent matrix on reuse %u\n", i);
      return false;
    }
  }
  IOSurfaceRemoveValue(surface, CFSTR("IOSurfaceYCbCrMatrix"));
  return true;
}

// Optional stress case for the Android host with a 256 MiB IOSurface map.
// Force each Shared block to be used on the GPU, keep them live through the
// two-plane clears and check the contents instead of trusting object creation.
static bool sharedBlocks(NSMutableArray<id<MTLBuffer>>* pool) {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice();
  id<MTLCommandQueue> q = [d newCommandQueue];
  if (!q) return false;
  for (unsigned i = 0; i < 18; ++i) {
    @autoreleasepool {
      id<MTLBuffer> b = [d newBufferWithLength:16u << 20 options:MTLResourceStorageModeShared];
      if (!b.contents) return false;
      [pool addObject:b];
      id<MTLCommandBuffer> cb = [q commandBuffer];
      id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
      [blit fillBuffer:b range:NSMakeRange(0, 4096) value:0x41 + i];
      [blit endEncoding];
      [cb commit];
      [cb waitUntilCompleted];
      if (cb.status != MTLCommandBufferStatusCompleted || *(volatile uint8_t*)b.contents != 0x41 + i) {
        printf("metalrecord: Shared write failed at %u MiB (status %lu)\n", (i + 1) * 16,
               (unsigned long)cb.status);
        return false;
      }
    }
  }
  return true;
}

int main(int argc, char** argv) {
  @autoreleasepool {
    bool stress = argc == 2 && !strcmp(argv[1], "--shared");
    NSMutableArray<id<MTLBuffer>>* pool = [NSMutableArray array];
    if (stress && !sharedBlocks(pool)) return 1;
    CVPixelBufferRef pixel = NULL;
    NSDictionary* attrs = @{(id)kCVPixelBufferIOSurfacePropertiesKey: @{},
                            (id)kCVPixelBufferMetalCompatibilityKey: @YES};
    if (CVPixelBufferCreate(NULL, kWidth, kHeight, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            (__bridge CFDictionaryRef)attrs, &pixel)) return 1;
    IOSurfaceRef surface = CVPixelBufferGetIOSurface(pixel);
    bool ok = surface && IOSurfaceGetPlaneCount(surface) == 2 && draw(surface);
    CVPixelBufferRelease(pixel);
    if (stress) printf("metalrecord: %lu Shared blocks of 16 MiB\n", (unsigned long)pool.count);
    puts(ok ? "metalrecord: done" : "metalrecord: failed");
    return ok ? 0 : 1;
  }
}
