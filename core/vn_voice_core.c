#include "vn_voice_core.h"

#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define CPVN_NORM_BUF_CAP 2048
#define CPVN_YTM_SONGS_PARAMS "EgWKAQIIAWoKEAMQBBAJEAoQBQ%3D%3D"
#define CPVN_YTM_CLIENT_VERSION "1.20250101.01.00"

static int cpvn_is_ascii_space(unsigned char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f';
}

static int cpvn_is_ascii_trim_punct(unsigned char c) {
    switch (c) {
        case '.':
        case ',':
        case '!':
        case '?':
        case ';':
        case ':':
        case '"':
        case '\'':
        case '(':
        case ')':
        case '[':
        case ']':
        case '{':
        case '}':
        case '-':
            return 1;
        default:
            return 0;
    }
}

/* Return byte length of a trimmable UTF-8 whitespace/punctuation token at p, or 0. */
static size_t cpvn_trim_token_len(const unsigned char *p, size_t rem) {
    if (rem == 0) {
        return 0;
    }
    if (cpvn_is_ascii_space(p[0]) || cpvn_is_ascii_trim_punct(p[0])) {
        return 1;
    }
    /* UTF-8 NBSP: U+00A0 -> C2 A0 */
    if (rem >= 2 && p[0] == 0xC2 && p[1] == 0xA0) {
        return 2;
    }
    /* UTF-8 en-dash (U+2013), em-dash (U+2014), curly quotes (U+2018..201D), ellipsis (U+2026) */
    if (rem >= 3 && p[0] == 0xE2 && p[1] == 0x80) {
        if (p[2] == 0x93 || p[2] == 0x94 || (p[2] >= 0x98 && p[2] <= 0x9D) || p[2] == 0xA6) {
            return 3;
        }
    }
    return 0;
}

/* Return byte length of a UTF-8 whitespace token at p, or 0. */
static size_t cpvn_ws_token_len(const unsigned char *p, size_t rem) {
    if (rem == 0) {
        return 0;
    }
    if (cpvn_is_ascii_space(p[0])) {
        return 1;
    }
    if (rem >= 2 && p[0] == 0xC2 && p[1] == 0xA0) {
        return 2;
    }
    return 0;
}

static void cpvn_trim_bounds(const char *src, size_t len, size_t *start_out, size_t *end_out) {
    const unsigned char *u = (const unsigned char *)src;
    size_t start = 0;
    size_t end = len;

    while (start < end) {
        size_t t = cpvn_trim_token_len(u + start, end - start);
        if (t == 0) {
            break;
        }
        start += t;
    }

    while (end > start) {
        size_t rem = end - start;
        if (cpvn_is_ascii_space(u[end - 1]) || cpvn_is_ascii_trim_punct(u[end - 1])) {
            end -= 1;
            continue;
        }
        if (rem >= 2 && u[end - 2] == 0xC2 && u[end - 1] == 0xA0) {
            end -= 2;
            continue;
        }
        if (rem >= 3 && u[end - 3] == 0xE2 && u[end - 2] == 0x80) {
            unsigned char last = u[end - 1];
            if (last == 0x93 || last == 0x94 || (last >= 0x98 && last <= 0x9D) || last == 0xA6) {
                end -= 3;
                continue;
            }
        }
        break;
    }

    *start_out = start;
    *end_out = end;
}

/*
 * Lowercase a single Vietnamese/ASCII UTF-8 codepoint.
 * Returns consumed/produced byte count (identical for all mapped codepoints).
 */
static size_t cpvn_utf8_tolower_one(const unsigned char *src, size_t rem, unsigned char *dst) {
    unsigned char b0;

    if (rem == 0) {
        return 0;
    }
    b0 = src[0];

    /* ASCII */
    if (b0 < 0x80) {
        dst[0] = (b0 >= 'A' && b0 <= 'Z') ? (unsigned char)(b0 + 32) : b0;
        return 1;
    }

    /* 2-byte UTF-8 */
    if ((b0 & 0xE0) == 0xC0 && rem >= 2 && (src[1] & 0xC0) == 0x80) {
        uint32_t cp = ((uint32_t)(b0 & 0x1F) << 6) | (uint32_t)(src[1] & 0x3F);
        /* Latin-1 Supplement uppercase: U+00C0..U+00D6, U+00D8..U+00DE */
        if ((cp >= 0x00C0u && cp <= 0x00D6u) || (cp >= 0x00D8u && cp <= 0x00DEu)) {
            cp += 0x20u;
        } else if (cp == 0x0102u || /* A-breve */
                   cp == 0x0110u || /* D-stroke */
                   cp == 0x0128u || /* I-tilde */
                   cp == 0x0168u || /* U-tilde */
                   cp == 0x01A0u || /* O-horn */
                   cp == 0x01AFu) { /* U-horn */
            cp += 1u;
        }
        dst[0] = (unsigned char)(0xC0u | (cp >> 6));
        dst[1] = (unsigned char)(0x80u | (cp & 0x3Fu));
        return 2;
    }

    /* 3-byte UTF-8 */
    if ((b0 & 0xF0) == 0xE0 && rem >= 3 && (src[1] & 0xC0) == 0x80 && (src[2] & 0xC0) == 0x80) {
        uint32_t cp = ((uint32_t)(b0 & 0x0F) << 12) |
                      ((uint32_t)(src[1] & 0x3F) << 6) |
                      (uint32_t)(src[2] & 0x3F);
        /* Latin Extended Additional Vietnamese tones: U+1EA0..U+1EF8 (even -> +1) */
        if (cp >= 0x1EA0u && cp <= 0x1EF8u && (cp & 1u) == 0u) {
            cp += 1u;
        }
        dst[0] = (unsigned char)(0xE0u | (cp >> 12));
        dst[1] = (unsigned char)(0x80u | ((cp >> 6) & 0x3Fu));
        dst[2] = (unsigned char)(0x80u | (cp & 0x3Fu));
        return 3;
    }

    /* 4-byte UTF-8 (pass through) */
    if ((b0 & 0xF8) == 0xF0 && rem >= 4 && (src[1] & 0xC0) == 0x80 &&
        (src[2] & 0xC0) == 0x80 && (src[3] & 0xC0) == 0x80) {
        dst[0] = src[0];
        dst[1] = src[1];
        dst[2] = src[2];
        dst[3] = src[3];
        return 4;
    }

    /* Invalid/truncated UTF-8 byte: copy verbatim */
    dst[0] = b0;
    return 1;
}

/*
 * Normalize trimmed slice [src, src+src_len): lowercase UTF-8 and collapse
 * whitespace runs into a single ASCII space.
 * orig_end_map[i] holds the offset in src right after normalized byte i.
 * Returns normalized length, or -1 if buffer capacity is exceeded.
 */
static int cpvn_normalize_with_map(const char *src,
                                   size_t src_len,
                                   char *norm,
                                   size_t *orig_end_map,
                                   size_t norm_cap) {
    const unsigned char *u = (const unsigned char *)src;
    size_t i = 0;
    size_t n = 0;
    int prev_space = 0;

    while (i < src_len) {
        size_t ws = cpvn_ws_token_len(u + i, src_len - i);
        if (ws > 0) {
            i += ws;
            if (!prev_space && n > 0) {
                if (n + 1 >= norm_cap) {
                    return -1;
                }
                norm[n] = ' ';
                orig_end_map[n] = i;
                n += 1;
                prev_space = 1;
            } else if (n > 0) {
                orig_end_map[n - 1] = i;
            }
            continue;
        }

        unsigned char tmp[4];
        size_t step = cpvn_utf8_tolower_one(u + i, src_len - i, tmp);
        if (step == 0 || n + step >= norm_cap) {
            return -1;
        }
        for (size_t k = 0; k < step; ++k) {
            norm[n + k] = (char)tmp[k];
            orig_end_map[n + k] = i + step;
        }
        n += step;
        i += step;
        prev_space = 0;
    }

    norm[n] = '\0';
    return (int)n;
}

/* Copy UTF-8 string into dst, truncating cleanly on a codepoint boundary. */
static void cpvn_copy_utf8_safe(const char *src, size_t len, char *dst, size_t dst_cap) {
    size_t copy_len;
    if (dst_cap == 0) {
        return;
    }
    copy_len = (len >= dst_cap) ? (dst_cap - 1) : len;
    if (copy_len < len) {
        /* Step back over UTF-8 continuation bytes (10xxxxxx) */
        while (copy_len > 0 && ((unsigned char)src[copy_len] & 0xC0u) == 0x80u) {
            copy_len -= 1;
        }
    }
    if (copy_len > 0) {
        memcpy(dst, src, copy_len);
    }
    dst[copy_len] = '\0';
}

typedef struct {
    const char *phrase;
    cpvn_intent_t intent;
} cpvn_rule_t;

/* Exact-match rules (no query expected). */
static const cpvn_rule_t CPVN_EXACT_RULES[] = {
    /* Nav stop */
    { "tat dan duong", CPVN_INTENT_NAV_STOP },
    { "tắt dẫn đường", CPVN_INTENT_NAV_STOP },
    { "dung dan duong", CPVN_INTENT_NAV_STOP },
    { "dừng dẫn đường", CPVN_INTENT_NAV_STOP },
    { "huy dan duong", CPVN_INTENT_NAV_STOP },
    { "hủy dẫn đường", CPVN_INTENT_NAV_STOP },
    { "tat chi duong", CPVN_INTENT_NAV_STOP },
    { "tắt chỉ đường", CPVN_INTENT_NAV_STOP },
    { "huy chi duong", CPVN_INTENT_NAV_STOP },
    { "hủy chỉ đường", CPVN_INTENT_NAV_STOP },
    { "dung chi duong", CPVN_INTENT_NAV_STOP },
    { "dừng chỉ đường", CPVN_INTENT_NAV_STOP },
    /* Media pause */
    { "dung nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "dừng nhạc", CPVN_INTENT_MEDIA_PAUSE },
    { "dung phat nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "dừng phát nhạc", CPVN_INTENT_MEDIA_PAUSE },
    { "tam dung nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "tạm dừng nhạc", CPVN_INTENT_MEDIA_PAUSE },
    { "tam dung", CPVN_INTENT_MEDIA_PAUSE },
    { "tạm dừng", CPVN_INTENT_MEDIA_PAUSE },
    { "tat nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "tắt nhạc", CPVN_INTENT_MEDIA_PAUSE },
    /* Media play / resume */
    { "phat tiep", CPVN_INTENT_MEDIA_PLAY },
    { "phát tiếp", CPVN_INTENT_MEDIA_PLAY },
    { "tiep tuc phat", CPVN_INTENT_MEDIA_PLAY },
    { "tiếp tục phát", CPVN_INTENT_MEDIA_PLAY },
    { "tiep tuc", CPVN_INTENT_MEDIA_PLAY },
    { "tiếp tục", CPVN_INTENT_MEDIA_PLAY },
    { "bat nhac", CPVN_INTENT_MEDIA_PLAY },
    { "bật nhạc", CPVN_INTENT_MEDIA_PLAY },
    /* Media next */
    { "chuyen sang bai tiep theo", CPVN_INTENT_MEDIA_NEXT },
    { "chuyển sang bài tiếp theo", CPVN_INTENT_MEDIA_NEXT },
    { "bai tiep theo", CPVN_INTENT_MEDIA_NEXT },
    { "bài tiếp theo", CPVN_INTENT_MEDIA_NEXT },
    { "qua bai", CPVN_INTENT_MEDIA_NEXT },
    { "qua bài", CPVN_INTENT_MEDIA_NEXT },
    { "bai tiep", CPVN_INTENT_MEDIA_NEXT },
    { "bài tiếp", CPVN_INTENT_MEDIA_NEXT },
    { "chuyen bai", CPVN_INTENT_MEDIA_NEXT },
    { "chuyển bài", CPVN_INTENT_MEDIA_NEXT },
    /* Media prev */
    { "quay lai bai truoc", CPVN_INTENT_MEDIA_PREV },
    { "quay lại bài trước", CPVN_INTENT_MEDIA_PREV },
    { "bai truoc", CPVN_INTENT_MEDIA_PREV },
    { "bài trước", CPVN_INTENT_MEDIA_PREV },
    { "lui bai", CPVN_INTENT_MEDIA_PREV },
    { "lùi bài", CPVN_INTENT_MEDIA_PREV }
};

/*
 * Prefix-match rules (must be followed by space and non-empty query).
 * ORDER MATTERS: "mo youtube music" / "phat youtube music" MUST precede
 * "mo youtube" so YouTube Music requests are not misclassified as YouTube video.
 */
static const cpvn_rule_t CPVN_PREFIX_RULES[] = {
    /* YouTube Music explicit prefixes (checked BEFORE generic YouTube!) */
    { "mo youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    { "phat youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    /* YouTube video prefixes */
    { "mo youtube", CPVN_INTENT_PLAY_YOUTUBE },
    { "mở youtube", CPVN_INTENT_PLAY_YOUTUBE },
    { "xem youtube", CPVN_INTENT_PLAY_YOUTUBE },
    { "tim youtube", CPVN_INTENT_PLAY_YOUTUBE },
    { "tìm youtube", CPVN_INTENT_PLAY_YOUTUBE },
    /* Navigation prefixes */
    { "chi duong toi", CPVN_INTENT_NAVIGATE },
    { "chi duong den", CPVN_INTENT_NAVIGATE },
    { "chỉ đường tới", CPVN_INTENT_NAVIGATE },
    { "chỉ đường đến", CPVN_INTENT_NAVIGATE },
    { "chi toi toi", CPVN_INTENT_NAVIGATE },
    { "chi toi den", CPVN_INTENT_NAVIGATE },
    { "chỉ tôi tới", CPVN_INTENT_NAVIGATE },
    { "chỉ tôi đến", CPVN_INTENT_NAVIGATE },
    { "dan duong toi", CPVN_INTENT_NAVIGATE },
    { "dan duong den", CPVN_INTENT_NAVIGATE },
    { "dẫn đường tới", CPVN_INTENT_NAVIGATE },
    { "dẫn đường đến", CPVN_INTENT_NAVIGATE },
    { "dan toi toi", CPVN_INTENT_NAVIGATE },
    { "dan toi den", CPVN_INTENT_NAVIGATE },
    { "dẫn tôi tới", CPVN_INTENT_NAVIGATE },
    { "dẫn tôi đến", CPVN_INTENT_NAVIGATE },
    { "tim duong toi", CPVN_INTENT_NAVIGATE },
    { "tim duong den", CPVN_INTENT_NAVIGATE },
    { "tìm đường tới", CPVN_INTENT_NAVIGATE },
    { "tìm đường đến", CPVN_INTENT_NAVIGATE },
    { "dua toi den", CPVN_INTENT_NAVIGATE },
    { "đưa tôi đến", CPVN_INTENT_NAVIGATE },
    { "di toi", CPVN_INTENT_NAVIGATE },
    { "di den", CPVN_INTENT_NAVIGATE },
    { "đi tới", CPVN_INTENT_NAVIGATE },
    { "đi đến", CPVN_INTENT_NAVIGATE },
    { "di ve", CPVN_INTENT_NAVIGATE },
    { "đi về", CPVN_INTENT_NAVIGATE },
    /* YouTube Music song/music prefixes — LONGEST-MATCH FIRST (bare "bat nhac" stays MEDIA_PLAY via exact rules) */
    /* 5-word */
    { "cho toi nghe bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho tôi nghe bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho toi bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho tôi bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    { "phat cho toi bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát cho tôi bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    /* 4-word */
    { "cho toi nghe bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho tôi nghe bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho toi nghe nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho tôi nghe nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho toi bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho tôi bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho toi nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho tôi nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    { "phat cho toi bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát cho tôi bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "phat cho toi nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát cho tôi nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "bat cho toi nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "bật cho tôi nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "bat cho toi bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "bật cho tôi bài", CPVN_INTENT_PLAY_YTMUSIC },
    /* 3-word */
    { "cho toi nghe", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho tôi nghe", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    { "phat bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    { "bat bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "bật bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo ca khuc", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở ca khúc", CPVN_INTENT_PLAY_YTMUSIC },
    { "phat ca khuc", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát ca khúc", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe ca khuc", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe ca khúc", CPVN_INTENT_PLAY_YTMUSIC },
    { "bat ca khuc", CPVN_INTENT_PLAY_YTMUSIC },
    { "bật ca khúc", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo ban nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở bản nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "phat ban nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát bản nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe ban nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bản nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "bat ban nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "bật bản nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "tim bai hat", CPVN_INTENT_PLAY_YTMUSIC },
    { "tìm bài hát", CPVN_INTENT_PLAY_YTMUSIC },
    /* 2-word */
    { "cho nghe", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "phat bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "bat bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "bật bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "mo nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "mở nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "phat nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "bat nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "bật nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "tim bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "tìm bài", CPVN_INTENT_PLAY_YTMUSIC },
    { "tim nhac", CPVN_INTENT_PLAY_YTMUSIC },
    { "tìm nhạc", CPVN_INTENT_PLAY_YTMUSIC },
    { "hat bai", CPVN_INTENT_PLAY_YTMUSIC },
    { "hát bài", CPVN_INTENT_PLAY_YTMUSIC },
    /* 1-word unambiguous prefixes (MUST be last; exact rules like "phat tiep" run earlier; bare "mo" intentionally excluded) */
    { "phat", CPVN_INTENT_PLAY_YTMUSIC },
    { "phát", CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe", CPVN_INTENT_PLAY_YTMUSIC }
};

/* Leading filler words stripped from extracted music queries (longest-first, max 3 passes, non-empty remainder only). */
static const char *const CPVN_MUSIC_FILLERS[] = {
    "bai hat",
    "bài hát",
    "ca khuc",
    "ca khúc",
    "ca si",
    "ca sĩ",
    "giup toi",
    "giúp tôi",
    "cho toi",
    "cho tôi",
    "cua",
    "của",
    "bai",
    "bài",
    "nhac",
    "nhạc"
};

static void cpvn_clean_music_query(char *query) {
    int pass;
    for (pass = 0; pass < 3; ++pass) {
        size_t qlen = strlen(query);
        size_t start;
        size_t end;
        char norm[CPVN_MAX_QUERY_LEN];
        size_t orig_end_map[CPVN_MAX_QUERY_LEN];
        int norm_len_i;
        size_t norm_len;
        size_t f;
        int stripped = 0;

        cpvn_trim_bounds(query, qlen, &start, &end);
        if (start >= end) {
            break;
        }
        norm_len_i = cpvn_normalize_with_map(query + start, end - start, norm, orig_end_map, sizeof(norm));
        if (norm_len_i <= 0) {
            break;
        }
        norm_len = (size_t)norm_len_i;

        for (f = 0; f < sizeof(CPVN_MUSIC_FILLERS) / sizeof(CPVN_MUSIC_FILLERS[0]); ++f) {
            const char *fp = CPVN_MUSIC_FILLERS[f];
            size_t flen = strlen(fp);
            if (norm_len > flen && strncmp(norm, fp, flen) == 0 && norm[flen] == ' ') {
                size_t orig_after = orig_end_map[flen];
                size_t rem_start;
                size_t rem_end;
                if (orig_after >= (end - start)) {
                    continue;
                }
                cpvn_trim_bounds(query + start + orig_after, (end - start) - orig_after, &rem_start, &rem_end);
                if (rem_start < rem_end) {
                    size_t new_len = rem_end - rem_start;
                    memmove(query, query + start + orig_after + rem_start, new_len);
                    query[new_len] = '\0';
                    stripped = 1;
                    break;
                }
            }
        }
        if (!stripped) {
            break;
        }
    }
}

const char *cpvn_intent_name(cpvn_intent_t intent) {
    switch (intent) {
        case CPVN_INTENT_UNKNOWN:
            return "UNKNOWN";
        case CPVN_INTENT_NAVIGATE:
            return "NAVIGATE";
        case CPVN_INTENT_NAV_STOP:
            return "NAV_STOP";
        case CPVN_INTENT_PLAY_YTMUSIC:
            return "PLAY_YTMUSIC";
        case CPVN_INTENT_PLAY_YOUTUBE:
            return "PLAY_YOUTUBE";
        case CPVN_INTENT_MEDIA_PAUSE:
            return "MEDIA_PAUSE";
        case CPVN_INTENT_MEDIA_PLAY:
            return "MEDIA_PLAY";
        case CPVN_INTENT_MEDIA_NEXT:
            return "MEDIA_NEXT";
        case CPVN_INTENT_MEDIA_PREV:
            return "MEDIA_PREV";
        default:
            return "UNKNOWN";
    }
}

int cpvn_parse_command(const char *utterance, cpvn_command_t *out) {
    size_t raw_len;
    size_t start;
    size_t end;
    size_t trimmed_len;
    const char *trimmed;
    char norm[CPVN_NORM_BUF_CAP];
    size_t orig_end_map[CPVN_NORM_BUF_CAP];
    int norm_len_i;
    size_t norm_len;
    size_t i;

    if (out == NULL) {
        return -1;
    }
    out->intent = CPVN_INTENT_UNKNOWN;
    out->query[0] = '\0';

    if (utterance == NULL) {
        return -1;
    }

    raw_len = strlen(utterance);
    cpvn_trim_bounds(utterance, raw_len, &start, &end);
    if (start >= end) {
        return 0;
    }

    trimmed = utterance + start;
    trimmed_len = end - start;

    /* Cap normalized prefix inspection safely while keeping full trimmed slice */
    if (trimmed_len >= CPVN_NORM_BUF_CAP) {
        size_t cap_len = CPVN_NORM_BUF_CAP - 1;
        while (cap_len > 0 && ((unsigned char)trimmed[cap_len] & 0xC0u) == 0x80u) {
            cap_len -= 1;
        }
        norm_len_i = cpvn_normalize_with_map(trimmed, cap_len, norm, orig_end_map, CPVN_NORM_BUF_CAP);
    } else {
        norm_len_i = cpvn_normalize_with_map(trimmed, trimmed_len, norm, orig_end_map, CPVN_NORM_BUF_CAP);
    }
    if (norm_len_i <= 0) {
        return 0;
    }
    norm_len = (size_t)norm_len_i;

    /* 1. Exact commands (only valid if utterance was not truncated) */
    if (trimmed_len < CPVN_NORM_BUF_CAP) {
        size_t exact_count = sizeof(CPVN_EXACT_RULES) / sizeof(CPVN_EXACT_RULES[0]);
        for (i = 0; i < exact_count; ++i) {
            if (strcmp(norm, CPVN_EXACT_RULES[i].phrase) == 0) {
                out->intent = CPVN_EXACT_RULES[i].intent;
                return 0;
            }
        }
    }

    /* 2. Prefix commands with mandatory whitespace boundary and non-empty query */
    {
        size_t prefix_count = sizeof(CPVN_PREFIX_RULES) / sizeof(CPVN_PREFIX_RULES[0]);
        for (i = 0; i < prefix_count; ++i) {
            const char *p = CPVN_PREFIX_RULES[i].phrase;
            size_t plen = strlen(p);
            if (norm_len == plen && strcmp(norm, p) == 0) {
                /* Matched a complete command prefix with no query; do not fall through to a shorter prefix. */
                return 0;
            }
            if (norm_len > plen && strncmp(norm, p, plen) == 0 && norm[plen] == ' ') {
                size_t orig_after = orig_end_map[plen];
                size_t q_start;
                size_t q_end;
                if (orig_after >= trimmed_len) {
                    return 0;
                }
                cpvn_trim_bounds(trimmed + orig_after, trimmed_len - orig_after, &q_start, &q_end);
                if (q_start < q_end) {
                    out->intent = CPVN_PREFIX_RULES[i].intent;
                    cpvn_copy_utf8_safe(trimmed + orig_after + q_start,
                                        q_end - q_start,
                                        out->query,
                                        CPVN_MAX_QUERY_LEN);
                    if (out->intent == CPVN_INTENT_PLAY_YTMUSIC ||
                        out->intent == CPVN_INTENT_PLAY_YOUTUBE) {
                        cpvn_clean_music_query(out->query);
                    } else if (out->intent == CPVN_INTENT_NAVIGATE) {
                        char norm_q[CPVN_MAX_QUERY_LEN];
                        if (cpvn_normalize_vn_spoken_numbers(out->query, norm_q, sizeof(norm_q)) >= 0) {
                            cpvn_copy_utf8_safe(norm_q, strlen(norm_q), out->query, CPVN_MAX_QUERY_LEN);
                        }
                    }
                }
                return 0;
            }
        }
    }

    return 0;
}

static int cpvn_is_unreserved(unsigned char c) {
    if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
        return 1;
    }
    return c == '-' || c == '_' || c == '.' || c == '~';
}

int cpvn_url_encode(const char *src, char *dst, size_t dst_cap) {
    static const char HEX[] = "0123456789ABCDEF";
    size_t out_len = 0;
    const unsigned char *p;

    if (src == NULL || dst == NULL || dst_cap == 0) {
        return -1;
    }
    dst[0] = '\0';

    for (p = (const unsigned char *)src; *p != '\0'; ++p) {
        unsigned char c = *p;
        if (cpvn_is_unreserved(c)) {
            if (out_len + 1 >= dst_cap) {
                dst[0] = '\0';
                return -1;
            }
            dst[out_len++] = (char)c;
        } else {
            if (out_len + 3 >= dst_cap) {
                dst[0] = '\0';
                return -1;
            }
            dst[out_len++] = '%';
            dst[out_len++] = HEX[(c >> 4) & 0x0Fu];
            dst[out_len++] = HEX[c & 0x0Fu];
        }
    }

    dst[out_len] = '\0';
    return (int)out_len;
}

int cpvn_build_gmaps_url(const char *query, char *dst, size_t dst_cap) {
    static const char PREFIX[] = "comgooglemaps://?daddr=";
    static const char SUFFIX[] = "&directionsmode=driving";
    const size_t prefix_len = sizeof(PREFIX) - 1;
    const size_t suffix_len = sizeof(SUFFIX) - 1;
    size_t q_start;
    size_t q_end;
    size_t q_len;
    char trimmed[CPVN_MAX_QUERY_LEN];
    int enc_len;

    if (query == NULL || dst == NULL || dst_cap == 0) {
        return -1;
    }
    dst[0] = '\0';

    cpvn_trim_bounds(query, strlen(query), &q_start, &q_end);
    if (q_start >= q_end) {
        return -1;
    }
    q_len = q_end - q_start;
    if (q_len >= sizeof(trimmed)) {
        return -1;
    }
    memcpy(trimmed, query + q_start, q_len);
    trimmed[q_len] = '\0';

    if (dst_cap <= prefix_len + suffix_len) {
        return -1;
    }

    memcpy(dst, PREFIX, prefix_len);
    enc_len = cpvn_url_encode(trimmed, dst + prefix_len, dst_cap - prefix_len - suffix_len);
    if (enc_len < 0) {
        dst[0] = '\0';
        return -1;
    }
    memcpy(dst + prefix_len + (size_t)enc_len, SUFFIX, suffix_len + 1);
    return (int)(prefix_len + (size_t)enc_len + suffix_len);
}

static int cpvn_json_escape(const char *src, char *dst, size_t dst_cap) {
    static const char HEX[] = "0123456789abcdef";
    size_t out_len = 0;
    const unsigned char *p;

    if (src == NULL || dst == NULL || dst_cap == 0) {
        return -1;
    }
    dst[0] = '\0';

    for (p = (const unsigned char *)src; *p != '\0'; ++p) {
        unsigned char c = *p;
        const char *esc = NULL;
        char ubuf[7];

        switch (c) {
            case '"':
                esc = "\\\"";
                break;
            case '\\':
                esc = "\\\\";
                break;
            case '\b':
                esc = "\\b";
                break;
            case '\f':
                esc = "\\f";
                break;
            case '\n':
                esc = "\\n";
                break;
            case '\r':
                esc = "\\r";
                break;
            case '\t':
                esc = "\\t";
                break;
            default:
                if (c < 0x20u) {
                    ubuf[0] = '\\';
                    ubuf[1] = 'u';
                    ubuf[2] = '0';
                    ubuf[3] = '0';
                    ubuf[4] = HEX[(c >> 4) & 0x0Fu];
                    ubuf[5] = HEX[c & 0x0Fu];
                    ubuf[6] = '\0';
                    esc = ubuf;
                }
                break;
        }

        if (esc != NULL) {
            size_t elen = strlen(esc);
            if (out_len + elen >= dst_cap) {
                dst[0] = '\0';
                return -1;
            }
            memcpy(dst + out_len, esc, elen);
            out_len += elen;
        } else {
            if (out_len + 1 >= dst_cap) {
                dst[0] = '\0';
                return -1;
            }
            dst[out_len++] = (char)c;
        }
    }

    dst[out_len] = '\0';
    return (int)out_len;
}

int cpvn_build_ytm_search_body(const char *query, int songs_only, char *dst, size_t dst_cap) {
    size_t q_start;
    size_t q_end;
    size_t q_len;
    char trimmed[CPVN_MAX_QUERY_LEN];
    char escaped[CPVN_MAX_QUERY_LEN * 2];
    int n;

    if (query == NULL || dst == NULL || dst_cap == 0) {
        return -1;
    }
    dst[0] = '\0';

    cpvn_trim_bounds(query, strlen(query), &q_start, &q_end);
    if (q_start >= q_end) {
        return -1;
    }
    q_len = q_end - q_start;
    if (q_len >= sizeof(trimmed)) {
        return -1;
    }
    memcpy(trimmed, query + q_start, q_len);
    trimmed[q_len] = '\0';

    if (cpvn_json_escape(trimmed, escaped, sizeof(escaped)) < 0) {
        return -1;
    }

    if (songs_only != 0) {
        n = snprintf(dst,
                     dst_cap,
                     "{\"context\":{\"client\":{\"clientName\":\"WEB_REMIX\","
                     "\"clientVersion\":\"%s\",\"hl\":\"vi\",\"gl\":\"VN\"}},"
                     "\"query\":\"%s\",\"params\":\"%s\"}",
                     CPVN_YTM_CLIENT_VERSION,
                     escaped,
                     CPVN_YTM_SONGS_PARAMS);
    } else {
        n = snprintf(dst,
                     dst_cap,
                     "{\"context\":{\"client\":{\"clientName\":\"WEB_REMIX\","
                     "\"clientVersion\":\"%s\",\"hl\":\"vi\",\"gl\":\"VN\"}},"
                     "\"query\":\"%s\"}",
                     CPVN_YTM_CLIENT_VERSION,
                     escaped);
    }

    if (n < 0 || (size_t)n >= dst_cap) {
        dst[0] = '\0';
        return -1;
    }
    return n;
}

static int cpvn_is_valid_video_id_char(unsigned char c) {
    return (c >= 'A' && c <= 'Z') ||
           (c >= 'a' && c <= 'z') ||
           (c >= '0' && c <= '9') ||
           c == '_' || c == '-';
}

static int cpvn_is_valid_video_id(const char *id) {
    size_t i;
    if (id == NULL) {
        return 0;
    }
    for (i = 0; i < CPVN_VIDEO_ID_LEN; ++i) {
        if (id[i] == '\0' || !cpvn_is_valid_video_id_char((unsigned char)id[i])) {
            return 0;
        }
    }
    return id[CPVN_VIDEO_ID_LEN] == '\0';
}

int cpvn_extract_first_video_id(const char *json, char *video_id_out, size_t cap) {
    static const char KEY[] = "\"videoId\"";
    const char *p;

    if (json == NULL || video_id_out == NULL || cap < CPVN_VIDEO_ID_LEN + 1) {
        return -1;
    }
    video_id_out[0] = '\0';

    p = json;
    while ((p = strstr(p, KEY)) != NULL) {
        const char *q = p + (sizeof(KEY) - 1);
        size_t i;
        int ok = 1;

        while (cpvn_is_ascii_space((unsigned char)*q)) {
            q++;
        }
        if (*q != ':') {
            p += sizeof(KEY) - 1;
            continue;
        }
        q++;
        while (cpvn_is_ascii_space((unsigned char)*q)) {
            q++;
        }
        if (*q != '"') {
            p = q;
            continue;
        }
        q++;

        for (i = 0; i < CPVN_VIDEO_ID_LEN; ++i) {
            if (q[i] == '\0' || !cpvn_is_valid_video_id_char((unsigned char)q[i])) {
                ok = 0;
                break;
            }
        }
        if (ok && q[CPVN_VIDEO_ID_LEN] == '"') {
            memcpy(video_id_out, q, CPVN_VIDEO_ID_LEN);
            video_id_out[CPVN_VIDEO_ID_LEN] = '\0';
            return 0;
        }

        p = q;
    }

    return -1;
}

/* ---- Vietnamese spoken-number normalizer (pure C99, zero heap) ---- */

#define CPVN_TOK_LOW_CAP 64

typedef struct {
    size_t start;
    size_t end;
    char low[CPVN_TOK_LOW_CAP];
    int is_upper_start;
    int low_ok;
} cpvn_tok_t;

static int cpvn_is_ascii_alnum(unsigned char c) {
    return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z');
}

static int cpvn_is_ascii_digit(unsigned char c) {
    return c >= '0' && c <= '9';
}

static int cpvn_is_word_delim(const unsigned char *p, size_t rem, size_t *step_out) {
    if (rem == 0) {
        return 1;
    }
    if (p[0] < 0x80u) {
        if (!cpvn_is_ascii_alnum(p[0])) {
            if (step_out) *step_out = 1;
            return 1;
        }
        return 0;
    }
    if (rem >= 2 && p[0] == 0xC2 && p[1] == 0xA0) {
        if (step_out) *step_out = 2;
        return 1;
    }
    if (rem >= 3 && p[0] == 0xE2 && p[1] == 0x80) {
        if (p[2] == 0x93 || p[2] == 0x94 || (p[2] >= 0x98 && p[2] <= 0x9D) || p[2] == 0xA6) {
            if (step_out) *step_out = 3;
            return 1;
        }
    }
    return 0;
}

static int cpvn_next_tok(const char *src, size_t len, size_t from, cpvn_tok_t *tok) {
    const unsigned char *u = (const unsigned char *)src;
    size_t pos = from;
    size_t low_len = 0;
    int first = 1;

    while (pos < len) {
        size_t dstep = 0;
        if (cpvn_is_word_delim(u + pos, len - pos, &dstep)) {
            pos += dstep;
        } else {
            break;
        }
    }
    if (pos >= len) {
        return 0;
    }

    tok->start = pos;
    tok->low_ok = 1;
    tok->is_upper_start = 0;

    while (pos < len) {
        size_t dstep = 0;
        unsigned char tmp[4];
        size_t cstep;
        if (cpvn_is_word_delim(u + pos, len - pos, &dstep)) {
            break;
        }
        cstep = cpvn_utf8_tolower_one(u + pos, len - pos, tmp);
        if (cstep == 0) {
            break;
        }
        if (first) {
            if (memcmp(u + pos, tmp, cstep) != 0) {
                tok->is_upper_start = 1;
            }
            first = 0;
        }
        if (tok->low_ok && low_len + cstep < CPVN_TOK_LOW_CAP) {
            memcpy(tok->low + low_len, tmp, cstep);
            low_len += cstep;
        } else {
            tok->low_ok = 0;
        }
        pos += cstep;
    }

    tok->end = pos;
    if (tok->low_ok) {
        tok->low[low_len] = '\0';
    } else {
        tok->low[0] = '\0';
    }
    return 1;
}

static int cpvn_is_ws_only_gap(const char *src, size_t from, size_t to) {
    const unsigned char *u = (const unsigned char *)src;
    size_t pos = from;
    while (pos < to) {
        size_t ws = cpvn_ws_token_len(u + pos, to - pos);
        if (ws == 0) {
            return 0;
        }
        pos += ws;
    }
    return 1;
}

static int cpvn_parse_arabic_uint(const cpvn_tok_t *t, unsigned int *val_out, size_t *digits_out) {
    size_t i;
    unsigned int v = 0;
    if (!t->low_ok || t->low[0] == '\0') {
        return 0;
    }
    for (i = 0; t->low[i] != '\0'; ++i) {
        if (!cpvn_is_ascii_digit((unsigned char)t->low[i])) {
            return 0;
        }
        if (i >= 6) {
            return 0;
        }
        v = v * 10u + (unsigned int)(t->low[i] - '0');
    }
    if (val_out) *val_out = v;
    if (digits_out) *digits_out = i;
    return 1;
}

static int cpvn_is_arabic_digits(const cpvn_tok_t *t) {
    return cpvn_parse_arabic_uint(t, NULL, NULL);
}

static int cpvn_parse_single_digit_word(const cpvn_tok_t *t, int allow_zero, int allow_variants, int *d_out) {
    const char *s;
    if (!t->low_ok || t->low[0] == '\0') {
        return 0;
    }
    s = t->low;
    if (s[1] == '\0' && cpvn_is_ascii_digit((unsigned char)s[0])) {
        int d = (int)(s[0] - '0');
        if (d == 0 && !allow_zero) return 0;
        *d_out = d;
        return 1;
    }
    if (allow_zero && (strcmp(s, "khong") == 0 || strcmp(s, "không") == 0)) { *d_out = 0; return 1; }
    if (strcmp(s, "mot") == 0 || strcmp(s, "một") == 0) { *d_out = 1; return 1; }
    if (allow_variants && strcmp(s, "mốt") == 0) { *d_out = 1; return 1; }
    if (strcmp(s, "hai") == 0) { *d_out = 2; return 1; }
    if (strcmp(s, "ba") == 0) { *d_out = 3; return 1; }
    if (strcmp(s, "bon") == 0 || strcmp(s, "bốn") == 0) { *d_out = 4; return 1; }
    if (allow_variants && (strcmp(s, "tu") == 0 || strcmp(s, "tư") == 0)) { *d_out = 4; return 1; }
    if (strcmp(s, "nam") == 0 || strcmp(s, "năm") == 0) { *d_out = 5; return 1; }
    if (allow_variants && (strcmp(s, "lam") == 0 || strcmp(s, "lăm") == 0)) { *d_out = 5; return 1; }
    if (strcmp(s, "sau") == 0 || strcmp(s, "sáu") == 0) { *d_out = 6; return 1; }
    if (strcmp(s, "bay") == 0 || strcmp(s, "bảy") == 0 || strcmp(s, "bẩy") == 0) { *d_out = 7; return 1; }
    if (strcmp(s, "tam") == 0 || strcmp(s, "tám") == 0) { *d_out = 8; return 1; }
    if (strcmp(s, "chin") == 0 || strcmp(s, "chín") == 0) { *d_out = 9; return 1; }
    return 0;
}

static int cpvn_is_linh_le(const cpvn_tok_t *t) {
    if (!t->low_ok) return 0;
    return strcmp(t->low, "linh") == 0 || strcmp(t->low, "le") == 0 || strcmp(t->low, "lẻ") == 0;
}

static int cpvn_is_tram(const cpvn_tok_t *t) {
    if (!t->low_ok) return 0;
    return strcmp(t->low, "tram") == 0 || strcmp(t->low, "trăm") == 0;
}

static int cpvn_is_nghin_ngan(const cpvn_tok_t *t) {
    if (!t->low_ok) return 0;
    return strcmp(t->low, "nghin") == 0 || strcmp(t->low, "nghìn") == 0 ||
           strcmp(t->low, "ngan") == 0 || strcmp(t->low, "ngàn") == 0;
}

static int cpvn_is_muoi_tens(const cpvn_tok_t *t) {
    if (!t->low_ok) return 0;
    return strcmp(t->low, "mươi") == 0 || strcmp(t->low, "muoi") == 0;
}

static int cpvn_is_muoi_ten(const cpvn_tok_t *t) {
    if (!t->low_ok) return 0;
    return strcmp(t->low, "mười") == 0 || strcmp(t->low, "muoi") == 0;
}

static int cpvn_is_ruoi(const cpvn_tok_t *t) {
    if (!t->low_ok) return 0;
    return strcmp(t->low, "ruoi") == 0 || strcmp(t->low, "rưỡi") == 0;
}

static int cpvn_is_single_addr_kw(const cpvn_tok_t *t) {
    const char *s;
    if (!t->low_ok) return 0;
    s = t->low;
    return strcmp(s, "so") == 0 || strcmp(s, "số") == 0 ||
           strcmp(s, "ngo") == 0 || strcmp(s, "ngõ") == 0 ||
           strcmp(s, "ngach") == 0 || strcmp(s, "ngách") == 0 ||
           strcmp(s, "hem") == 0 || strcmp(s, "hẻm") == 0 ||
           strcmp(s, "kiet") == 0 || strcmp(s, "kiệt") == 0 ||
           strcmp(s, "lo") == 0 || strcmp(s, "lô") == 0 ||
           strcmp(s, "to") == 0 || strcmp(s, "tổ") == 0 ||
           strcmp(s, "tang") == 0 || strcmp(s, "tầng") == 0 ||
           strcmp(s, "phong") == 0 || strcmp(s, "phòng") == 0 ||
           strcmp(s, "km") == 0 || strcmp(s, "ql") == 0 || strcmp(s, "tl") == 0;
}

static int cpvn_is_pair_addr_kw(const cpvn_tok_t *prev, const cpvn_tok_t *cur) {
    if (!prev->low_ok || !cur->low_ok) return 0;
    return (strcmp(prev->low, "quoc") == 0 && strcmp(cur->low, "lo") == 0) ||
           (strcmp(prev->low, "quốc") == 0 && strcmp(cur->low, "lộ") == 0) ||
           (strcmp(prev->low, "tinh") == 0 && strcmp(cur->low, "lo") == 0) ||
           (strcmp(prev->low, "tỉnh") == 0 && strcmp(cur->low, "lộ") == 0);
}

static int cpvn_is_slash_single(const cpvn_tok_t *t) {
    if (!t->low_ok) return 0;
    return strcmp(t->low, "xuyet") == 0 || strcmp(t->low, "xuyệt") == 0 ||
           strcmp(t->low, "xet") == 0 || strcmp(t->low, "xẹt") == 0 ||
           strcmp(t->low, "set") == 0 || strcmp(t->low, "sẹt") == 0;
}

static int cpvn_is_slash_pair(const cpvn_tok_t *a, const cpvn_tok_t *b) {
    if (!a->low_ok || !b->low_ok) return 0;
    return (strcmp(a->low, "gach") == 0 && strcmp(b->low, "cheo") == 0) ||
           (strcmp(a->low, "gạch") == 0 && strcmp(b->low, "chéo") == 0);
}

static int cpvn_tok_is_unambig_unit_variant(const cpvn_tok_t *t) {
    if (!t->low_ok) return 0;
    return strcmp(t->low, "lam") == 0 || strcmp(t->low, "lăm") == 0 ||
           strcmp(t->low, "mốt") == 0 || strcmp(t->low, "tu") == 0 || strcmp(t->low, "tư") == 0 ||
           strcmp(t->low, "khong") == 0 || strcmp(t->low, "không") == 0;
}

static int cpvn_tok_next_ws(const char *src, size_t len, const cpvn_tok_t *cur, cpvn_tok_t *nxt) {
    if (!cpvn_next_tok(src, len, cur->end, nxt)) {
        return 0;
    }
    return cpvn_is_ws_only_gap(src, cur->end, nxt->start);
}

/* Try parsing <2..9> muoi [1..9] or muoi <1..9> starting at t0. */
static int cpvn_try_tens_or_teen(const char *src,
                                 size_t len,
                                 const cpvn_tok_t *t0,
                                 unsigned int *val_out,
                                 size_t *end_out) {
    cpvn_tok_t t1;
    cpvn_tok_t t2;
    int d0 = 0;
    int d1 = 0;

    /* <2..9> mươi [1..9/mốt/lăm/tư] */
    if (cpvn_parse_single_digit_word(t0, 0, 0, &d0) && d0 >= 2 && d0 <= 9) {
        if (cpvn_tok_next_ws(src, len, t0, &t1) && cpvn_is_muoi_tens(&t1)) {
            unsigned int val = (unsigned int)(d0 * 10);
            size_t end_pos = t1.end;
            if (cpvn_tok_next_ws(src, len, &t1, &t2) &&
                cpvn_parse_single_digit_word(&t2, 0, 1, &d1) && d1 >= 1 && d1 <= 9) {
                val += (unsigned int)d1;
                end_pos = t2.end;
            }
            *val_out = val;
            *end_out = end_pos;
            return 1;
        }
    }

    /* mười <1..9/mốt/lăm/tư> (11..19) */
    if (cpvn_is_muoi_ten(t0)) {
        if (cpvn_tok_next_ws(src, len, t0, &t1) &&
            cpvn_parse_single_digit_word(&t1, 0, 1, &d1) && d1 >= 1 && d1 <= 9) {
            *val_out = (unsigned int)(10 + d1);
            *end_out = t1.end;
            return 1;
        }
    }

    return 0;
}

/* Try parsing hundreds starting at t0 (allow_zero_h != 0 allows 'khong tram ...' after thousands). */
static int cpvn_try_hundreds(const char *src,
                             size_t len,
                             const cpvn_tok_t *t0,
                             int allow_zero_h,
                             unsigned int *val_out,
                             size_t *end_out) {
    cpvn_tok_t t1;
    cpvn_tok_t t2;
    cpvn_tok_t t3;
    int h = 0;
    int u = 0;

    if (!cpvn_parse_single_digit_word(t0, allow_zero_h, 0, &h) || h < (allow_zero_h ? 0 : 1) || h > 9) {
        return 0;
    }
    if (!cpvn_tok_next_ws(src, len, t0, &t1)) {
        return 0;
    }

    /* Case A: <H> trăm [...] */
    if (cpvn_is_tram(&t1)) {
        unsigned int base = (unsigned int)(h * 100);
        size_t end_pos = t1.end;
        if (cpvn_tok_next_ws(src, len, &t1, &t2)) {
            unsigned int sub = 0;
            size_t sub_end = 0;
            size_t a_digits = 0;
            if (cpvn_is_ruoi(&t2)) {
                *val_out = base + 50u;
                *end_out = t2.end;
                return 1;
            }
            if (cpvn_is_linh_le(&t2) &&
                cpvn_tok_next_ws(src, len, &t2, &t3) &&
                cpvn_parse_single_digit_word(&t3, 0, 1, &u) && u >= 1 && u <= 9) {
                *val_out = base + (unsigned int)u;
                *end_out = t3.end;
                return 1;
            }
            if (cpvn_parse_arabic_uint(&t2, &sub, &a_digits) && a_digits >= 1 && a_digits <= 2 && sub <= 99u) {
                *val_out = base + sub;
                *end_out = t2.end;
                return 1;
            }
            if (cpvn_try_tens_or_teen(src, len, &t2, &sub, &sub_end)) {
                *val_out = base + sub;
                *end_out = sub_end;
                return 1;
            }
            if (cpvn_is_muoi_ten(&t2)) {
                *val_out = base + 10u;
                *end_out = t2.end;
                return 1;
            }
            /* Compact tens+units after 'trăm': e.g. 'một trăm hai lăm' -> 125 */
            if (cpvn_parse_single_digit_word(&t2, 0, 0, &u) && u >= 2 && u <= 9 &&
                cpvn_tok_next_ws(src, len, &t2, &t3)) {
                int u2 = 0;
                if (cpvn_parse_single_digit_word(&t3, 0, 1, &u2) && u2 >= 1 && u2 <= 9 &&
                    (!t3.is_upper_start || cpvn_tok_is_unambig_unit_variant(&t3))) {
                    *val_out = base + (unsigned int)(u * 10 + u2);
                    *end_out = t3.end;
                    return 1;
                }
            }
        }
        /* Reject bare 'không trăm' without tail */
        if (h == 0 && end_pos == t1.end) {
            return 0;
        }
        *val_out = base;
        *end_out = end_pos;
        return 1;
    }

    /* Case B: <1..9> (linh|le|lẻ) <1..9> */
    if (h >= 1 && cpvn_is_linh_le(&t1) &&
        cpvn_tok_next_ws(src, len, &t1, &t2) &&
        cpvn_parse_single_digit_word(&t2, 0, 1, &u) && u >= 1 && u <= 9) {
        *val_out = (unsigned int)(h * 100 + u);
        *end_out = t2.end;
        return 1;
    }

    return 0;
}

/* Try parsing <1..9> (nghin|ngan) [hundreds|linh/le u|arabic|tens/teen|ruoi]. */
static int cpvn_try_thousands(const char *src,
                              size_t len,
                              const cpvn_tok_t *t0,
                              unsigned int *val_out,
                              size_t *end_out) {
    cpvn_tok_t t1;
    cpvn_tok_t t2;
    cpvn_tok_t t3;
    int k = 0;
    unsigned int base;
    size_t end_pos;

    if (!cpvn_parse_single_digit_word(t0, 0, 0, &k) || k < 1 || k > 9) {
        return 0;
    }
    if (!cpvn_tok_next_ws(src, len, t0, &t1) || !cpvn_is_nghin_ngan(&t1)) {
        return 0;
    }

    base = (unsigned int)(k * 1000);
    end_pos = t1.end;
    if (cpvn_tok_next_ws(src, len, &t1, &t2)) {
        unsigned int sub = 0;
        size_t sub_end = 0;
        size_t a_digits = 0;
        int u = 0;

        if (cpvn_is_ruoi(&t2)) {
            *val_out = base + 500u;
            *end_out = t2.end;
            return 1;
        }
        if (cpvn_try_hundreds(src, len, &t2, 1, &sub, &sub_end)) {
            *val_out = base + sub;
            *end_out = sub_end;
            return 1;
        }
        if (cpvn_is_linh_le(&t2) &&
            cpvn_tok_next_ws(src, len, &t2, &t3) &&
            cpvn_parse_single_digit_word(&t3, 0, 1, &u) && u >= 1 && u <= 9) {
            *val_out = base + (unsigned int)u;
            *end_out = t3.end;
            return 1;
        }
        if (cpvn_parse_arabic_uint(&t2, &sub, &a_digits) && a_digits >= 1 && a_digits <= 3 && sub <= 999u) {
            *val_out = base + sub;
            *end_out = t2.end;
            return 1;
        }
        if (cpvn_try_tens_or_teen(src, len, &t2, &sub, &sub_end)) {
            *val_out = base + sub;
            *end_out = sub_end;
            return 1;
        }
        if (cpvn_is_muoi_ten(&t2)) {
            *val_out = base + 10u;
            *end_out = t2.end;
            return 1;
        }
    }
    *val_out = base;
    *end_out = end_pos;
    return 1;
}

static int cpvn_buf_append(char *dst, size_t dst_cap, size_t *out_len, const char *s, size_t n) {
    if (*out_len + n >= dst_cap) {
        dst[0] = '\0';
        return -1;
    }
    if (n > 0) {
        memcpy(dst + *out_len, s, n);
        *out_len += n;
    }
    dst[*out_len] = '\0';
    return 0;
}

int cpvn_normalize_vn_spoken_numbers(const char *src, char *dst, size_t dst_cap) {
    char pass1[CPVN_NORM_BUF_CAP];
    size_t src_len;
    size_t pos = 0;
    size_t out1 = 0;
    size_t out2 = 0;
    int has_prev = 0;
    cpvn_tok_t prev_tok;
    int after_addr = 0;
    int prev_was_num = 0;
    int after_slash_num = 0;
    cpvn_tok_t cur;

    if (src == NULL || dst == NULL || dst_cap == 0) {
        return -1;
    }
    dst[0] = '\0';
    src_len = strlen(src);
    if (src_len == 0) {
        return 0;
    }
    if (src_len >= sizeof(pass1)) {
        return -1;
    }
    pass1[0] = '\0';
    memset(&prev_tok, 0, sizeof(prev_tok));

    /* Pass 1: convert spoken number compounds and context-gated address numbers */
    while (cpvn_next_tok(src, src_len, pos, &cur)) {
        int ws_gap = (pos == 0) ? 1 : cpvn_is_ws_only_gap(src, pos, cur.start);
        unsigned int val = 0;
        size_t match_end = 0;
        char nbuf[32];
        int nlen;

        if (!ws_gap) {
            after_addr = 0;
            after_slash_num = 0;
            prev_was_num = 0;
        }

        /* Copy intervening whitespace/punctuation verbatim */
        if (cpvn_buf_append(pass1, sizeof(pass1), &out1, src + pos, cur.start - pos) < 0) {
            dst[0] = '\0';
            return -1;
        }

        if (cpvn_try_thousands(src, src_len, &cur, &val, &match_end) ||
            cpvn_try_hundreds(src, src_len, &cur, 0, &val, &match_end) ||
            cpvn_try_tens_or_teen(src, src_len, &cur, &val, &match_end)) {
            nlen = snprintf(nbuf, sizeof(nbuf), "%u", val);
            if (nlen <= 0 || cpvn_buf_append(pass1, sizeof(pass1), &out1, nbuf, (size_t)nlen) < 0) {
                dst[0] = '\0';
                return -1;
            }
            pos = match_end;
            after_addr = 0;
            after_slash_num = 0;
            prev_was_num = 1;
            has_prev = 0;
            continue;
        }

        if (after_addr || after_slash_num) {
            /* Digit-by-digit / compact sequence (e.g. 'một không năm' -> '105', '1 không 5' -> '105', 'hai lăm' -> '25') */
            int d0 = 0;
            if (cpvn_parse_single_digit_word(&cur, 1, after_addr ? 1 : 0, &d0)) {
                char digits[16];
                size_t dcnt = 0;
                int has_word = !cpvn_is_arabic_digits(&cur);
                size_t seq_end = cur.end;
                cpvn_tok_t scan = cur;
                cpvn_tok_t nxt;
                int guard_proper_first = 0;

                if (has_word && cur.is_upper_start && !cpvn_tok_is_unambig_unit_variant(&cur)) {
                    if (cpvn_tok_next_ws(src, src_len, &cur, &nxt) && nxt.is_upper_start) {
                        guard_proper_first = 1;
                    }
                }

                if (!guard_proper_first) {
                    digits[dcnt++] = (char)('0' + d0);
                    while (dcnt + 1 < sizeof(digits) && cpvn_tok_next_ws(src, src_len, &scan, &nxt)) {
                        int dn = 0;
                        int is_ar = cpvn_is_arabic_digits(&nxt);
                        if (!is_ar && nxt.is_upper_start && !cpvn_tok_is_unambig_unit_variant(&nxt)) {
                            break;
                        }
                        if (!cpvn_parse_single_digit_word(&nxt, 1, 1, &dn)) {
                            break;
                        }
                        digits[dcnt++] = (char)('0' + dn);
                        if (!is_ar) {
                            has_word = 1;
                        }
                        seq_end = nxt.end;
                        scan = nxt;
                    }
                    if (has_word && dcnt >= 1) {
                        digits[dcnt] = '\0';
                        if (cpvn_buf_append(pass1, sizeof(pass1), &out1, digits, dcnt) < 0) {
                            dst[0] = '\0';
                            return -1;
                        }
                        pos = seq_end;
                        after_addr = 0;
                        after_slash_num = 0;
                        prev_was_num = 1;
                        has_prev = 0;
                        continue;
                    }
                }
            }

            /* Bare 'mười' / 'muoi' after address keyword -> '10' */
            if (cpvn_is_muoi_ten(&cur)) {
                if (cpvn_buf_append(pass1, sizeof(pass1), &out1, "10", 2) < 0) {
                    dst[0] = '\0';
                    return -1;
                }
                pos = cur.end;
                after_addr = 0;
                after_slash_num = 0;
                prev_was_num = 1;
                has_prev = 0;
                continue;
            }
        }

        /* Copy token verbatim */
        if (cpvn_buf_append(pass1, sizeof(pass1), &out1, src + cur.start, cur.end - cur.start) < 0) {
            dst[0] = '\0';
            return -1;
        }

        /* Update state flags for next token */
        if (prev_was_num && ws_gap) {
            cpvn_tok_t nxt;
            if (cpvn_is_slash_single(&cur)) {
                after_slash_num = 1;
                after_addr = 0;
                prev_was_num = 0;
                has_prev = 1;
                prev_tok = cur;
                pos = cur.end;
                continue;
            }
            if (has_prev && cpvn_is_slash_pair(&prev_tok, &cur)) {
                after_slash_num = 1;
                after_addr = 0;
                prev_was_num = 0;
                has_prev = 1;
                prev_tok = cur;
                pos = cur.end;
                continue;
            }
            if (cpvn_tok_next_ws(src, src_len, &cur, &nxt) && cpvn_is_slash_pair(&cur, &nxt)) {
                /* Keep prev_was_num alive across first word of 'gạch chéo' */
                after_slash_num = 0;
                after_addr = 0;
                prev_was_num = 1;
                has_prev = 1;
                prev_tok = cur;
                pos = cur.end;
                continue;
            }
        }

        after_addr = (cpvn_is_single_addr_kw(&cur) || (has_prev && ws_gap && cpvn_is_pair_addr_kw(&prev_tok, &cur)));
        after_slash_num = 0;
        prev_was_num = cpvn_is_arabic_digits(&cur);
        prev_tok = cur;
        has_prev = 1;
        pos = cur.end;
    }

    /* Trailing whitespace/punctuation */
    if (cpvn_buf_append(pass1, sizeof(pass1), &out1, src + pos, src_len - pos) < 0) {
        dst[0] = '\0';
        return -1;
    }

    /* Pass 2: collapse '<digits> (xuyệt|xuyet|xẹt|xet|sẹt|set|gạch chéo|gach cheo) <digits>' -> '<digits>/<digits>' */
    pos = 0;
    while (cpvn_next_tok(pass1, out1, pos, &cur)) {
        if (cpvn_buf_append(dst, dst_cap, &out2, pass1 + pos, cur.start - pos) < 0) {
            return -1;
        }
        if (cpvn_buf_append(dst, dst_cap, &out2, pass1 + cur.start, cur.end - cur.start) < 0) {
            return -1;
        }
        pos = cur.end;

        while (cpvn_is_arabic_digits(&cur)) {
            cpvn_tok_t s1;
            cpvn_tok_t s2;
            cpvn_tok_t rhs;
            if (cpvn_tok_next_ws(pass1, out1, &cur, &s1)) {
                if (cpvn_is_slash_single(&s1) &&
                    cpvn_tok_next_ws(pass1, out1, &s1, &rhs) &&
                    cpvn_is_arabic_digits(&rhs)) {
                    if (cpvn_buf_append(dst, dst_cap, &out2, "/", 1) < 0 ||
                        cpvn_buf_append(dst, dst_cap, &out2, pass1 + rhs.start, rhs.end - rhs.start) < 0) {
                        return -1;
                    }
                    pos = rhs.end;
                    cur = rhs;
                    continue;
                }
                if (cpvn_tok_next_ws(pass1, out1, &s1, &s2) &&
                    cpvn_is_slash_pair(&s1, &s2) &&
                    cpvn_tok_next_ws(pass1, out1, &s2, &rhs) &&
                    cpvn_is_arabic_digits(&rhs)) {
                    if (cpvn_buf_append(dst, dst_cap, &out2, "/", 1) < 0 ||
                        cpvn_buf_append(dst, dst_cap, &out2, pass1 + rhs.start, rhs.end - rhs.start) < 0) {
                        return -1;
                    }
                    pos = rhs.end;
                    cur = rhs;
                    continue;
                }
            }
            break;
        }
    }
    if (cpvn_buf_append(dst, dst_cap, &out2, pass1 + pos, out1 - pos) < 0) {
        return -1;
    }

    return (int)out2;
}

static int cpvn_build_watch_url(const char *scheme, const char *host, const char *video_id, char *dst, size_t dst_cap) {
    int n;
    if (video_id == NULL || dst == NULL || dst_cap == 0) {
        return -1;
    }
    dst[0] = '\0';
    if (!cpvn_is_valid_video_id(video_id)) {
        return -1;
    }
    if (host != NULL && host[0] != '\0') {
        n = snprintf(dst, dst_cap, "%s://%s/watch?v=%s", scheme, host, video_id);
    } else {
        n = snprintf(dst, dst_cap, "%s://watch?v=%s", scheme, video_id);
    }
    if (n < 0 || (size_t)n >= dst_cap) {
        dst[0] = '\0';
        return -1;
    }
    return n;
}

int cpvn_build_ytm_watch_url(const char *video_id, char *dst, size_t dst_cap) {
    return cpvn_build_watch_url("youtubemusic", "music.youtube.com", video_id, dst, dst_cap);
}

int cpvn_build_ytm_applink_url(const char *video_id,
                               int use_vnd_scheme,
                               int include_radio_list,
                               char *dst,
                               size_t dst_cap) {
    const char *scheme = (use_vnd_scheme != 0) ? "vnd.youtube.music" : "youtubemusic";
    int n;
    if (video_id == NULL || dst == NULL || dst_cap == 0) {
        return -1;
    }
    dst[0] = '\0';
    if (!cpvn_is_valid_video_id(video_id)) {
        return -1;
    }
    if (include_radio_list != 0) {
        n = snprintf(dst,
                     dst_cap,
                     "%s://music.youtube.com/watch?v=%s&list=RDAMVM%s&feature=applinks",
                     scheme,
                     video_id,
                     video_id);
    } else {
        n = snprintf(dst,
                     dst_cap,
                     "%s://music.youtube.com/watch?v=%s&feature=applinks",
                     scheme,
                     video_id);
    }
    if (n < 0 || (size_t)n >= dst_cap) {
        dst[0] = '\0';
        return -1;
    }
    return n;
}

int cpvn_build_yt_watch_url(const char *video_id, char *dst, size_t dst_cap) {
    return cpvn_build_watch_url("youtube", NULL, video_id, dst, dst_cap);
}

int cpvn_build_yt_applink_url(const char *video_id,
                              int use_vnd_scheme,
                              char *dst,
                              size_t dst_cap) {
    int n;
    if (video_id == NULL || dst == NULL || dst_cap == 0) {
        return -1;
    }
    dst[0] = '\0';
    if (!cpvn_is_valid_video_id(video_id)) {
        return -1;
    }
    if (use_vnd_scheme != 0) {
        n = snprintf(dst,
                     dst_cap,
                     "vnd.youtube://www.youtube.com/watch?v=%s&feature=applinks",
                     video_id);
    } else {
        n = snprintf(dst, dst_cap, "youtube://watch?v=%s", video_id);
    }
    if (n < 0 || (size_t)n >= dst_cap) {
        dst[0] = '\0';
        return -1;
    }
    return n;
}
