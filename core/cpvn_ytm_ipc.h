#ifndef CPVN_YTM_IPC_H
#define CPVN_YTM_IPC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CPVN_YTM_VIDEO_ID_LEN 11u

/* Darwin notification keys for in-process YouTube Music IPC */
#define CPVN_NOTIFY_YTM_OPENURL     "com.hoan.carplayvnvoice.ytm_openurl"
#define CPVN_NOTIFY_YTM_VID_HI      "com.hoan.carplayvnvoice.ytm_vid_hi"
#define CPVN_NOTIFY_YTM_VID_LO      "com.hoan.carplayvnvoice.ytm_vid_lo"
#define CPVN_NOTIFY_YTM_OPENURL_ACK "com.hoan.carplayvnvoice.ytm_openurl.ack"

/* Request flags stored in lo[47..40] */
#define CPVN_YTM_FLAG_RADIO               (1u << 0)
#define CPVN_YTM_FLAG_PREFER_YTM_SCHEME   (1u << 1)
#define CPVN_YTM_FLAG_FORCE_PLAY_IF_PAUSED (1u << 2)
#define CPVN_YTM_FLAG_ALLOW_FALLBACK_URLS (1u << 3)

#define CPVN_YTM_DEFAULT_FLAGS \
    ((uint8_t)(CPVN_YTM_FLAG_RADIO | CPVN_YTM_FLAG_FORCE_PLAY_IF_PAUSED | CPVN_YTM_FLAG_ALLOW_FALLBACK_URLS))

/* ACK status codes stored in ack[47..40] */
#define CPVN_YTM_STATUS_OK  1u
#define CPVN_YTM_STATUS_NO  2u
#define CPVN_YTM_STATUS_ERR 3u

/* ACK method codes stored in ack[39..32] */
#define CPVN_YTM_METHOD_NONE          0u
#define CPVN_YTM_METHOD_APPLINK_VND   1u
#define CPVN_YTM_METHOD_PLAIN_YTM     2u
#define CPVN_YTM_METHOD_HTTPS         3u
#define CPVN_YTM_METHOD_PLAY_MEDIA_ID 4u
#define CPVN_YTM_METHOD_APPLINK_YTM   5u

/* ACK detail flags stored in ack[31..0] */
#define CPVN_YTM_DETAIL_APP_ACTIVE           (1u << 0)
#define CPVN_YTM_DETAIL_APP_INACTIVE         (1u << 1)
#define CPVN_YTM_DETAIL_APP_BACKGROUND       (1u << 2)
#define CPVN_YTM_DETAIL_DELEGATE_OK          (1u << 3)
#define CPVN_YTM_DETAIL_FALLBACK_USED        (1u << 4)
#define CPVN_YTM_DETAIL_NOWPLAYING_PRESENT   (1u << 5)
#define CPVN_YTM_DETAIL_CARPLAY_CTRL_PRESENT (1u << 6)
#define CPVN_YTM_DETAIL_DUPLICATE_SEQ        (1u << 7)
#define CPVN_YTM_DETAIL_EXCEPTION            (1u << 8)
#define CPVN_YTM_DETAIL_NO_DELEGATE          (1u << 9)

static inline int cpvn_ytm_is_valid_video_id_char(unsigned char c) {
    return (c >= 'A' && c <= 'Z') ||
           (c >= 'a' && c <= 'z') ||
           (c >= '0' && c <= '9') ||
           c == '_' || c == '-';
}

static inline int cpvn_ytm_is_valid_video_id(const char *video_id) {
    size_t i;
    if (!video_id) {
        return 0;
    }
    for (i = 0; i < CPVN_YTM_VIDEO_ID_LEN; i++) {
        if (!cpvn_ytm_is_valid_video_id_char((unsigned char)video_id[i])) {
            return 0;
        }
    }
    return video_id[CPVN_YTM_VIDEO_ID_LEN] == '\0';
}

/*
 * Pack an 11-char YouTube video ID, non-zero 16-bit sequence number, and
 * 8-bit flags into two 64-bit Darwin notification state words.
 *
 *   hi: [63..48] = seq (1..65535), [47..0] = vid[0..5]
 *   lo: [63..48] = seq (matches hi for torn-read protection),
 *       [47..40] = flags, [39..0] = vid[6..10]
 *
 * Returns 0 on success, -1 on invalid arguments.
 */
static inline int cpvn_pack_ytm_ipc(const char *video_id,
                                    uint16_t seq,
                                    uint8_t flags,
                                    uint64_t *out_hi,
                                    uint64_t *out_lo) {
    uint64_t hi;
    uint64_t lo;
    size_t i;

    if (!out_hi || !out_lo || seq == 0u || !cpvn_ytm_is_valid_video_id(video_id)) {
        return -1;
    }

    hi = ((uint64_t)seq) << 48;
    for (i = 0; i < 6u; i++) {
        hi |= ((uint64_t)(unsigned char)video_id[i]) << ((5u - i) * 8u);
    }

    lo = (((uint64_t)seq) << 48) | (((uint64_t)flags) << 40);
    for (i = 0; i < 5u; i++) {
        lo |= ((uint64_t)(unsigned char)video_id[6u + i]) << ((4u - i) * 8u);
    }

    *out_hi = hi;
    *out_lo = lo;
    return 0;
}

/*
 * Unpack two 64-bit Darwin notification state words back into a validated
 * 11-char NUL-terminated video ID, sequence number, and flags.
 * Rejects seq == 0, hi/lo sequence mismatch (torn read), invalid chars, or
 * insufficient out_cap (< 12).
 *
 * Returns 0 on success, -1 on invalid input.
 */
static inline int cpvn_unpack_ytm_ipc(uint64_t hi,
                                      uint64_t lo,
                                      char *out_video_id,
                                      size_t out_cap,
                                      uint16_t *out_seq,
                                      uint8_t *out_flags) {
    uint16_t hi_seq;
    uint16_t lo_seq;
    char vid[CPVN_YTM_VIDEO_ID_LEN + 1u];
    size_t i;

    if (!out_video_id || out_cap < (CPVN_YTM_VIDEO_ID_LEN + 1u)) {
        return -1;
    }

    hi_seq = (uint16_t)((hi >> 48) & 0xFFFFu);
    lo_seq = (uint16_t)((lo >> 48) & 0xFFFFu);
    if (hi_seq == 0u || hi_seq != lo_seq) {
        return -1;
    }

    for (i = 0; i < 6u; i++) {
        unsigned char c = (unsigned char)((hi >> ((5u - i) * 8u)) & 0xFFu);
        if (!cpvn_ytm_is_valid_video_id_char(c)) {
            return -1;
        }
        vid[i] = (char)c;
    }
    for (i = 0; i < 5u; i++) {
        unsigned char c = (unsigned char)((lo >> ((4u - i) * 8u)) & 0xFFu);
        if (!cpvn_ytm_is_valid_video_id_char(c)) {
            return -1;
        }
        vid[6u + i] = (char)c;
    }
    vid[CPVN_YTM_VIDEO_ID_LEN] = '\0';

    for (i = 0; i <= CPVN_YTM_VIDEO_ID_LEN; i++) {
        out_video_id[i] = vid[i];
    }
    if (out_seq) {
        *out_seq = hi_seq;
    }
    if (out_flags) {
        *out_flags = (uint8_t)((lo >> 40) & 0xFFu);
    }
    return 0;
}

/*
 * Pack an ACK payload into a single 64-bit Darwin notification state word:
 *   [63..48] = seq, [47..40] = status, [39..32] = method_code, [31..0] = detail_flags
 */
static inline uint64_t cpvn_pack_ytm_ack(uint16_t seq,
                                         uint8_t status,
                                         uint8_t method_code,
                                         uint32_t detail_flags) {
    return (((uint64_t)seq) << 48) |
           (((uint64_t)status) << 40) |
           (((uint64_t)method_code) << 32) |
           ((uint64_t)detail_flags);
}

/*
 * Unpack an ACK payload. Rejects seq == 0.
 * Optional output pointers may be NULL.
 * Returns 0 on success, -1 if seq == 0.
 */
static inline int cpvn_unpack_ytm_ack(uint64_t packed,
                                      uint16_t *out_seq,
                                      uint8_t *out_status,
                                      uint8_t *out_method_code,
                                      uint32_t *out_detail_flags) {
    uint16_t seq = (uint16_t)((packed >> 48) & 0xFFFFu);
    if (seq == 0u) {
        return -1;
    }
    if (out_seq) {
        *out_seq = seq;
    }
    if (out_status) {
        *out_status = (uint8_t)((packed >> 40) & 0xFFu);
    }
    if (out_method_code) {
        *out_method_code = (uint8_t)((packed >> 32) & 0xFFu);
    }
    if (out_detail_flags) {
        *out_detail_flags = (uint32_t)(packed & 0xFFFFFFFFu);
    }
    return 0;
}

#ifdef __cplusplus
}
#endif

#endif /* CPVN_YTM_IPC_H */
