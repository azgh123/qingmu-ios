#include "qm_steam_bridge.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>
#include <CommonCrypto/CommonDigest.h>
#include "zstd.h"
#include "LzmaDec.h"

static void *lz_alloc(void *ctx, size_t size) {
    (void)ctx;
    if (size == 0) return NULL;
    return malloc(size);
}

static void lz_free(void *ctx, void *addr) {
    (void)ctx;
    free(addr);
}

int qm_lzma_decode(const uint8_t *props, const uint8_t *src, size_t src_len,
                   uint8_t *dst, size_t dst_len) {
    if (!props || !src || !dst || dst_len == 0) return 0;
    ISzAlloc alloc = { lz_alloc, lz_free };
    SizeT out_len = (SizeT)dst_len;
    SizeT in_len = (SizeT)src_len;
    ELzmaStatus status = LZMA_STATUS_NOT_SPECIFIED;
    SRes res = LzmaDecode(dst, &out_len, src, &in_len, props, 5,
                          LZMA_FINISH_ANY, &status, &alloc);
    if (res != SZ_OK) return 0;
    return out_len == (SizeT)dst_len ? 1 : 0;
}

long long qm_zstd_decompress(uint8_t *dst, size_t dst_cap,
                             const uint8_t *src, size_t src_len) {
    if (!dst || !src) return -1;
    size_t n = ZSTD_decompress(dst, dst_cap, src, src_len);
    if (ZSTD_isError(n)) return -1;
    return (long long)n;
}

long long qm_zlib_inflate(const uint8_t *src, size_t src_len,
                          uint8_t *dst, size_t dst_cap, int window_bits) {
    if (!src || !dst || dst_cap == 0) return -1;
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (inflateInit2(&strm, window_bits) != Z_OK) return -1;

    strm.next_in = (Bytef *)(uintptr_t)src;
    strm.avail_in = (uInt)(src_len > 0xFFFFFFFFu ? 0xFFFFFFFFu : src_len);
    strm.next_out = (Bytef *)dst;
    strm.avail_out = (uInt)(dst_cap > 0xFFFFFFFFu ? 0xFFFFFFFFu : dst_cap);

    int ret = Z_OK;
    for (int i = 0; i < 1024 * 64; i++) {
        ret = inflate(&strm, Z_NO_FLUSH);
        if (ret == Z_STREAM_END) break;
        if (ret == Z_OK) {
            if (strm.avail_out == 0 || strm.avail_in == 0) break;
            continue;
        }
        if (ret == Z_BUF_ERROR) break;
        inflateEnd(&strm);
        return -1;
    }
    size_t written = dst_cap - (size_t)strm.avail_out;
    inflateEnd(&strm);
    return (long long)written;
}

unsigned long long qm_adler32_0(const uint8_t *buf, size_t len) {
    /* JavaSteam Adler32.calculate(0, ...)：种子 0 时首字节 s1=0,s2=0 还是 zlib adler32 种子 0 等价？
       zlib 的 adler32(adler, buf, len) 当 adler=0 时会把 s1 设为 0 而不是默认 1，正是 Steam 所用的规则。 */
    return (unsigned long long)adler32((uLong)0, (const Bytef *)buf, (uInt)(len > 0xFFFFFFFFu ? 0xFFFFFFFFu : len));
}

int qm_sha1_file(const char *path, uint8_t out20[20]) {
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    CC_SHA1_CTX ctx;
    CC_SHA1_Init(&ctx);
    // 注意：iOS 主线程栈只有 1MB，缓冲区必须放堆上，不能用大块栈数组
    const size_t chunkSize = 64 * 1024;
    unsigned char *buf = (unsigned char *)malloc(chunkSize);
    if (!buf) {
        fclose(f);
        return 0;
    }
    size_t n;
    while ((n = fread(buf, 1, chunkSize, f)) > 0) {
        CC_SHA1_Update(&ctx, buf, (CC_LONG)n);
    }
    free(buf);
    fclose(f);
    CC_SHA1_Final(out20, &ctx);
    return 1;
}
