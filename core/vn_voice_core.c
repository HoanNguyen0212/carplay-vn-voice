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
    /* YouTube Music song/music prefixes (note: bare "bat nhac" stays MEDIA_PLAY via exact rules) */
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
    { "bật nhạc", CPVN_INTENT_PLAY_YTMUSIC }
};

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

static int cpvn_build_watch_url(const char *scheme, const char *video_id, char *dst, size_t dst_cap) {
    int n;
    if (video_id == NULL || dst == NULL || dst_cap == 0) {
        return -1;
    }
    dst[0] = '\0';
    if (!cpvn_is_valid_video_id(video_id)) {
        return -1;
    }
    n = snprintf(dst, dst_cap, "%s://watch?v=%s", scheme, video_id);
    if (n < 0 || (size_t)n >= dst_cap) {
        dst[0] = '\0';
        return -1;
    }
    return n;
}

int cpvn_build_ytm_watch_url(const char *video_id, char *dst, size_t dst_cap) {
    return cpvn_build_watch_url("youtubemusic", video_id, dst, dst_cap);
}

int cpvn_build_yt_watch_url(const char *video_id, char *dst, size_t dst_cap) {
    return cpvn_build_watch_url("youtube", video_id, dst, dst_cap);
}
