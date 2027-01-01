#ifndef QM_STEAM_BRIDGE_H
#define QM_STEAM_BRIDGE_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// LZMA1 raw 解码（Valve VZa 5 字节属性 + 压缩流，无结束标记，目标长度固定）。
/// 成功且写满 dst_len 返回 1，否则返回 0。
int qm_lzma_decode(const uint8_t *props, const uint8_t *src, size_t src_len,
                   uint8_t *dst, size_t dst_len);

/// Zstd 解压（解 Valve VSZa 去掉首尾封装后的纯 zstd 帧）。
/// 返回实际解压字节数，失败返回 -1。
long long qm_zstd_decompress(uint8_t *dst, size_t dst_cap,
                             const uint8_t *src, size_t src_len);

/// zlib / deflate / gzip 解压（window_bits: 15=zlib, -15=raw deflate, 47=auto zlib/gzip）。
/// 返回实际写入字节数（写满 dst_cap 也算正常完成），失败返回 -1。
long long qm_zlib_inflate(const uint8_t *src, size_t src_len,
                          uint8_t *dst, size_t dst_cap, int window_bits);

/// 计算 Adler32 校验和（初始种子 0，与 JavaSteam Adler32.calculate(0, ...) 一致）。
unsigned long long qm_adler32_0(const uint8_t *buf, size_t len);

/// 流式计算文件 SHA-1（20 字节输出），避免把几百 MB 的视频一次性读进内存。
/// 成功返回 1，失败返回 0。
int qm_sha1_file(const char *path, uint8_t out20[20]);

#ifdef __cplusplus
}
#endif

#endif
