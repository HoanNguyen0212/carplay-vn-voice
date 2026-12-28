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

typedef struct {
    const char *phrase;
    const char *key;
    int allow_xem;
    int allow_kiem_tra;
} cpvn_app_alias_t;

typedef struct {
    const char *phrase;
    int ends_with_nhac;
    cpvn_intent_t intent;
} cpvn_prefix_rule_t;

static int cpvn_parse_vn_number_0_100(const char *norm, int *val_out);

/* Leading conversational/polite wrappers (longest-first, iterative up to 4 passes). */
static const char *const CPVN_LEADING_WRAPPERS[] = {
    "xin chao em", "xin chào em",
    "cho anh biet", "cho anh biết",
    "cho toi biet", "cho tôi biết",
    "cho minh biet", "cho mình biết",
    "anh can biet", "anh cần biết",
    "toi can biet", "tôi cần biết",
    "minh can biet", "mình cần biết",
    "anh muon biet", "anh muốn biết",
    "toi muon biet", "tôi muốn biết",
    "minh muon biet", "mình muốn biết",
    "tro ly oi", "trợ lý ơi",
    "chao em", "chào em",
    "gium minh", "giùm mình",
    "giup minh", "giúp mình",
    "minh muon", "mình muốn",
    "xin chao", "xin chào",
    "vui long", "vui lòng",
    "gium anh", "giùm anh",
    "gium toi", "giùm tôi",
    "giup anh", "giúp anh",
    "giup toi", "giúp tôi",
    "anh muon", "anh muốn",
    "toi muon", "tôi muốn",
    "minh can", "mình cần",
    "mina oi", "mina ơi",
    "em muon", "em muốn",
    "anh can", "anh cần",
    "toi can", "tôi cần",
    "cho minh", "cho mình",
    "chi oi", "chị ơi",
    "ban oi", "bạn ơi",
    "lam on", "làm ơn",
    "nho em", "nhờ em",
    "ho anh", "hộ anh",
    "ho toi", "hộ tôi",
    "cho anh",
    "cho toi", "cho tôi",
    "cho em",
    "em oi", "em ơi",
    "a lo",
    "okay",
    "chao", "chào",
    "nho", "nhờ",
    "hay", "hãy",
    "nay", "này",
    "alo",
    "hey",
    "oi", "ơi",
    "ne", "nè",
    "ok",
    "e", "ê"
};

/* Trailing conversational suffixes for exact commands (longest-first, max 3 passes). */
static const char *const CPVN_EXACT_TRAILING[] = {
    "duoc khong", "được không",
    "giup minh", "giúp mình",
    "gium minh", "giùm mình",
    "giup anh", "giúp anh",
    "giup toi", "giúp tôi",
    "gium anh", "giùm anh",
    "gium toi", "giùm tôi",
    "mot chut", "một chút",
    "cho minh", "cho mình",
    "xem nao", "xem nào",
    "mot ti", "một tí",
    "mot cai", "một cái",
    "ho anh", "hộ anh",
    "ho toi", "hộ tôi",
    "cho anh",
    "cho toi", "cho tôi",
    "nhe em", "nhé em",
    "nha em",
    "di em", "đi em",
    "em oi", "em ơi",
    "luon", "luôn",
    "chut", "chút",
    "thoi", "thôi",
    "ngay",
    "nhe", "nhé",
    "voi", "với",
    "nao", "nào",
    "cai", "cái",
    "nha",
    "di", "đi",
    "ti", "tí",
    "em",
    "ạ"
};

/*
 * Trailing suffixes for NAVIGATE queries (longest-first, max 3 passes).
 * NEVER strip bare 'anh' (protects Đông Anh) or 'vì' (protects Ba Vì) or bare ASCII 'a' (protects Tòa A / QL 1A).
 */
static const char *const CPVN_NAV_TRAILING[] = {
    "bang google maps", "bằng google maps",
    "tren google maps", "trên google maps",
    "bang ban do", "bằng bản đồ",
    "tren ban do", "trên bản đồ",
    "duoc khong", "được không",
    "giup minh", "giúp mình",
    "gium minh", "giùm mình",
    "giup anh", "giúp anh",
    "giup toi", "giúp tôi",
    "gium anh", "giùm anh",
    "gium toi", "giùm tôi",
    "cho minh", "cho mình",
    "nhanh len", "nhanh lên",
    "ho anh", "hộ anh",
    "ho toi", "hộ tôi",
    "cho anh",
    "cho toi", "cho tôi",
    "nhe em", "nhé em",
    "nha em",
    "di em", "đi em",
    "em oi", "em ơi",
    "luon", "luôn",
    "ngay",
    "nhe", "nhé",
    "voi", "với",
    "nao", "nào",
    "nha",
    "di", "đi",
    "ạ"
};

/*
 * Trailing assistant-directed suffixes for MUSIC queries (longest-first).
 * NEVER strip bare 'đi', 'cho anh', 'cho tôi', 'với', 'em', 'anh' so song titles
 * like 'Chạy Ngay Đi', 'Hãy Trao Cho Anh', 'Về Đây Nghe Em', 'Nắm Lấy Tay Anh' stay intact.
 */
static const char *const CPVN_MUSIC_TRAILING[] = {
    "duoc khong", "được không",
    "giup minh", "giúp mình",
    "gium minh", "giùm mình",
    "giup anh", "giúp anh",
    "giup toi", "giúp tôi",
    "gium anh", "giùm anh",
    "gium toi", "giùm tôi",
    "ho anh", "hộ anh",
    "ho toi", "hộ tôi",
    "nhe em", "nhé em",
    "nha em",
    "di em", "đi em",
    "em oi", "em ơi",
    "nhe", "nhé",
    "nha",
    "ạ"
};

typedef struct {
    const char *phrase;
    cpvn_intent_t intent;
} cpvn_platform_suffix_t;

/* Trailing platform override selectors for music queries (YTM before YT!). */
static const cpvn_platform_suffix_t CPVN_MUSIC_PLATFORM_SUFFIXES[] = {
    { "tren youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    { "trên youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    { "bang youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    { "bằng youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    { "o youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    { "ở youtube music", CPVN_INTENT_PLAY_YTMUSIC },
    { "tren youtube", CPVN_INTENT_PLAY_YOUTUBE },
    { "trên youtube", CPVN_INTENT_PLAY_YOUTUBE },
    { "bang youtube", CPVN_INTENT_PLAY_YOUTUBE },
    { "bằng youtube", CPVN_INTENT_PLAY_YOUTUBE },
    { "o youtube", CPVN_INTENT_PLAY_YOUTUBE },
    { "ở youtube", CPVN_INTENT_PLAY_YOUTUBE }
};

/* Exact-match rules (no query expected). Ordered to prevent collisions. */
static const cpvn_rule_t CPVN_EXACT_RULES[] = {
    /* 1) GO_HOME (must run before NAVIGATE 've <place>') */
    { "quay ve man hinh chinh", CPVN_INTENT_GO_HOME },
    { "quay về màn hình chính", CPVN_INTENT_GO_HOME },
    { "ve giao dien chinh", CPVN_INTENT_GO_HOME },
    { "về giao diện chính", CPVN_INTENT_GO_HOME },
    { "ra man hinh chinh", CPVN_INTENT_GO_HOME },
    { "ra màn hình chính", CPVN_INTENT_GO_HOME },
    { "ve man hinh chinh", CPVN_INTENT_GO_HOME },
    { "về màn hình chính", CPVN_INTENT_GO_HOME },
    { "man hinh chinh", CPVN_INTENT_GO_HOME },
    { "màn hình chính", CPVN_INTENT_GO_HOME },
    { "ve trang chu", CPVN_INTENT_GO_HOME },
    { "về trang chủ", CPVN_INTENT_GO_HOME },
    { "trang chu", CPVN_INTENT_GO_HOME },
    { "trang chủ", CPVN_INTENT_GO_HOME },
    { "ve dashboard", CPVN_INTENT_GO_HOME },
    { "về dashboard", CPVN_INTENT_GO_HOME },
    { "mo dashboard", CPVN_INTENT_GO_HOME },
    { "mở dashboard", CPVN_INTENT_GO_HOME },
    { "ve home", CPVN_INTENT_GO_HOME },
    { "về home", CPVN_INTENT_GO_HOME },
    { "thoat ung dung", CPVN_INTENT_GO_HOME },
    { "thoát ứng dụng", CPVN_INTENT_GO_HOME },
    { "dong ung dung", CPVN_INTENT_GO_HOME },
    { "đóng ứng dụng", CPVN_INTENT_GO_HOME },
    /* 2) QUERY_TIME */
    { "bay gio la may gio", CPVN_INTENT_QUERY_TIME },
    { "bây giờ là mấy giờ", CPVN_INTENT_QUERY_TIME },
    { "bay gio may gio", CPVN_INTENT_QUERY_TIME },
    { "bây giờ mấy giờ", CPVN_INTENT_QUERY_TIME },
    { "hien tai may gio", CPVN_INTENT_QUERY_TIME },
    { "hiện tại mấy giờ", CPVN_INTENT_QUERY_TIME },
    { "gio la may gio", CPVN_INTENT_QUERY_TIME },
    { "giờ là mấy giờ", CPVN_INTENT_QUERY_TIME },
    { "may gio roi", CPVN_INTENT_QUERY_TIME },
    { "mấy giờ rồi", CPVN_INTENT_QUERY_TIME },
    { "may gio", CPVN_INTENT_QUERY_TIME },
    { "mấy giờ", CPVN_INTENT_QUERY_TIME },
    { "xem gio", CPVN_INTENT_QUERY_TIME },
    { "xem giờ", CPVN_INTENT_QUERY_TIME },
    /* 3) QUERY_DATE */
    { "hom nay la ngay bao nhieu", CPVN_INTENT_QUERY_DATE },
    { "hôm nay là ngày bao nhiêu", CPVN_INTENT_QUERY_DATE },
    { "hom nay ngay bao nhieu", CPVN_INTENT_QUERY_DATE },
    { "hôm nay ngày bao nhiêu", CPVN_INTENT_QUERY_DATE },
    { "hom nay la ngay may", CPVN_INTENT_QUERY_DATE },
    { "hôm nay là ngày mấy", CPVN_INTENT_QUERY_DATE },
    { "hom nay ngay may", CPVN_INTENT_QUERY_DATE },
    { "hôm nay ngày mấy", CPVN_INTENT_QUERY_DATE },
    { "hom nay la thu may", CPVN_INTENT_QUERY_DATE },
    { "hôm nay là thứ mấy", CPVN_INTENT_QUERY_DATE },
    { "hom nay thu may", CPVN_INTENT_QUERY_DATE },
    { "hôm nay thứ mấy", CPVN_INTENT_QUERY_DATE },
    { "xem lich hom nay", CPVN_INTENT_QUERY_DATE },
    { "xem lịch hôm nay", CPVN_INTENT_QUERY_DATE },
    { "ngay hom nay", CPVN_INTENT_QUERY_DATE },
    { "ngày hôm nay", CPVN_INTENT_QUERY_DATE },
    { "xem ngay", CPVN_INTENT_QUERY_DATE },
    { "xem ngày", CPVN_INTENT_QUERY_DATE },
    /* 4) VOLUME_MUTE */
    { "tat am thanh", CPVN_INTENT_VOLUME_MUTE },
    { "tắt âm thanh", CPVN_INTENT_VOLUME_MUTE },
    { "tat am luong", CPVN_INTENT_VOLUME_MUTE },
    { "tắt âm lượng", CPVN_INTENT_VOLUME_MUTE },
    { "tat tieng", CPVN_INTENT_VOLUME_MUTE },
    { "tắt tiếng", CPVN_INTENT_VOLUME_MUTE },
    { "tat am", CPVN_INTENT_VOLUME_MUTE },
    { "tắt âm", CPVN_INTENT_VOLUME_MUTE },
    { "im tieng", CPVN_INTENT_VOLUME_MUTE },
    { "im tiếng", CPVN_INTENT_VOLUME_MUTE },
    { "khoa tieng", CPVN_INTENT_VOLUME_MUTE },
    { "khóa tiếng", CPVN_INTENT_VOLUME_MUTE },
    { "mute", CPVN_INTENT_VOLUME_MUTE },
    /* 5) VOLUME_UNMUTE */
    { "bo tat tieng", CPVN_INTENT_VOLUME_UNMUTE },
    { "bỏ tắt tiếng", CPVN_INTENT_VOLUME_UNMUTE },
    { "bat am thanh", CPVN_INTENT_VOLUME_UNMUTE },
    { "bật âm thanh", CPVN_INTENT_VOLUME_UNMUTE },
    { "bat am luong", CPVN_INTENT_VOLUME_UNMUTE },
    { "bật âm lượng", CPVN_INTENT_VOLUME_UNMUTE },
    { "mo am thanh", CPVN_INTENT_VOLUME_UNMUTE },
    { "mở âm thanh", CPVN_INTENT_VOLUME_UNMUTE },
    { "bat tieng", CPVN_INTENT_VOLUME_UNMUTE },
    { "bật tiếng", CPVN_INTENT_VOLUME_UNMUTE },
    { "mo tieng", CPVN_INTENT_VOLUME_UNMUTE },
    { "mở tiếng", CPVN_INTENT_VOLUME_UNMUTE },
    { "unmute", CPVN_INTENT_VOLUME_UNMUTE },
    /* 6) VOLUME_UP */
    { "tang am luong len", CPVN_INTENT_VOLUME_UP },
    { "tăng âm lượng lên", CPVN_INTENT_VOLUME_UP },
    { "tang am luong", CPVN_INTENT_VOLUME_UP },
    { "tăng âm lượng", CPVN_INTENT_VOLUME_UP },
    { "am luong to len", CPVN_INTENT_VOLUME_UP },
    { "âm lượng to lên", CPVN_INTENT_VOLUME_UP },
    { "tang am thanh", CPVN_INTENT_VOLUME_UP },
    { "tăng âm thanh", CPVN_INTENT_VOLUME_UP },
    { "tang volume", CPVN_INTENT_VOLUME_UP },
    { "tăng volume", CPVN_INTENT_VOLUME_UP },
    { "to tieng len", CPVN_INTENT_VOLUME_UP },
    { "to tiếng lên", CPVN_INTENT_VOLUME_UP },
    { "nhac to len", CPVN_INTENT_VOLUME_UP },
    { "nhạc to lên", CPVN_INTENT_VOLUME_UP },
    { "van to len", CPVN_INTENT_VOLUME_UP },
    { "vặn to lên", CPVN_INTENT_VOLUME_UP },
    { "mo to len", CPVN_INTENT_VOLUME_UP },
    { "mở to lên", CPVN_INTENT_VOLUME_UP },
    { "tang tieng", CPVN_INTENT_VOLUME_UP },
    { "tăng tiếng", CPVN_INTENT_VOLUME_UP },
    { "to len", CPVN_INTENT_VOLUME_UP },
    { "to lên", CPVN_INTENT_VOLUME_UP },
    { "to hon", CPVN_INTENT_VOLUME_UP },
    { "to hơn", CPVN_INTENT_VOLUME_UP },
    { "lon len", CPVN_INTENT_VOLUME_UP },
    { "lớn lên", CPVN_INTENT_VOLUME_UP },
    { "lon hon", CPVN_INTENT_VOLUME_UP },
    { "lớn hơn", CPVN_INTENT_VOLUME_UP },
    /* 7) VOLUME_DOWN */
    { "giam am luong xuong", CPVN_INTENT_VOLUME_DOWN },
    { "giảm âm lượng xuống", CPVN_INTENT_VOLUME_DOWN },
    { "giam am luong", CPVN_INTENT_VOLUME_DOWN },
    { "giảm âm lượng", CPVN_INTENT_VOLUME_DOWN },
    { "am luong nho xuong", CPVN_INTENT_VOLUME_DOWN },
    { "âm lượng nhỏ xuống", CPVN_INTENT_VOLUME_DOWN },
    { "am luong nho lai", CPVN_INTENT_VOLUME_DOWN },
    { "âm lượng nhỏ lại", CPVN_INTENT_VOLUME_DOWN },
    { "nhac nho xuong", CPVN_INTENT_VOLUME_DOWN },
    { "nhạc nhỏ xuống", CPVN_INTENT_VOLUME_DOWN },
    { "nhac nho lai", CPVN_INTENT_VOLUME_DOWN },
    { "nhạc nhỏ lại", CPVN_INTENT_VOLUME_DOWN },
    { "van nho xuong", CPVN_INTENT_VOLUME_DOWN },
    { "vặn nhỏ xuống", CPVN_INTENT_VOLUME_DOWN },
    { "giam am thanh", CPVN_INTENT_VOLUME_DOWN },
    { "giảm âm thanh", CPVN_INTENT_VOLUME_DOWN },
    { "giam volume", CPVN_INTENT_VOLUME_DOWN },
    { "giảm volume", CPVN_INTENT_VOLUME_DOWN },
    { "ha am luong", CPVN_INTENT_VOLUME_DOWN },
    { "hạ âm lượng", CPVN_INTENT_VOLUME_DOWN },
    { "giam tieng", CPVN_INTENT_VOLUME_DOWN },
    { "giảm tiếng", CPVN_INTENT_VOLUME_DOWN },
    { "ha tieng", CPVN_INTENT_VOLUME_DOWN },
    { "hạ tiếng", CPVN_INTENT_VOLUME_DOWN },
    { "nho xuong", CPVN_INTENT_VOLUME_DOWN },
    { "nhỏ xuống", CPVN_INTENT_VOLUME_DOWN },
    { "nho di", CPVN_INTENT_VOLUME_DOWN },
    { "nhỏ đi", CPVN_INTENT_VOLUME_DOWN },
    { "nho lai", CPVN_INTENT_VOLUME_DOWN },
    { "nhỏ lại", CPVN_INTENT_VOLUME_DOWN },
    { "nho hon", CPVN_INTENT_VOLUME_DOWN },
    { "nhỏ hơn", CPVN_INTENT_VOLUME_DOWN },
    { "be lai", CPVN_INTENT_VOLUME_DOWN },
    { "bé lại", CPVN_INTENT_VOLUME_DOWN },
    { "be di", CPVN_INTENT_VOLUME_DOWN },
    { "bé đi", CPVN_INTENT_VOLUME_DOWN },
    /* 8) NAV_STOP */
    { "thoi khong di nua", CPVN_INTENT_NAV_STOP },
    { "thôi không đi nữa", CPVN_INTENT_NAV_STOP },
    { "khong di nua", CPVN_INTENT_NAV_STOP },
    { "không đi nữa", CPVN_INTENT_NAV_STOP },
    { "thoat dan duong", CPVN_INTENT_NAV_STOP },
    { "thoát dẫn đường", CPVN_INTENT_NAV_STOP },
    { "thoat chi duong", CPVN_INTENT_NAV_STOP },
    { "thoát chỉ đường", CPVN_INTENT_NAV_STOP },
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
    { "huy lo trinh", CPVN_INTENT_NAV_STOP },
    { "hủy lộ trình", CPVN_INTENT_NAV_STOP },
    { "dung lo trinh", CPVN_INTENT_NAV_STOP },
    { "dừng lộ trình", CPVN_INTENT_NAV_STOP },
    { "huy duong di", CPVN_INTENT_NAV_STOP },
    { "hủy đường đi", CPVN_INTENT_NAV_STOP },
    { "tat dinh vi", CPVN_INTENT_NAV_STOP },
    { "tắt định vị", CPVN_INTENT_NAV_STOP },
    { "dung dinh vi", CPVN_INTENT_NAV_STOP },
    { "dừng định vị", CPVN_INTENT_NAV_STOP },
    { "tat ban do", CPVN_INTENT_NAV_STOP },
    { "tắt bản đồ", CPVN_INTENT_NAV_STOP },
    { "dong ban do", CPVN_INTENT_NAV_STOP },
    { "đóng bản đồ", CPVN_INTENT_NAV_STOP },
    /* 9) MEDIA_PAUSE */
    { "dung phat nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "dừng phát nhạc", CPVN_INTENT_MEDIA_PAUSE },
    { "tam dung nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "tạm dừng nhạc", CPVN_INTENT_MEDIA_PAUSE },
    { "dung nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "dừng nhạc", CPVN_INTENT_MEDIA_PAUSE },
    { "ngung nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "ngừng nhạc", CPVN_INTENT_MEDIA_PAUSE },
    { "ngung phat", CPVN_INTENT_MEDIA_PAUSE },
    { "ngừng phát", CPVN_INTENT_MEDIA_PAUSE },
    { "dung phat", CPVN_INTENT_MEDIA_PAUSE },
    { "dừng phát", CPVN_INTENT_MEDIA_PAUSE },
    { "dung lai", CPVN_INTENT_MEDIA_PAUSE },
    { "dừng lại", CPVN_INTENT_MEDIA_PAUSE },
    { "tam dung", CPVN_INTENT_MEDIA_PAUSE },
    { "tạm dừng", CPVN_INTENT_MEDIA_PAUSE },
    { "tat nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "tắt nhạc", CPVN_INTENT_MEDIA_PAUSE },
    { "stop nhac", CPVN_INTENT_MEDIA_PAUSE },
    { "stop nhạc", CPVN_INTENT_MEDIA_PAUSE },
    { "pause", CPVN_INTENT_MEDIA_PAUSE },
    /* 10) MEDIA_PLAY */
    { "tiep tuc phat", CPVN_INTENT_MEDIA_PLAY },
    { "tiếp tục phát", CPVN_INTENT_MEDIA_PLAY },
    { "tiep tuc nhac", CPVN_INTENT_MEDIA_PLAY },
    { "tiếp tục nhạc", CPVN_INTENT_MEDIA_PLAY },
    { "mo lai nhac", CPVN_INTENT_MEDIA_PLAY },
    { "mở lại nhạc", CPVN_INTENT_MEDIA_PLAY },
    { "phat tiep", CPVN_INTENT_MEDIA_PLAY },
    { "phát tiếp", CPVN_INTENT_MEDIA_PLAY },
    { "choi tiep", CPVN_INTENT_MEDIA_PLAY },
    { "chơi tiếp", CPVN_INTENT_MEDIA_PLAY },
    { "nghe tiep", CPVN_INTENT_MEDIA_PLAY },
    { "nghe tiếp", CPVN_INTENT_MEDIA_PLAY },
    { "tiep tuc", CPVN_INTENT_MEDIA_PLAY },
    { "tiếp tục", CPVN_INTENT_MEDIA_PLAY },
    { "bat nhac", CPVN_INTENT_MEDIA_PLAY },
    { "bật nhạc", CPVN_INTENT_MEDIA_PLAY },
    { "mo nhac", CPVN_INTENT_MEDIA_PLAY },
    { "mở nhạc", CPVN_INTENT_MEDIA_PLAY },
    { "phat nhac", CPVN_INTENT_MEDIA_PLAY },
    { "phát nhạc", CPVN_INTENT_MEDIA_PLAY },
    { "nghe nhac", CPVN_INTENT_MEDIA_PLAY },
    { "nghe nhạc", CPVN_INTENT_MEDIA_PLAY },
    { "bat nhac len", CPVN_INTENT_MEDIA_PLAY },
    { "bật nhạc lên", CPVN_INTENT_MEDIA_PLAY },
    { "mo nhac len", CPVN_INTENT_MEDIA_PLAY },
    { "mở nhạc lên", CPVN_INTENT_MEDIA_PLAY },
    { "phat nhac len", CPVN_INTENT_MEDIA_PLAY },
    { "phát nhạc lên", CPVN_INTENT_MEDIA_PLAY },
    { "resume", CPVN_INTENT_MEDIA_PLAY },
    { "play", CPVN_INTENT_MEDIA_PLAY },
    /* 11) MEDIA_NEXT */
    { "chuyen sang bai tiep theo", CPVN_INTENT_MEDIA_NEXT },
    { "chuyển sang bài tiếp theo", CPVN_INTENT_MEDIA_NEXT },
    { "chuyen sang bai khac", CPVN_INTENT_MEDIA_NEXT },
    { "chuyển sang bài khác", CPVN_INTENT_MEDIA_NEXT },
    { "doi sang bai khac", CPVN_INTENT_MEDIA_NEXT },
    { "đổi sang bài khác", CPVN_INTENT_MEDIA_NEXT },
    { "chuyen bai khac", CPVN_INTENT_MEDIA_NEXT },
    { "chuyển bài khác", CPVN_INTENT_MEDIA_NEXT },
    { "doi bai khac", CPVN_INTENT_MEDIA_NEXT },
    { "đổi bài khác", CPVN_INTENT_MEDIA_NEXT },
    { "bo qua bai nay", CPVN_INTENT_MEDIA_NEXT },
    { "bỏ qua bài này", CPVN_INTENT_MEDIA_NEXT },
    { "bai ke tiep", CPVN_INTENT_MEDIA_NEXT },
    { "bài kế tiếp", CPVN_INTENT_MEDIA_NEXT },
    { "qua bai khac", CPVN_INTENT_MEDIA_NEXT },
    { "qua bài khác", CPVN_INTENT_MEDIA_NEXT },
    { "bai tiep theo", CPVN_INTENT_MEDIA_NEXT },
    { "bài tiếp theo", CPVN_INTENT_MEDIA_NEXT },
    { "qua bai", CPVN_INTENT_MEDIA_NEXT },
    { "qua bài", CPVN_INTENT_MEDIA_NEXT },
    { "bai tiep", CPVN_INTENT_MEDIA_NEXT },
    { "bài tiếp", CPVN_INTENT_MEDIA_NEXT },
    { "bai sau", CPVN_INTENT_MEDIA_NEXT },
    { "bài sau", CPVN_INTENT_MEDIA_NEXT },
    { "bai khac", CPVN_INTENT_MEDIA_NEXT },
    { "bài khác", CPVN_INTENT_MEDIA_NEXT },
    { "chuyen bai", CPVN_INTENT_MEDIA_NEXT },
    { "chuyển bài", CPVN_INTENT_MEDIA_NEXT },
    { "doi bai", CPVN_INTENT_MEDIA_NEXT },
    { "đổi bài", CPVN_INTENT_MEDIA_NEXT },
    { "nhay bai", CPVN_INTENT_MEDIA_NEXT },
    { "nhảy bài", CPVN_INTENT_MEDIA_NEXT },
    { "bo qua", CPVN_INTENT_MEDIA_NEXT },
    { "bỏ qua", CPVN_INTENT_MEDIA_NEXT },
    { "next bai", CPVN_INTENT_MEDIA_NEXT },
    { "next bài", CPVN_INTENT_MEDIA_NEXT },
    { "skip bai", CPVN_INTENT_MEDIA_NEXT },
    { "skip bài", CPVN_INTENT_MEDIA_NEXT },
    { "next", CPVN_INTENT_MEDIA_NEXT },
    { "skip", CPVN_INTENT_MEDIA_NEXT },
    /* 12) MEDIA_PREV */
    { "nghe lai bai vua roi", CPVN_INTENT_MEDIA_PREV },
    { "nghe lại bài vừa rồi", CPVN_INTENT_MEDIA_PREV },
    { "nghe lai bai truoc", CPVN_INTENT_MEDIA_PREV },
    { "nghe lại bài trước", CPVN_INTENT_MEDIA_PREV },
    { "phat lai bai truoc", CPVN_INTENT_MEDIA_PREV },
    { "phát lại bài trước", CPVN_INTENT_MEDIA_PREV },
    { "phat lai tu dau", CPVN_INTENT_MEDIA_PREV },
    { "phát lại từ đầu", CPVN_INTENT_MEDIA_PREV },
    { "quay lai bai truoc", CPVN_INTENT_MEDIA_PREV },
    { "quay lại bài trước", CPVN_INTENT_MEDIA_PREV },
    { "bai vua roi", CPVN_INTENT_MEDIA_PREV },
    { "bài vừa rồi", CPVN_INTENT_MEDIA_PREV },
    { "bai truoc", CPVN_INTENT_MEDIA_PREV },
    { "bài trước", CPVN_INTENT_MEDIA_PREV },
    { "bai cu", CPVN_INTENT_MEDIA_PREV },
    { "bài cũ", CPVN_INTENT_MEDIA_PREV },
    { "nghe lai", CPVN_INTENT_MEDIA_PREV },
    { "nghe lại", CPVN_INTENT_MEDIA_PREV },
    { "lui lai", CPVN_INTENT_MEDIA_PREV },
    { "lùi lại", CPVN_INTENT_MEDIA_PREV },
    { "lui bai", CPVN_INTENT_MEDIA_PREV },
    { "lùi bài", CPVN_INTENT_MEDIA_PREV },
    { "previous", CPVN_INTENT_MEDIA_PREV },
    { "back bai", CPVN_INTENT_MEDIA_PREV },
    { "back bài", CPVN_INTENT_MEDIA_PREV }
};

/* OPEN_APP canonical aliases (longest-first within each group). */
static const cpvn_app_alias_t CPVN_APP_ALIASES[] = {
    { "vietmap live", "vietmap", 0, 0 },
    { "viet map live", "vietmap", 0, 0 },
    { "việt map live", "vietmap", 0, 0 },
    { "vietmap", "vietmap", 0, 0 },
    { "viet map", "vietmap", 0, 0 },
    { "việt map", "vietmap", 0, 0 },
    { "việc map", "vietmap", 0, 0 },
    { "việt mát", "vietmap", 0, 0 },
    { "việt mét", "vietmap", 0, 0 },
    { "ban do google", "google_maps", 0, 0 },
    { "bản đồ google", "google_maps", 0, 0 },
    { "google maps", "google_maps", 0, 0 },
    { "google map", "google_maps", 0, 0 },
    { "gu go map", "google_maps", 0, 0 },
    { "ban do", "google_maps", 0, 0 },
    { "bản đồ", "google_maps", 0, 0 },
    { "maps", "google_maps", 0, 0 },
    { "map", "google_maps", 0, 0 },
    { "youtube music", "youtube_music", 0, 0 },
    { "ung dung nhac", "youtube_music", 0, 0 },
    { "ứng dụng nhạc", "youtube_music", 0, 0 },
    { "yt music", "youtube_music", 0, 0 },
    { "youtube", "youtube", 0, 0 },
    { "opaline", "youtube", 0, 0 },
    { "ytlite", "youtube", 0, 0 },
    { "spotify", "spotify", 0, 0 },
    { "ap suat lop", "tpms", 1, 1 },
    { "áp suất lốp", "tpms", 1, 1 },
    { "cam bien lop", "tpms", 1, 1 },
    { "cảm biến lốp", "tpms", 1, 1 },
    { "lop xe", "tpms", 1, 1 },
    { "lốp xe", "tpms", 1, 1 },
    { "banh xe", "tpms", 1, 1 },
    { "bánh xe", "tpms", 1, 1 },
    { "tpms", "tpms", 1, 1 },
    { "cai dat", "settings", 0, 0 },
    { "cài đặt", "settings", 0, 0 },
    { "settings", "settings", 0, 0 },
    { "thoi tiet", "weather", 1, 0 },
    { "thời tiết", "weather", 1, 0 },
    { "lich", "calendar", 1, 0 },
    { "lịch", "calendar", 1, 0 },
    { "carbridge", "carbridge", 0, 0 },
    { "car bridge", "carbridge", 0, 0 },
    { "portal", "carbridge", 0, 0 }
};

static const char *const CPVN_OPEN_APP_VERBS[] = {
    "chuyen sang", "chuyển sang",
    "chuyen qua", "chuyển qua",
    "mo", "mở",
    "bat", "bật",
    "vao", "vào"
};

static const char *const CPVN_OPEN_APP_INFIX_POLITE[] = {
    "giup minh", "giúp mình",
    "gium minh", "giùm mình",
    "giup anh", "giúp anh",
    "giup toi", "giúp tôi",
    "gium anh", "giùm anh",
    "gium toi", "giùm tôi",
    "cho minh", "cho mình",
    "ho anh", "hộ anh",
    "ho toi", "hộ tôi",
    "cho anh",
    "cho toi", "cho tôi"
};

static const char *const CPVN_VOLUME_SET_PREFIXES[] = {
    "tang am luong len", "tăng âm lượng lên",
    "giam am luong xuong", "giảm âm lượng xuống",
    "ha am luong xuong", "hạ âm lượng xuống",
    "am luong muc", "âm lượng mức",
    "dat am luong", "đặt âm lượng",
    "chinh am luong", "chỉnh âm lượng",
    "de am luong", "để âm lượng",
    "mo am luong", "mở âm lượng",
    "am luong", "âm lượng",
    "volume"
};

/*
 * Prefix-match rules (must be followed by space and non-empty query).
 * ORDER MATTERS: YTM before YT, long multi-word prefixes before short ones,
 * verb-less music starters after explicit navigation/music prefixes.
 */
static const cpvn_prefix_rule_t CPVN_PREFIX_RULES[] = {
    /* YouTube Music explicit prefixes (checked BEFORE generic YouTube!) */
    { "mo youtube music", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở youtube music", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat youtube music", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát youtube music", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat youtube music", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật youtube music", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe youtube music", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "tim youtube music", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "tìm youtube music", 0, CPVN_INTENT_PLAY_YTMUSIC },
    /* YouTube video prefixes */
    { "mo youtube", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "mở youtube", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "bat youtube", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "bật youtube", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "xem youtube", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "tim youtube", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "tìm youtube", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "xem video", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "mo video", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "mở video", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "phat video", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "phát video", 0, CPVN_INTENT_PLAY_YOUTUBE },
    { "youtube", 0, CPVN_INTENT_PLAY_YOUTUBE },
    /* Navigation prefixes (longest-first) */
    { "mo google maps toi", 0, CPVN_INTENT_NAVIGATE },
    { "mo google maps den", 0, CPVN_INTENT_NAVIGATE },
    { "mở google maps tới", 0, CPVN_INTENT_NAVIGATE },
    { "mở google maps đến", 0, CPVN_INTENT_NAVIGATE },
    { "mo ban do toi", 0, CPVN_INTENT_NAVIGATE },
    { "mo ban do den", 0, CPVN_INTENT_NAVIGATE },
    { "mở bản đồ tới", 0, CPVN_INTENT_NAVIGATE },
    { "mở bản đồ đến", 0, CPVN_INTENT_NAVIGATE },
    { "google maps toi", 0, CPVN_INTENT_NAVIGATE },
    { "google maps den", 0, CPVN_INTENT_NAVIGATE },
    { "google maps tới", 0, CPVN_INTENT_NAVIGATE },
    { "google maps đến", 0, CPVN_INTENT_NAVIGATE },
    { "dieu huong toi", 0, CPVN_INTENT_NAVIGATE },
    { "dieu huong den", 0, CPVN_INTENT_NAVIGATE },
    { "điều hướng tới", 0, CPVN_INTENT_NAVIGATE },
    { "điều hướng đến", 0, CPVN_INTENT_NAVIGATE },
    { "chi duong xuong", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ đường xuống", 0, CPVN_INTENT_NAVIGATE },
    { "dan duong xuong", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn đường xuống", 0, CPVN_INTENT_NAVIGATE },
    { "chi duong toi", 0, CPVN_INTENT_NAVIGATE },
    { "chi duong den", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ đường tới", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ đường đến", 0, CPVN_INTENT_NAVIGATE },
    { "chi duong vao", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ đường vào", 0, CPVN_INTENT_NAVIGATE },
    { "chi duong len", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ đường lên", 0, CPVN_INTENT_NAVIGATE },
    { "chi duong ra", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ đường ra", 0, CPVN_INTENT_NAVIGATE },
    { "chi duong ve", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ đường về", 0, CPVN_INTENT_NAVIGATE },
    { "chi toi toi", 0, CPVN_INTENT_NAVIGATE },
    { "chi toi den", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ tôi tới", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ tôi đến", 0, CPVN_INTENT_NAVIGATE },
    { "dan duong toi", 0, CPVN_INTENT_NAVIGATE },
    { "dan duong den", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn đường tới", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn đường đến", 0, CPVN_INTENT_NAVIGATE },
    { "dan duong len", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn đường lên", 0, CPVN_INTENT_NAVIGATE },
    { "dan duong ra", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn đường ra", 0, CPVN_INTENT_NAVIGATE },
    { "dan duong ve", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn đường về", 0, CPVN_INTENT_NAVIGATE },
    { "dan toi toi", 0, CPVN_INTENT_NAVIGATE },
    { "dan toi den", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn tôi tới", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn tôi đến", 0, CPVN_INTENT_NAVIGATE },
    { "dan toi ve", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn tôi về", 0, CPVN_INTENT_NAVIGATE },
    { "dan anh den", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn anh đến", 0, CPVN_INTENT_NAVIGATE },
    { "dan anh toi", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn anh tới", 0, CPVN_INTENT_NAVIGATE },
    { "dan anh ve", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn anh về", 0, CPVN_INTENT_NAVIGATE },
    { "dua anh den", 0, CPVN_INTENT_NAVIGATE },
    { "đưa anh đến", 0, CPVN_INTENT_NAVIGATE },
    { "dua anh toi", 0, CPVN_INTENT_NAVIGATE },
    { "đưa anh tới", 0, CPVN_INTENT_NAVIGATE },
    { "dua anh ve", 0, CPVN_INTENT_NAVIGATE },
    { "đưa anh về", 0, CPVN_INTENT_NAVIGATE },
    { "dua toi toi", 0, CPVN_INTENT_NAVIGATE },
    { "đưa tôi tới", 0, CPVN_INTENT_NAVIGATE },
    { "dua toi den", 0, CPVN_INTENT_NAVIGATE },
    { "đưa tôi đến", 0, CPVN_INTENT_NAVIGATE },
    { "dua toi ve", 0, CPVN_INTENT_NAVIGATE },
    { "đưa tôi về", 0, CPVN_INTENT_NAVIGATE },
    { "tim duong toi", 0, CPVN_INTENT_NAVIGATE },
    { "tim duong den", 0, CPVN_INTENT_NAVIGATE },
    { "tìm đường tới", 0, CPVN_INTENT_NAVIGATE },
    { "tìm đường đến", 0, CPVN_INTENT_NAVIGATE },
    { "lai xe toi", 0, CPVN_INTENT_NAVIGATE },
    { "lái xe tới", 0, CPVN_INTENT_NAVIGATE },
    { "lai xe den", 0, CPVN_INTENT_NAVIGATE },
    { "lái xe đến", 0, CPVN_INTENT_NAVIGATE },
    { "lai xe ve", 0, CPVN_INTENT_NAVIGATE },
    { "lái xe về", 0, CPVN_INTENT_NAVIGATE },
    { "di xuong", 0, CPVN_INTENT_NAVIGATE },
    { "đi xuống", 0, CPVN_INTENT_NAVIGATE },
    { "di sang", 0, CPVN_INTENT_NAVIGATE },
    { "đi sang", 0, CPVN_INTENT_NAVIGATE },
    { "di qua", 0, CPVN_INTENT_NAVIGATE },
    { "đi qua", 0, CPVN_INTENT_NAVIGATE },
    { "di vao", 0, CPVN_INTENT_NAVIGATE },
    { "đi vào", 0, CPVN_INTENT_NAVIGATE },
    { "di len", 0, CPVN_INTENT_NAVIGATE },
    { "đi lên", 0, CPVN_INTENT_NAVIGATE },
    { "di ra", 0, CPVN_INTENT_NAVIGATE },
    { "đi ra", 0, CPVN_INTENT_NAVIGATE },
    { "di toi", 0, CPVN_INTENT_NAVIGATE },
    { "đi tới", 0, CPVN_INTENT_NAVIGATE },
    { "di den", 0, CPVN_INTENT_NAVIGATE },
    { "đi đến", 0, CPVN_INTENT_NAVIGATE },
    { "di ve", 0, CPVN_INTENT_NAVIGATE },
    { "đi về", 0, CPVN_INTENT_NAVIGATE },
    { "chay toi", 0, CPVN_INTENT_NAVIGATE },
    { "chạy tới", 0, CPVN_INTENT_NAVIGATE },
    { "chay den", 0, CPVN_INTENT_NAVIGATE },
    { "chạy đến", 0, CPVN_INTENT_NAVIGATE },
    { "chay ve", 0, CPVN_INTENT_NAVIGATE },
    { "chạy về", 0, CPVN_INTENT_NAVIGATE },
    { "ghe qua", 0, CPVN_INTENT_NAVIGATE },
    { "ghé qua", 0, CPVN_INTENT_NAVIGATE },
    { "ghe toi", 0, CPVN_INTENT_NAVIGATE },
    { "ghé tới", 0, CPVN_INTENT_NAVIGATE },
    { "ghe den", 0, CPVN_INTENT_NAVIGATE },
    { "ghé đến", 0, CPVN_INTENT_NAVIGATE },
    { "dieu huong", 0, CPVN_INTENT_NAVIGATE },
    { "điều hướng", 0, CPVN_INTENT_NAVIGATE },
    { "chi duong", 0, CPVN_INTENT_NAVIGATE },
    { "chỉ đường", 0, CPVN_INTENT_NAVIGATE },
    { "dan duong", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn đường", 0, CPVN_INTENT_NAVIGATE },
    { "tim duong", 0, CPVN_INTENT_NAVIGATE },
    { "tìm đường", 0, CPVN_INTENT_NAVIGATE },
    { "dua ve", 0, CPVN_INTENT_NAVIGATE },
    { "đưa về", 0, CPVN_INTENT_NAVIGATE },
    { "dan ve", 0, CPVN_INTENT_NAVIGATE },
    { "dẫn về", 0, CPVN_INTENT_NAVIGATE },
    { "toi", 0, CPVN_INTENT_NAVIGATE },
    { "tới", 0, CPVN_INTENT_NAVIGATE },
    { "den", 0, CPVN_INTENT_NAVIGATE },
    { "đến", 0, CPVN_INTENT_NAVIGATE },
    { "ve", 0, CPVN_INTENT_NAVIGATE },
    { "về", 0, CPVN_INTENT_NAVIGATE },
    /* YouTube Music song/music prefixes — LONGEST-MATCH FIRST */
    /* 5-word */
    { "cho toi nghe bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho tôi nghe bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho toi bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho tôi bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho anh bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho anh bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup anh bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp anh bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup toi bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp tôi bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo gium anh bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giùm anh bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo ho anh bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở hộ anh bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat cho toi bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát cho tôi bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    /* 4-word */
    { "cho toi nghe bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho tôi nghe bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho toi nghe nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho tôi nghe nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho toi bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho tôi bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho toi nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho tôi nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho anh bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho anh bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho anh nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho anh nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup anh bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp anh bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup anh nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp anh nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup toi bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp tôi bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup toi nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp tôi nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo gium anh bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giùm anh bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo gium anh nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giùm anh nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo ho anh bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở hộ anh bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo ho anh nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở hộ anh nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat giup bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật giúp bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat gium bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật giùm bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat giup bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát giúp bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat gium bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát giùm bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat cho toi bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát cho tôi bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat cho toi nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát cho tôi nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat cho toi nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật cho tôi nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat cho toi bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật cho tôi bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyen sang bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển sang bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi sang bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi sang bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyen qua bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển qua bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi qua bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi qua bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyen sang ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển sang bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi sang ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi sang bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyen qua ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển qua bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi qua ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi qua bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    /* 3-word */
    { "chuyen sang nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển sang nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi sang nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi sang nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyen qua nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển qua nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi qua nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi qua nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyen sang bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển sang bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi sang bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi sang bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyen qua bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển qua bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi qua bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi qua bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyen sang ban", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển sang bản", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi sang ban", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi sang bản", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "choi bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chơi bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "choi ca khuc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chơi ca khúc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "choi ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chơi bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "kiem bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "kiếm bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho toi nghe", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho tôi nghe", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "cho nghe nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup anh", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp anh", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup toi", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp tôi", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo gium anh", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giùm anh", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo ho anh", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở hộ anh", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo cho anh", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở cho anh", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo giup nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở giúp nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat giup bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật giúp bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat giup nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật giúp nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat gium bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật giùm bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat gium nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật giùm nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat giup bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát giúp bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat giup nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát giúp nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat gium bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát giùm bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat gium nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát giùm nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo ca khuc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở ca khúc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat ca khuc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát ca khúc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe ca khuc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe ca khúc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat ca khuc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật ca khúc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "tim bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "tìm bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "tim ca khuc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "tìm ca khúc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    /* 2-word */
    { "cho nghe", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat giup", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật giúp", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat gium", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật giùm", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat giup", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát giúp", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat gium", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát giùm", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "mo nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "mở nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "bat nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "bật nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "tim bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "tìm bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "tim nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "tìm nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyen nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "chuyển nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "doi nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "đổi nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "sang nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "sang nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "qua nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "qua nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "choi nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "chơi nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "choi bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "chơi bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "kiem nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "kiếm nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "kiem bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "kiếm bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "hat bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "hát bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    /* Verb-less music starters (keep 'liên khúc'/'tuyển tập'/'album'/'playlist' in query via query_keep!) */
    { "bai hat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bài hát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "ca khuc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "ca khúc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "ban nhac", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bản nhạc", 0, CPVN_INTENT_PLAY_YTMUSIC },
    /* 1-word unambiguous prefixes */
    { "bai", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "bài", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nhac", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "nhạc", 1, CPVN_INTENT_PLAY_YTMUSIC },
    { "phat", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "phát", 0, CPVN_INTENT_PLAY_YTMUSIC },
    { "nghe", 0, CPVN_INTENT_PLAY_YTMUSIC }
};

/* Collection starters where the keyword itself MUST be preserved in out->query */
static const char *const CPVN_MUSIC_KEEP_PREFIXES[] = {
    "lien khuc", "liên khúc",
    "tuyen tap", "tuyển tập",
    "album",
    "playlist"
};

/* Genre/mood/style descriptors that trigger prepending 'nhạc ' when prefix ended with nhạc. */
static const char *const CPVN_MUSIC_GENRES[] = {
    "khong loi", "không lời",
    "soi dong", "sôi động",
    "tru tinh", "trữ tình",
    "que huong", "quê hương",
    "thieu nhi", "thiếu nhi",
    "cach mang", "cách mạng",
    "dan ca", "dân ca",
    "tien chien", "tiền chiến",
    "hai ngoai", "hải ngoại",
    "cai luong", "cải lương",
    "tan co", "tân cổ",
    "phong tra", "phòng trà",
    "nhac viet", "nhạc việt",
    "lai xe", "lái xe",
    "thu gian", "thư giãn",
    "tap trung", "tập trung",
    "au my", "âu mỹ",
    "tieng anh", "tiếng anh",
    "co dien", "cổ điển",
    "giang sinh", "giáng sinh",
    "ru ngu", "ru ngủ",
    "khong gian", "không gian",
    "deep house", "bossa nova", "hip hop", "hiphop",
    "nonstop", "non-stop", "non stop",
    "compilation", "mixtape", "mashup",
    "vinahouse", "acoustic", "bolero", "ballad", "karaoke",
    "saxophone", "classical", "ambient", "trance", "techno",
    "guitar", "piano", "violin", "cello", "remix", "lofi", "lo-fi", "chill",
    "tiktok", "thien", "thiền", "noel", "jazz", "rock", "blues", "country",
    "indie", "r&b", "rnb", "dj",
    "buon", "buồn", "vang", "vàng", "xuan", "xuân",
    "song", "sống", "tre", "trẻ", "nhe", "nhẹ", "hoa", "hòa",
    "han", "hàn", "xua", "xưa", "moi", "mới", "tet", "tết",
    "mua", "mưa", "san", "sàn", "do", "đỏ", "cu", "cũ",
    "vui", "hot", "edm", "pop", "bar", "8x", "9x"
};

/* Collection/mix starters recognized as genre/mix queries with or without 'nhạc '. */
static const char *const CPVN_GENRE_MIX_STARTERS[] = {
    "lien khuc", "liên khúc",
    "tuyen tap", "tuyển tập",
    "tuyen chon", "tuyển chọn",
    "nonstop", "non-stop", "non stop",
    "compilation", "mixtape", "mashup", "playlist",
    "top hits", "top hit",
    "nhac hay", "nhạc hay"
};

/* Unambiguous standalone genre/style cues (safe without leading 'nhạc '). */
static const char *const CPVN_STANDALONE_GENRES[] = {
    "khong loi", "không lời",
    "soi dong", "sôi động",
    "tru tinh", "trữ tình",
    "que huong", "quê hương",
    "thieu nhi", "thiếu nhi",
    "cach mang", "cách mạng",
    "dan ca", "dân ca",
    "tien chien", "tiền chiến",
    "hai ngoai", "hải ngoại",
    "cai luong", "cải lương",
    "tan co", "tân cổ",
    "phong tra", "phòng trà",
    "thu gian", "thư giãn",
    "tap trung", "tập trung",
    "au my", "âu mỹ",
    "co dien", "cổ điển",
    "giang sinh", "giáng sinh",
    "ru ngu", "ru ngủ",
    "deep house", "bossa nova", "hip hop", "hiphop",
    "vinahouse", "acoustic", "bolero", "ballad", "karaoke",
    "saxophone", "classical", "ambient", "trance", "techno",
    "guitar", "piano", "violin", "cello", "remix", "lofi", "lo-fi", "chill",
    "jazz", "rock", "blues", "country", "indie", "edm", "pop", "r&b", "rnb", "dj",
    "trinh", "trịnh"
};

/* Keywords that mark a mix compilation even when placed mid/end of query. */
static const char *const CPVN_GENRE_MIX_CONTAINS[] = {
    "lien khuc", "liên khúc",
    "tuyen tap", "tuyển tập",
    "nonstop", "non-stop", "non stop",
    "mixtape", "mashup", "compilation"
};

/* Leading navigation fillers stripped from extracted query (if remainder is non-empty). */
static const char *const CPVN_NAV_FILLERS[] = {
    "dia chi", "địa chỉ",
    "vi tri", "vị trí",
    "noi", "nơi",
    "den", "đến",
    "toi", "tới",
    "tai", "tại"
};

/* Driving POI keywords for nearby navigation detection. */
static const char *const CPVN_POI_KEYWORDS[] = {
    "trung tam thuong mai", "trung tâm thương mại",
    "cua hang tien loi", "cửa hàng tiện lợi",
    "tram dung nghi", "trạm dừng nghỉ",
    "cho do xe", "chỗ đỗ xe",
    "cho gui xe", "chỗ gửi xe",
    "bai do xe", "bãi đỗ xe",
    "bai gui xe", "bãi gửi xe",
    "cho do xang", "chỗ đổ xăng",
    "cay xang", "cây xăng",
    "tram xang", "trạm xăng",
    "do xang", "đổ xăng",
    "tram sac", "trạm sạc",
    "sac dien", "sạc điện",
    "nha hang", "nhà hàng",
    "quan com", "quán cơm",
    "quan pho", "quán phở",
    "quan bun", "quán bún",
    "quan an", "quán ăn",
    "tra sua", "trà sữa",
    "ca phe", "cà phê",
    "cafe",
    "rua xe", "rửa xe",
    "sua xe", "sửa xe",
    "va lop", "vá lốp",
    "lam lop", "làm lốp",
    "gara",
    "benh vien", "bệnh viện",
    "phong kham", "phòng khám",
    "nha thuoc", "nhà thuốc",
    "hieu thuoc", "hiệu thuốc",
    "ngan hang", "ngân hàng",
    "atm",
    "sieu thi", "siêu thị",
    "khach san", "khách sạn",
    "nha nghi", "nhà nghỉ",
    "cong an", "công an",
    "buu dien", "bưu điện",
    "chợ"
};

static const char *const CPVN_POI_FIND_PREFIXES[] = {
    "tim kiem", "tìm kiếm",
    "tim cho", "tìm chỗ",
    "tim", "tìm",
    "kiem", "kiếm"
};

/* Leading filler words stripped from extracted music queries (longest-first, max 3 passes, non-empty remainder only). */
static const char *const CPVN_MUSIC_FILLERS[] = {
    "bai hat", "bài hát",
    "ca khuc", "ca khúc",
    "ban nhac", "bản nhạc",
    "ca si", "ca sĩ",
    "cua", "của",
    "bai", "bài"
};

/* Polite infixes stripped ONLY when immediately followed by bài/bài hát/nhạc/ca khúc/bản nhạc. */
static const char *const CPVN_MUSIC_POLITE_BEFORE_NOUN[] = {
    "giup minh", "giúp mình",
    "gium minh", "giùm mình",
    "giup anh", "giúp anh",
    "giup toi", "giúp tôi",
    "gium anh", "giùm anh",
    "gium toi", "giùm tôi",
    "ho anh", "hộ anh",
    "ho toi", "hộ tôi",
    "cho minh", "cho mình",
    "cho anh",
    "cho toi", "cho tôi"
};

static const char *const CPVN_MUSIC_NOUN_AFTER_POLITE[] = {
    "bai hat", "bài hát",
    "ca khuc", "ca khúc",
    "ban nhac", "bản nhạc",
    "bai", "bài",
    "nhac", "nhạc"
};

static int cpvn_is_norm_boundary_byte(unsigned char c) {
    return c == '\0' || c == ' ' || cpvn_is_ascii_trim_punct(c);
}

static int cpvn_starts_with_word(const char *norm, size_t norm_len, const char *phrase) {
    size_t plen = strlen(phrase);
    if (norm_len < plen) {
        return 0;
    }
    if (strncmp(norm, phrase, plen) != 0) {
        return 0;
    }
    return (norm_len == plen) || cpvn_is_norm_boundary_byte((unsigned char)norm[plen]);
}

static int cpvn_ends_with_word(const char *norm, size_t norm_len, const char *phrase, size_t *match_start_out) {
    size_t plen = strlen(phrase);
    size_t start;
    if (norm_len < plen) {
        return 0;
    }
    start = norm_len - plen;
    if (strcmp(norm + start, phrase) != 0) {
        return 0;
    }
    if (start > 0 && !cpvn_is_norm_boundary_byte((unsigned char)norm[start - 1])) {
        return 0;
    }
    if (match_start_out) {
        *match_start_out = start;
    }
    return 1;
}

static int cpvn_contains_word_phrase(const char *norm, size_t norm_len, const char *phrase) {
    size_t plen = strlen(phrase);
    size_t pos = 0;
    while (pos + plen <= norm_len) {
        const char *hit = strstr(norm + pos, phrase);
        size_t idx;
        int left_ok;
        int right_ok;
        if (hit == NULL) {
            return 0;
        }
        idx = (size_t)(hit - norm);
        left_ok = (idx == 0) || cpvn_is_norm_boundary_byte((unsigned char)norm[idx - 1]);
        right_ok = (idx + plen == norm_len) || cpvn_is_norm_boundary_byte((unsigned char)norm[idx + plen]);
        if (left_ok && right_ok) {
            return 1;
        }
        pos = idx + 1;
    }
    return 0;
}

static int cpvn_strip_one_leading_list(char *buf, const char *const *list, size_t list_count) {
    size_t len = strlen(buf);
    size_t start;
    size_t end;
    char norm[CPVN_NORM_BUF_CAP];
    size_t orig_end_map[CPVN_NORM_BUF_CAP];
    int norm_len_i;
    size_t norm_len;
    size_t i;

    cpvn_trim_bounds(buf, len, &start, &end);
    if (start >= end || (end - start) >= CPVN_NORM_BUF_CAP) {
        return 0;
    }
    norm_len_i = cpvn_normalize_with_map(buf + start, end - start, norm, orig_end_map, sizeof(norm));
    if (norm_len_i <= 0) {
        return 0;
    }
    norm_len = (size_t)norm_len_i;

    for (i = 0; i < list_count; ++i) {
        const char *p = list[i];
        size_t plen = strlen(p);
        if (norm_len > plen && strncmp(norm, p, plen) == 0 &&
            cpvn_is_norm_boundary_byte((unsigned char)norm[plen])) {
            size_t orig_after = orig_end_map[plen - 1];
            size_t rem_start;
            size_t rem_end;
            if (orig_after >= (end - start)) {
                continue;
            }
            cpvn_trim_bounds(buf + start + orig_after, (end - start) - orig_after, &rem_start, &rem_end);
            if (rem_start < rem_end) {
                size_t new_len = rem_end - rem_start;
                memmove(buf, buf + start + orig_after + rem_start, new_len);
                buf[new_len] = '\0';
                return 1;
            }
        }
    }
    return 0;
}

static int cpvn_strip_one_trailing_list(char *buf, const char *const *list, size_t list_count) {
    size_t len = strlen(buf);
    size_t start;
    size_t end;
    char norm[CPVN_NORM_BUF_CAP];
    size_t orig_end_map[CPVN_NORM_BUF_CAP];
    int norm_len_i;
    size_t norm_len;
    size_t i;

    cpvn_trim_bounds(buf, len, &start, &end);
    if (start >= end || (end - start) >= CPVN_NORM_BUF_CAP) {
        return 0;
    }
    norm_len_i = cpvn_normalize_with_map(buf + start, end - start, norm, orig_end_map, sizeof(norm));
    if (norm_len_i <= 0) {
        return 0;
    }
    norm_len = (size_t)norm_len_i;

    for (i = 0; i < list_count; ++i) {
        size_t match_start = 0;
        if (cpvn_ends_with_word(norm, norm_len, list[i], &match_start) && match_start > 0) {
            size_t orig_cut = orig_end_map[match_start - 1];
            size_t rem_start;
            size_t rem_end;
            if (orig_cut == 0 || orig_cut > (end - start)) {
                continue;
            }
            cpvn_trim_bounds(buf + start, orig_cut, &rem_start, &rem_end);
            if (rem_start < rem_end) {
                size_t new_len = rem_end - rem_start;
                memmove(buf, buf + start + rem_start, new_len);
                buf[new_len] = '\0';
                return 1;
            }
        }
    }
    return 0;
}

static void cpvn_strip_leading_wrappers(char *buf) {
    int pass;
    for (pass = 0; pass < 4; ++pass) {
        if (!cpvn_strip_one_leading_list(buf,
                                         CPVN_LEADING_WRAPPERS,
                                         sizeof(CPVN_LEADING_WRAPPERS) / sizeof(CPVN_LEADING_WRAPPERS[0]))) {
            break;
        }
    }
}

static void cpvn_strip_music_trailing_and_platform(char *query, cpvn_intent_t *intent_inout) {
    int pass;
    int got_platform = 0;
    for (pass = 0; pass < 4; ++pass) {
        size_t len = strlen(query);
        size_t start;
        size_t end;
        char norm[CPVN_NORM_BUF_CAP];
        size_t orig_end_map[CPVN_NORM_BUF_CAP];
        int norm_len_i;
        size_t norm_len;
        size_t i;
        int changed = 0;

        if (cpvn_strip_one_trailing_list(query,
                                         CPVN_MUSIC_TRAILING,
                                         sizeof(CPVN_MUSIC_TRAILING) / sizeof(CPVN_MUSIC_TRAILING[0]))) {
            changed = 1;
            continue;
        }
        if (got_platform) {
            break;
        }
        cpvn_trim_bounds(query, len, &start, &end);
        if (start >= end || (end - start) >= CPVN_NORM_BUF_CAP) {
            break;
        }
        norm_len_i = cpvn_normalize_with_map(query + start, end - start, norm, orig_end_map, sizeof(norm));
        if (norm_len_i <= 0) {
            break;
        }
        norm_len = (size_t)norm_len_i;
        for (i = 0; i < sizeof(CPVN_MUSIC_PLATFORM_SUFFIXES) / sizeof(CPVN_MUSIC_PLATFORM_SUFFIXES[0]); ++i) {
            size_t match_start = 0;
            if (cpvn_ends_with_word(norm, norm_len, CPVN_MUSIC_PLATFORM_SUFFIXES[i].phrase, &match_start) &&
                match_start > 0) {
                size_t orig_cut = orig_end_map[match_start - 1];
                size_t rem_start;
                size_t rem_end;
                cpvn_trim_bounds(query + start, orig_cut, &rem_start, &rem_end);
                if (rem_start < rem_end) {
                    size_t new_len = rem_end - rem_start;
                    memmove(query, query + start + rem_start, new_len);
                    query[new_len] = '\0';
                    if (intent_inout) {
                        *intent_inout = CPVN_MUSIC_PLATFORM_SUFFIXES[i].intent;
                    }
                    got_platform = 1;
                    changed = 1;
                    break;
                }
            }
        }
        if (!changed) {
            break;
        }
    }
}

static int cpvn_is_music_genre_query(const char *query) {
    char norm[CPVN_MAX_QUERY_LEN];
    size_t orig_end_map[CPVN_MAX_QUERY_LEN];
    int nlen;
    size_t i;
    if (query == NULL || query[0] == '\0') {
        return 0;
    }
    nlen = cpvn_normalize_with_map(query, strlen(query), norm, orig_end_map, sizeof(norm));
    if (nlen <= 0) {
        return 0;
    }
    for (i = 0; i < sizeof(CPVN_MUSIC_GENRES) / sizeof(CPVN_MUSIC_GENRES[0]); ++i) {
        if (cpvn_starts_with_word(norm, (size_t)nlen, CPVN_MUSIC_GENRES[i])) {
            return 1;
        }
    }
    return 0;
}

int cpvn_is_genre_mix_query(const char *query) {
    char norm[CPVN_MAX_QUERY_LEN];
    size_t orig_end_map[CPVN_MAX_QUERY_LEN];
    int nlen;
    size_t ulen;
    size_t i;
    const char *rest;
    size_t rest_len;
    int has_nhac_prefix = 0;

    if (query == NULL || query[0] == '\0') {
        return 0;
    }
    nlen = cpvn_normalize_with_map(query, strlen(query), norm, orig_end_map, sizeof(norm));
    if (nlen <= 0) {
        return 0;
    }
    ulen = (size_t)nlen;

    for (i = 0; i < sizeof(CPVN_GENRE_MIX_STARTERS) / sizeof(CPVN_GENRE_MIX_STARTERS[0]); ++i) {
        if (cpvn_starts_with_word(norm, ulen, CPVN_GENRE_MIX_STARTERS[i])) {
            return 1;
        }
    }
    for (i = 0; i < sizeof(CPVN_GENRE_MIX_CONTAINS) / sizeof(CPVN_GENRE_MIX_CONTAINS[0]); ++i) {
        if (cpvn_contains_word_phrase(norm, ulen, CPVN_GENRE_MIX_CONTAINS[i])) {
            return 1;
        }
    }

    rest = norm;
    rest_len = ulen;
    if (ulen > 5 && strncmp(norm, "nhac ", 5) == 0) {
        has_nhac_prefix = 1;
        rest = norm + 5;
        rest_len = ulen - 5;
    } else if (ulen > 7 && strncmp(norm, "nhạc ", 7) == 0) {
        has_nhac_prefix = 1;
        rest = norm + 7;
        rest_len = ulen - 7;
    }

    if (has_nhac_prefix) {
        if (cpvn_starts_with_word(rest, rest_len, "trinh") ||
            cpvn_starts_with_word(rest, rest_len, "trịnh") ||
            cpvn_starts_with_word(rest, rest_len, "viet") ||
            cpvn_starts_with_word(rest, rest_len, "việt")) {
            return 1;
        }
        for (i = 0; i < sizeof(CPVN_GENRE_MIX_STARTERS) / sizeof(CPVN_GENRE_MIX_STARTERS[0]); ++i) {
            if (cpvn_starts_with_word(rest, rest_len, CPVN_GENRE_MIX_STARTERS[i])) {
                return 1;
            }
        }
        for (i = 0; i < sizeof(CPVN_MUSIC_GENRES) / sizeof(CPVN_MUSIC_GENRES[0]); ++i) {
            if (cpvn_starts_with_word(rest, rest_len, CPVN_MUSIC_GENRES[i])) {
                return 1;
            }
        }
        return 0;
    }

    for (i = 0; i < sizeof(CPVN_STANDALONE_GENRES) / sizeof(CPVN_STANDALONE_GENRES[0]); ++i) {
        if (cpvn_starts_with_word(norm, ulen, CPVN_STANDALONE_GENRES[i])) {
            return 1;
        }
    }
    for (i = 0; i < sizeof(CPVN_MUSIC_GENRES) / sizeof(CPVN_MUSIC_GENRES[0]); ++i) {
        if (strcmp(norm, CPVN_MUSIC_GENRES[i]) == 0) {
            return 1;
        }
    }
    return 0;
}

static void cpvn_clean_music_query(char *query, int prefix_ended_with_nhac) {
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

        /* Strip polite phrases ONLY when immediately followed by bài/bài hát/nhạc/ca khúc/bản nhạc. */
        for (f = 0; f < sizeof(CPVN_MUSIC_POLITE_BEFORE_NOUN) / sizeof(CPVN_MUSIC_POLITE_BEFORE_NOUN[0]); ++f) {
            const char *fp = CPVN_MUSIC_POLITE_BEFORE_NOUN[f];
            size_t flen = strlen(fp);
            if (norm_len > flen && strncmp(norm, fp, flen) == 0 && norm[flen] == ' ') {
                const char *after = norm + flen + 1;
                size_t after_len = norm_len - (flen + 1);
                size_t k;
                int followed_by_noun = 0;
                for (k = 0; k < sizeof(CPVN_MUSIC_NOUN_AFTER_POLITE) / sizeof(CPVN_MUSIC_NOUN_AFTER_POLITE[0]); ++k) {
                    if (cpvn_starts_with_word(after, after_len, CPVN_MUSIC_NOUN_AFTER_POLITE[k])) {
                        followed_by_noun = 1;
                        break;
                    }
                }
                if (followed_by_noun) {
                    size_t orig_after = orig_end_map[flen];
                    size_t rem_start;
                    size_t rem_end;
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
        }
        if (stripped) {
            continue;
        }

        /* Strip safe leading fillers (never strip 'nhạc' if followed by genre/mood!). */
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
        if (stripped) {
            continue;
        }
        if (norm_len > 5 && (strncmp(norm, "nhac ", 5) == 0)) {
            size_t orig_after = orig_end_map[4];
            if (orig_after < (end - start) && !cpvn_is_music_genre_query(query + start + orig_after)) {
                size_t rem_start;
                size_t rem_end;
                cpvn_trim_bounds(query + start + orig_after, (end - start) - orig_after, &rem_start, &rem_end);
                if (rem_start < rem_end) {
                    size_t new_len = rem_end - rem_start;
                    memmove(query, query + start + orig_after + rem_start, new_len);
                    query[new_len] = '\0';
                    stripped = 1;
                }
            }
        } else if (norm_len > 7 && strncmp(norm, "nhạc ", 7) == 0) {
            size_t orig_after = orig_end_map[6];
            if (orig_after < (end - start) && !cpvn_is_music_genre_query(query + start + orig_after)) {
                size_t rem_start;
                size_t rem_end;
                cpvn_trim_bounds(query + start + orig_after, (end - start) - orig_after, &rem_start, &rem_end);
                if (rem_start < rem_end) {
                    size_t new_len = rem_end - rem_start;
                    memmove(query, query + start + orig_after + rem_start, new_len);
                    query[new_len] = '\0';
                    stripped = 1;
                }
            }
        }
        if (!stripped) {
            break;
        }
    }

    /* Smart genre/mood preservation when the matched prefix ended with 'nhạc'. */
    if (prefix_ended_with_nhac && query[0] != '\0') {
        char norm[CPVN_MAX_QUERY_LEN];
        size_t orig_end_map[CPVN_MAX_QUERY_LEN];
        int nlen = cpvn_normalize_with_map(query, strlen(query), norm, orig_end_map, sizeof(norm));
        if (nlen > 0 &&
            !cpvn_starts_with_word(norm, (size_t)nlen, "nhac") &&
            !cpvn_starts_with_word(norm, (size_t)nlen, "nhạc") &&
            cpvn_is_music_genre_query(query)) {
            static const char NHAC_PREFIX[] = "nhạc ";
            size_t p_len = sizeof(NHAC_PREFIX) - 1;
            size_t q_len = strlen(query);
            if (p_len + q_len < CPVN_MAX_QUERY_LEN) {
                memmove(query + p_len, query, q_len + 1);
                memcpy(query, NHAC_PREFIX, p_len);
            }
        }
    }
}

static int cpvn_match_exact_rules(const char *norm, cpvn_intent_t *intent_out) {
    size_t i;
    size_t exact_count = sizeof(CPVN_EXACT_RULES) / sizeof(CPVN_EXACT_RULES[0]);
    for (i = 0; i < exact_count; ++i) {
        if (strcmp(norm, CPVN_EXACT_RULES[i].phrase) == 0) {
            *intent_out = CPVN_EXACT_RULES[i].intent;
            return 1;
        }
    }
    return 0;
}

static int cpvn_parse_vn_number_0_100(const char *norm, int *val_out) {
    static const char *const PCT_SUFFIXES[] = {
        "phan tram", "phần trăm"
    };
    char buf[128];
    size_t len;
    size_t i;
    char *toks[4];
    int ntok = 0;
    char *p;

    if (norm == NULL || val_out == NULL) {
        return 0;
    }
    len = strlen(norm);
    while (len > 0 && norm[len - 1] == ' ') len--;
    if (len == 0 || len >= sizeof(buf)) {
        return 0;
    }
    memcpy(buf, norm, len);
    buf[len] = '\0';

    /* Strip optional trailing '%' or 'phần trăm' / 'phan tram' */
    if (len > 0 && buf[len - 1] == '%') {
        buf[--len] = '\0';
        while (len > 0 && buf[len - 1] == ' ') buf[--len] = '\0';
    } else {
        for (i = 0; i < sizeof(PCT_SUFFIXES) / sizeof(PCT_SUFFIXES[0]); ++i) {
            size_t mstart = 0;
            if (cpvn_ends_with_word(buf, len, PCT_SUFFIXES[i], &mstart) && mstart > 0) {
                len = mstart;
                buf[len] = '\0';
                while (len > 0 && buf[len - 1] == ' ') buf[--len] = '\0';
                break;
            }
        }
    }
    if (len == 0) {
        return 0;
    }

    /* Symbolic volume aliases */
    if (strcmp(buf, "toi da") == 0 || strcmp(buf, "tối đa") == 0 ||
        strcmp(buf, "max") == 0 || strcmp(buf, "het co") == 0 || strcmp(buf, "hết cỡ") == 0) {
        *val_out = 100;
        return 1;
    }
    if (strcmp(buf, "toi thieu") == 0 || strcmp(buf, "tối thiểu") == 0 ||
        strcmp(buf, "min") == 0) {
        *val_out = 10;
        return 1;
    }
    if (strcmp(buf, "mot nua") == 0 || strcmp(buf, "một nửa") == 0 ||
        strcmp(buf, "nua") == 0 || strcmp(buf, "nửa") == 0 ||
        strcmp(buf, "giua") == 0 || strcmp(buf, "giữa") == 0) {
        *val_out = 50;
        return 1;
    }

    /* Pure ASCII integer */
    {
        int all_digits = 1;
        int v = 0;
        for (i = 0; i < len; ++i) {
            if (buf[i] < '0' || buf[i] > '9') {
                all_digits = 0;
                break;
            }
            if (v < 10000) {
                v = v * 10 + (buf[i] - '0');
            }
        }
        if (all_digits) {
            *val_out = (v > 100) ? 100 : v;
            return 1;
        }
    }

    /* Spoken Vietnamese numbers 0..100 */
    p = buf;
    while (*p != '\0') {
        while (*p == ' ') p++;
        if (*p == '\0') break;
        if (ntok >= 4) return 0;
        toks[ntok++] = p;
        while (*p != '\0' && *p != ' ') p++;
        if (*p == ' ') *p++ = '\0';
    }
    if (ntok == 0) {
        return 0;
    }

    /* Helper inline via macro to match 0..9 (+ variants when allow_var!=0) */
#define CPVN_VOL_DIGIT(str, allow_var, out_d) do { \
    const char *_s = (str); \
    if (strcmp(_s, "khong") == 0 || strcmp(_s, "không") == 0) { (out_d) = 0; } \
    else if (strcmp(_s, "mot") == 0 || strcmp(_s, "một") == 0 || ((allow_var) && strcmp(_s, "mốt") == 0)) { (out_d) = 1; } \
    else if (strcmp(_s, "hai") == 0) { (out_d) = 2; } \
    else if (strcmp(_s, "ba") == 0) { (out_d) = 3; } \
    else if (strcmp(_s, "bon") == 0 || strcmp(_s, "bốn") == 0 || ((allow_var) && (strcmp(_s, "tu") == 0 || strcmp(_s, "tư") == 0))) { (out_d) = 4; } \
    else if (strcmp(_s, "nam") == 0 || strcmp(_s, "năm") == 0 || ((allow_var) && (strcmp(_s, "lam") == 0 || strcmp(_s, "lăm") == 0))) { (out_d) = 5; } \
    else if (strcmp(_s, "sau") == 0 || strcmp(_s, "sáu") == 0) { (out_d) = 6; } \
    else if (strcmp(_s, "bay") == 0 || strcmp(_s, "bảy") == 0 || strcmp(_s, "bẩy") == 0) { (out_d) = 7; } \
    else if (strcmp(_s, "tam") == 0 || strcmp(_s, "tám") == 0) { (out_d) = 8; } \
    else if (strcmp(_s, "chin") == 0 || strcmp(_s, "chín") == 0) { (out_d) = 9; } \
    else { (out_d) = -1; } \
} while (0)

    if (ntok == 1) {
        int d = -1;
        if (strcmp(toks[0], "muoi") == 0 || strcmp(toks[0], "mười") == 0) {
            *val_out = 10;
            return 1;
        }
        if (strcmp(toks[0], "tram") == 0 || strcmp(toks[0], "trăm") == 0) {
            *val_out = 100;
            return 1;
        }
        CPVN_VOL_DIGIT(toks[0], 0, d);
        if (d >= 0) {
            *val_out = d;
            return 1;
        }
        return 0;
    }
    if (ntok == 2) {
        int d0 = -1;
        int d1 = -1;
        /* 'một trăm' -> 100 */
        if ((strcmp(toks[0], "mot") == 0 || strcmp(toks[0], "một") == 0) &&
            (strcmp(toks[1], "tram") == 0 || strcmp(toks[1], "trăm") == 0)) {
            *val_out = 100;
            return 1;
        }
        /* 'mười <1..9/lăm/tư>' -> 11..19 */
        if (strcmp(toks[0], "muoi") == 0 || strcmp(toks[0], "mười") == 0) {
            CPVN_VOL_DIGIT(toks[1], 1, d1);
            if (d1 >= 1 && d1 <= 9) {
                *val_out = 10 + d1;
                return 1;
            }
            return 0;
        }
        /* '<2..9> mươi' -> 20..90 */
        CPVN_VOL_DIGIT(toks[0], 0, d0);
        if (d0 >= 2 && d0 <= 9 && (strcmp(toks[1], "muoi") == 0 || strcmp(toks[1], "mươi") == 0)) {
            *val_out = d0 * 10;
            return 1;
        }
        /* Compact '<2..9> <1..9/mốt/tư/lăm>' e.g. 'năm lăm' -> 55, 'hai mốt' -> 21 */
        if (d0 >= 2 && d0 <= 9) {
            CPVN_VOL_DIGIT(toks[1], 1, d1);
            if (d1 >= 1 && d1 <= 9) {
                *val_out = d0 * 10 + d1;
                return 1;
            }
        }
        return 0;
    }
    if (ntok == 3) {
        int d0 = -1;
        int d1 = -1;
        CPVN_VOL_DIGIT(toks[0], 0, d0);
        CPVN_VOL_DIGIT(toks[2], 1, d1);
        if (d0 >= 2 && d0 <= 9 &&
            (strcmp(toks[1], "muoi") == 0 || strcmp(toks[1], "mươi") == 0) &&
            d1 >= 1 && d1 <= 9) {
            *val_out = d0 * 10 + d1;
            return 1;
        }
        return 0;
    }

#undef CPVN_VOL_DIGIT
    return 0;
}

static int cpvn_try_match_volume_set(const char *norm, char *query_out, size_t query_cap) {
    static const char *const CONNECTORS[] = {
        "muc", "mức", "len", "lên", "xuong", "xuống",
        "toi", "tới", "den", "đến", "la", "là", "o", "ở"
    };
    size_t norm_len = strlen(norm);
    size_t i;
    for (i = 0; i < sizeof(CPVN_VOLUME_SET_PREFIXES) / sizeof(CPVN_VOLUME_SET_PREFIXES[0]); ++i) {
        const char *p = CPVN_VOLUME_SET_PREFIXES[i];
        size_t plen = strlen(p);
        if (norm_len > plen && strncmp(norm, p, plen) == 0 && norm[plen] == ' ') {
            const char *rest = norm + plen + 1;
            size_t rlen;
            size_t c;
            int val = 0;
            while (*rest == ' ') rest++;
            rlen = strlen(rest);
            for (c = 0; c < sizeof(CONNECTORS) / sizeof(CONNECTORS[0]); ++c) {
                if (cpvn_starts_with_word(rest, rlen, CONNECTORS[c])) {
                    rest += strlen(CONNECTORS[c]);
                    break;
                }
            }
            while (*rest == ' ') rest++;
            if (cpvn_parse_vn_number_0_100(rest, &val)) {
                if (val < 0) val = 0;
                if (val > 100) val = 100;
                snprintf(query_out, query_cap, "%d", val);
                return 1;
            }
        }
    }
    return 0;
}

static int cpvn_match_open_app_norm(const char *norm, char *key_out, size_t key_cap) {
    size_t norm_len = strlen(norm);
    const char *rest = NULL;
    int verb_kind = 0; /* 1=general, 2=xem, 3=kiem_tra */
    size_t i;

    for (i = 0; i < sizeof(CPVN_OPEN_APP_VERBS) / sizeof(CPVN_OPEN_APP_VERBS[0]); ++i) {
        const char *v = CPVN_OPEN_APP_VERBS[i];
        size_t vlen = strlen(v);
        if (norm_len > vlen && strncmp(norm, v, vlen) == 0 && norm[vlen] == ' ') {
            rest = norm + vlen + 1;
            verb_kind = 1;
            break;
        }
    }
    if (!rest) {
        if (norm_len > 4 && strncmp(norm, "xem ", 4) == 0) {
            rest = norm + 4;
            verb_kind = 2;
        } else if (norm_len > 9 && strncmp(norm, "kiem tra ", 9) == 0) {
            rest = norm + 9;
            verb_kind = 3;
        } else if (norm_len > 11 && strncmp(norm, "kiểm tra ", 11) == 0) {
            rest = norm + 11;
            verb_kind = 3;
        }
    }
    if (!rest) {
        return 0;
    }
    while (*rest == ' ') rest++;
    /* Allow optional polite infix after verb (e.g. 'mở giúp anh VietMap') */
    for (i = 0; i < sizeof(CPVN_OPEN_APP_INFIX_POLITE) / sizeof(CPVN_OPEN_APP_INFIX_POLITE[0]); ++i) {
        const char *ip = CPVN_OPEN_APP_INFIX_POLITE[i];
        size_t ilen = strlen(ip);
        if (strlen(rest) > ilen && strncmp(rest, ip, ilen) == 0 && rest[ilen] == ' ') {
            rest += ilen + 1;
            while (*rest == ' ') rest++;
            break;
        }
    }
    /* Strip optional 'ung dung ' / 'ứng dụng ' / 'app ' before app name */
    if (strncmp(rest, "ung dung ", 9) == 0 && strcmp(rest, "ung dung nhac") != 0) {
        rest += 9;
    } else if (strncmp(rest, "ứng dụng ", 13) == 0 && strcmp(rest, "ứng dụng nhạc") != 0) {
        rest += 13;
    } else if (strncmp(rest, "app ", 4) == 0) {
        rest += 4;
    }
    while (*rest == ' ') rest++;

    for (i = 0; i < sizeof(CPVN_APP_ALIASES) / sizeof(CPVN_APP_ALIASES[0]); ++i) {
        if (strcmp(rest, CPVN_APP_ALIASES[i].phrase) == 0) {
            if (verb_kind == 2 && !CPVN_APP_ALIASES[i].allow_xem) {
                return 0;
            }
            if (verb_kind == 3 && !CPVN_APP_ALIASES[i].allow_kiem_tra) {
                return 0;
            }
            cpvn_copy_utf8_safe(CPVN_APP_ALIASES[i].key, strlen(CPVN_APP_ALIASES[i].key), key_out, key_cap);
            return 1;
        }
    }
    return 0;
}

static int cpvn_try_stage_c_exact(const char *buf, cpvn_command_t *out) {
    char norm[CPVN_NORM_BUF_CAP];
    size_t orig_end_map[CPVN_NORM_BUF_CAP];
    size_t len = strlen(buf);
    int nlen;

    if (len == 0 || len >= CPVN_NORM_BUF_CAP) {
        return 0;
    }
    nlen = cpvn_normalize_with_map(buf, len, norm, orig_end_map, sizeof(norm));
    if (nlen <= 0) {
        return 0;
    }

    /* Check VOLUME_SET before exact VOLUME_UP/DOWN only if it actually parses a number */
    if (cpvn_try_match_volume_set(norm, out->query, CPVN_MAX_QUERY_LEN)) {
        out->intent = CPVN_INTENT_VOLUME_SET;
        return 1;
    }
    if (cpvn_match_exact_rules(norm, &out->intent)) {
        out->query[0] = '\0';
        return 1;
    }
    if (cpvn_match_open_app_norm(norm, out->query, CPVN_MAX_QUERY_LEN)) {
        out->intent = CPVN_INTENT_OPEN_APP;
        return 1;
    }
    return 0;
}

static int cpvn_has_poi_keyword(const char *norm, size_t norm_len) {
    size_t i;
    for (i = 0; i < sizeof(CPVN_POI_KEYWORDS) / sizeof(CPVN_POI_KEYWORDS[0]); ++i) {
        if (cpvn_contains_word_phrase(norm, norm_len, CPVN_POI_KEYWORDS[i])) {
            return 1;
        }
    }
    return 0;
}

static int cpvn_is_nearby_suffix(const char *norm, size_t norm_len) {
    return cpvn_ends_with_word(norm, norm_len, "gan day", NULL) ||
           cpvn_ends_with_word(norm, norm_len, "gần đây", NULL) ||
           cpvn_ends_with_word(norm, norm_len, "gan nhat", NULL) ||
           cpvn_ends_with_word(norm, norm_len, "gần nhất", NULL);
}

static void cpvn_rewrite_do_xang_poi(char *query) {
    static const char *const DO_XANG[] = {
        "cho do xang", "chỗ đổ xăng", "do xang", "đổ xăng"
    };
    size_t qlen = strlen(query);
    size_t start;
    size_t end;
    char norm[CPVN_MAX_QUERY_LEN];
    size_t orig_end_map[CPVN_MAX_QUERY_LEN];
    int nlen;
    size_t i;

    cpvn_trim_bounds(query, qlen, &start, &end);
    if (start >= end) {
        return;
    }
    nlen = cpvn_normalize_with_map(query + start, end - start, norm, orig_end_map, sizeof(norm));
    if (nlen <= 0) {
        return;
    }
    for (i = 0; i < sizeof(DO_XANG) / sizeof(DO_XANG[0]); ++i) {
        if (cpvn_starts_with_word(norm, (size_t)nlen, DO_XANG[i])) {
            size_t plen = strlen(DO_XANG[i]);
            size_t orig_after = orig_end_map[plen - 1];
            const char *suffix = query + start + orig_after;
            char tmp[CPVN_MAX_QUERY_LEN];
            int n = snprintf(tmp, sizeof(tmp), "cây xăng%s", suffix);
            if (n > 0 && (size_t)n < sizeof(tmp)) {
                cpvn_copy_utf8_safe(tmp, (size_t)n, query, CPVN_MAX_QUERY_LEN);
            }
            return;
        }
    }
}

static void cpvn_clean_nav_query(char *query) {
    int pass;
    for (pass = 0; pass < 3; ++pass) {
        if (!cpvn_strip_one_trailing_list(query,
                                          CPVN_NAV_TRAILING,
                                          sizeof(CPVN_NAV_TRAILING) / sizeof(CPVN_NAV_TRAILING[0]))) {
            break;
        }
    }
    (void)cpvn_strip_one_leading_list(query,
                                      CPVN_NAV_FILLERS,
                                      sizeof(CPVN_NAV_FILLERS) / sizeof(CPVN_NAV_FILLERS[0]));
    cpvn_rewrite_do_xang_poi(query);
    {
        char norm_q[CPVN_MAX_QUERY_LEN];
        if (cpvn_normalize_vn_spoken_numbers(query, norm_q, sizeof(norm_q)) >= 0) {
            cpvn_copy_utf8_safe(norm_q, strlen(norm_q), query, CPVN_MAX_QUERY_LEN);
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
        case CPVN_INTENT_OPEN_APP:
            return "OPEN_APP";
        case CPVN_INTENT_GO_HOME:
            return "GO_HOME";
        case CPVN_INTENT_VOLUME_UP:
            return "VOLUME_UP";
        case CPVN_INTENT_VOLUME_DOWN:
            return "VOLUME_DOWN";
        case CPVN_INTENT_VOLUME_MUTE:
            return "VOLUME_MUTE";
        case CPVN_INTENT_VOLUME_UNMUTE:
            return "VOLUME_UNMUTE";
        case CPVN_INTENT_VOLUME_SET:
            return "VOLUME_SET";
        case CPVN_INTENT_QUERY_TIME:
            return "QUERY_TIME";
        case CPVN_INTENT_QUERY_DATE:
            return "QUERY_DATE";
        default:
            return "UNKNOWN";
    }
}

int cpvn_parse_command(const char *utterance, cpvn_command_t *out) {
    size_t raw_len;
    size_t start;
    size_t end;
    size_t trimmed_len;
    char work[CPVN_NORM_BUF_CAP];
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

    trimmed_len = end - start;
    if (trimmed_len >= sizeof(work)) {
        cpvn_copy_utf8_safe(utterance + start, trimmed_len, work, sizeof(work));
    } else {
        memcpy(work, utterance + start, trimmed_len);
        work[trimmed_len] = '\0';
    }

    /* STAGE A: iterative leading conversational/polite wrapper stripping (max 4 passes) */
    cpvn_strip_leading_wrappers(work);

    /* STAGE B & C: exact rules, VOLUME_SET, OPEN_APP (unstripped first, then trailing stripped up to 3 passes) */
    if (trimmed_len < CPVN_NORM_BUF_CAP) {
        char exact_buf[CPVN_NORM_BUF_CAP];
        int pass;

        if (cpvn_try_stage_c_exact(work, out)) {
            return 0;
        }
        cpvn_copy_utf8_safe(work, strlen(work), exact_buf, sizeof(exact_buf));
        for (pass = 0; pass < 3; ++pass) {
            if (!cpvn_strip_one_trailing_list(exact_buf,
                                              CPVN_EXACT_TRAILING,
                                              sizeof(CPVN_EXACT_TRAILING) / sizeof(CPVN_EXACT_TRAILING[0]))) {
                break;
            }
            if (cpvn_try_stage_c_exact(exact_buf, out)) {
                return 0;
            }
        }
        /* Fallback: if 'đi em' / 'nhé em' / 'nha em' stripped too much (e.g. 'nhỏ đi em' -> 'nhỏ'), try stripping bare 'em' */
        {
            static const char *const BARE_EM[] = { "em" };
            char em_buf[CPVN_NORM_BUF_CAP];
            cpvn_copy_utf8_safe(work, strlen(work), em_buf, sizeof(em_buf));
            if (cpvn_strip_one_trailing_list(em_buf, BARE_EM, 1) && cpvn_try_stage_c_exact(em_buf, out)) {
                return 0;
            }
        }
    }

    /* Normalize working buffer for Stage D prefix & POI extraction */
    trimmed_len = strlen(work);
    if (trimmed_len == 0) {
        return 0;
    }
    norm_len_i = cpvn_normalize_with_map(work, trimmed_len, norm, orig_end_map, CPVN_NORM_BUF_CAP);
    if (norm_len_i <= 0) {
        return 0;
    }
    norm_len = (size_t)norm_len_i;

    /* STAGE D.1: Prefix commands (mandatory whitespace boundary and non-empty query) */
    {
        size_t prefix_count = sizeof(CPVN_PREFIX_RULES) / sizeof(CPVN_PREFIX_RULES[0]);
        for (i = 0; i < prefix_count; ++i) {
            const char *p = CPVN_PREFIX_RULES[i].phrase;
            size_t plen = strlen(p);
            if (norm_len == plen && strcmp(norm, p) == 0) {
                /* Matched a complete command prefix with no query; do not fall through to shorter prefix. */
                return 0;
            }
            if (norm_len > plen && strncmp(norm, p, plen) == 0 && norm[plen] == ' ') {
                size_t orig_after = orig_end_map[plen];
                size_t q_start;
                size_t q_end;
                if (orig_after >= trimmed_len) {
                    return 0;
                }
                cpvn_trim_bounds(work + orig_after, trimmed_len - orig_after, &q_start, &q_end);
                if (q_start < q_end) {
                    out->intent = CPVN_PREFIX_RULES[i].intent;
                    cpvn_copy_utf8_safe(work + orig_after + q_start,
                                        q_end - q_start,
                                        out->query,
                                        CPVN_MAX_QUERY_LEN);
                    if (out->intent == CPVN_INTENT_PLAY_YTMUSIC ||
                        out->intent == CPVN_INTENT_PLAY_YOUTUBE) {
                        cpvn_strip_music_trailing_and_platform(out->query, &out->intent);
                        cpvn_clean_music_query(out->query, CPVN_PREFIX_RULES[i].ends_with_nhac);
                    } else if (out->intent == CPVN_INTENT_NAVIGATE) {
                        cpvn_clean_nav_query(out->query);
                    }
                }
                return 0;
            }
        }
    }

    /* STAGE D.2: Verb-less & verb-prefixed music collection starters (keep keyword in query) */
    {
        static const char *const COLL_VERBS[] = {
            "mo", "mở", "phat", "phát", "nghe", "bat", "bật"
        };
        size_t keep_offset_norm = 0;
        size_t keep_offset_orig = 0;
        const char *cand_norm = norm;
        size_t cand_norm_len = norm_len;
        size_t v;
        for (v = 0; v < sizeof(COLL_VERBS) / sizeof(COLL_VERBS[0]); ++v) {
            size_t vlen = strlen(COLL_VERBS[v]);
            if (norm_len > vlen && strncmp(norm, COLL_VERBS[v], vlen) == 0 && norm[vlen] == ' ') {
                keep_offset_norm = vlen + 1;
                keep_offset_orig = orig_end_map[vlen];
                cand_norm = norm + keep_offset_norm;
                cand_norm_len = norm_len - keep_offset_norm;
                break;
            }
        }
        for (i = 0; i < sizeof(CPVN_MUSIC_KEEP_PREFIXES) / sizeof(CPVN_MUSIC_KEEP_PREFIXES[0]); ++i) {
            const char *kp = CPVN_MUSIC_KEEP_PREFIXES[i];
            size_t klen = strlen(kp);
            if (cand_norm_len > klen && strncmp(cand_norm, kp, klen) == 0 && cand_norm[klen] == ' ') {
                size_t q_start = 0;
                size_t q_end = 0;
                if (keep_offset_orig < trimmed_len) {
                    cpvn_trim_bounds(work + keep_offset_orig, trimmed_len - keep_offset_orig, &q_start, &q_end);
                    if (q_start < q_end) {
                        out->intent = CPVN_INTENT_PLAY_YTMUSIC;
                        cpvn_copy_utf8_safe(work + keep_offset_orig + q_start,
                                            q_end - q_start,
                                            out->query,
                                            CPVN_MAX_QUERY_LEN);
                        cpvn_strip_music_trailing_and_platform(out->query, &out->intent);
                        return 0;
                    }
                }
            }
        }
    }

    /* STAGE D.3: Nearby POI 'tim ...' patterns -> NAVIGATE */
    for (i = 0; i < sizeof(CPVN_POI_FIND_PREFIXES) / sizeof(CPVN_POI_FIND_PREFIXES[0]); ++i) {
        const char *fp = CPVN_POI_FIND_PREFIXES[i];
        size_t flen = strlen(fp);
        if (norm_len > flen && strncmp(norm, fp, flen) == 0 && norm[flen] == ' ') {
            const char *rest_norm = norm + flen + 1;
            size_t rest_len = norm_len - (flen + 1);
            /* Guard against music phrases */
            if (cpvn_starts_with_word(rest_norm, rest_len, "bai") ||
                cpvn_starts_with_word(rest_norm, rest_len, "bài") ||
                cpvn_starts_with_word(rest_norm, rest_len, "nhac") ||
                cpvn_starts_with_word(rest_norm, rest_len, "nhạc") ||
                cpvn_starts_with_word(rest_norm, rest_len, "youtube") ||
                cpvn_starts_with_word(rest_norm, rest_len, "ca khuc") ||
                cpvn_starts_with_word(rest_norm, rest_len, "ca khúc") ||
                cpvn_starts_with_word(rest_norm, rest_len, "video")) {
                return 0;
            }
            if (cpvn_has_poi_keyword(rest_norm, rest_len) || cpvn_is_nearby_suffix(rest_norm, rest_len)) {
                size_t orig_after = orig_end_map[flen];
                size_t q_start;
                size_t q_end;
                if (orig_after < trimmed_len) {
                    cpvn_trim_bounds(work + orig_after, trimmed_len - orig_after, &q_start, &q_end);
                    if (q_start < q_end) {
                        out->intent = CPVN_INTENT_NAVIGATE;
                        cpvn_copy_utf8_safe(work + orig_after + q_start,
                                            q_end - q_start,
                                            out->query,
                                            CPVN_MAX_QUERY_LEN);
                        cpvn_clean_nav_query(out->query);
                        return 0;
                    }
                }
            }
        }
    }

    /* STAGE D.4: Standalone '<POI> ... gan day / gan nhat' -> NAVIGATE */
    if (cpvn_has_poi_keyword(norm, norm_len) && cpvn_is_nearby_suffix(norm, norm_len)) {
        out->intent = CPVN_INTENT_NAVIGATE;
        cpvn_copy_utf8_safe(work, trimmed_len, out->query, CPVN_MAX_QUERY_LEN);
        cpvn_clean_nav_query(out->query);
        return 0;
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

int cpvn_extract_video_ids(const char *json,
                           char out_ids_flat[][CPVN_VIDEO_ID_LEN + 1],
                           size_t max_ids) {
    static const char KEY[] = "\"videoId\"";
    const char *p;
    size_t count = 0;

    if (json == NULL || out_ids_flat == NULL || max_ids == 0) {
        return -1;
    }

    p = json;
    while ((p = strstr(p, KEY)) != NULL && count < max_ids) {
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
            int dup = 0;
            for (i = 0; i < count; ++i) {
                if (memcmp(out_ids_flat[i], q, CPVN_VIDEO_ID_LEN) == 0) {
                    dup = 1;
                    break;
                }
            }
            if (!dup) {
                memcpy(out_ids_flat[count], q, CPVN_VIDEO_ID_LEN);
                out_ids_flat[count][CPVN_VIDEO_ID_LEN] = '\0';
                count++;
            }
            p = q + CPVN_VIDEO_ID_LEN + 1;
            continue;
        }

        p = q;
    }

    return (int)count;
}

int cpvn_extract_first_video_id(const char *json, char *video_id_out, size_t cap) {
    char single[1][CPVN_VIDEO_ID_LEN + 1];
    int n;

    if (json == NULL || video_id_out == NULL || cap < CPVN_VIDEO_ID_LEN + 1) {
        return -1;
    }
    video_id_out[0] = '\0';

    n = cpvn_extract_video_ids(json, single, 1);
    if (n == 1) {
        memcpy(video_id_out, single[0], CPVN_VIDEO_ID_LEN + 1);
        return 0;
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
           strcmp(s, "quan") == 0 || strcmp(s, "quận") == 0 ||
           strcmp(s, "phuong") == 0 || strcmp(s, "phường") == 0 ||
           strcmp(s, "xa") == 0 || strcmp(s, "xã") == 0 ||
           strcmp(s, "khu") == 0 ||
           strcmp(s, "toa") == 0 || strcmp(s, "tòa") == 0 ||
           strcmp(s, "km") == 0 || strcmp(s, "ql") == 0 || strcmp(s, "tl") == 0;
}

static int cpvn_is_pair_addr_kw(const cpvn_tok_t *prev, const cpvn_tok_t *cur) {
    if (!prev->low_ok || !cur->low_ok) return 0;
    return (strcmp(prev->low, "quoc") == 0 && strcmp(cur->low, "lo") == 0) ||
           (strcmp(prev->low, "quốc") == 0 && strcmp(cur->low, "lộ") == 0) ||
           (strcmp(prev->low, "tinh") == 0 && strcmp(cur->low, "lo") == 0) ||
           (strcmp(prev->low, "tỉnh") == 0 && strcmp(cur->low, "lộ") == 0) ||
           (strcmp(prev->low, "duong") == 0 && strcmp(cur->low, "so") == 0) ||
           (strcmp(prev->low, "đường") == 0 && strcmp(cur->low, "số") == 0) ||
           (strcmp(prev->low, "vanh") == 0 && strcmp(cur->low, "dai") == 0) ||
           (strcmp(prev->low, "vành") == 0 && strcmp(cur->low, "đai") == 0) ||
           (strcmp(prev->low, "cao") == 0 && strcmp(cur->low, "toc") == 0) ||
           (strcmp(prev->low, "cao") == 0 && strcmp(cur->low, "tốc") == 0) ||
           (strcmp(prev->low, "nha") == 0 && strcmp(cur->low, "so") == 0) ||
           (strcmp(prev->low, "nhà") == 0 && strcmp(cur->low, "số") == 0);
}

static int cpvn_is_slash_single(const cpvn_tok_t *t) {
    if (!t->low_ok) return 0;
    return strcmp(t->low, "xuyet") == 0 || strcmp(t->low, "xuyệt") == 0 ||
           strcmp(t->low, "xet") == 0 || strcmp(t->low, "xẹt") == 0 ||
           strcmp(t->low, "set") == 0 || strcmp(t->low, "sẹt") == 0 ||
           strcmp(t->low, "tren") == 0 || strcmp(t->low, "trên") == 0;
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
            /* Compact single tens digit after 'trăm': e.g. 'một trăm mốt' -> 110, 'ba trăm hai' -> 320, 'một trăm tư' -> 140.
             * Exclude 'năm'/'nam' so 'một trăm năm' (100 years) stays '100 năm'. */
            if (cpvn_parse_single_digit_word(&t2, 0, 1, &u) && u >= 1 && u <= 9 &&
                !(strcmp(t2.low, "nam") == 0 || strcmp(t2.low, "năm") == 0) &&
                (!t2.is_upper_start || cpvn_tok_is_unambig_unit_variant(&t2))) {
                *val_out = base + (unsigned int)(u * 10);
                *end_out = t2.end;
                return 1;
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
    int after_road_kw = 0;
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
                        /* Attach single uppercase road letter suffix (e.g. 'Quốc lộ một A' -> 'Quốc lộ 1A') */
                        if (after_road_kw && cpvn_tok_next_ws(src, src_len, &scan, &nxt) &&
                            (nxt.end - nxt.start) == 1 &&
                            src[nxt.start] >= 'A' && src[nxt.start] <= 'Z') {
                            if (cpvn_buf_append(pass1, sizeof(pass1), &out1, src + nxt.start, 1) < 0) {
                                dst[0] = '\0';
                                return -1;
                            }
                            seq_end = nxt.end;
                        }
                        pos = seq_end;
                        after_addr = 0;
                        after_road_kw = 0;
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
        after_road_kw = ((cur.low_ok && (strcmp(cur.low, "ql") == 0 || strcmp(cur.low, "tl") == 0)) ||
                         (has_prev && ws_gap && prev_tok.low_ok && cur.low_ok &&
                          ((strcmp(prev_tok.low, "quoc") == 0 && strcmp(cur.low, "lo") == 0) ||
                           (strcmp(prev_tok.low, "quốc") == 0 && strcmp(cur.low, "lộ") == 0) ||
                           (strcmp(prev_tok.low, "tinh") == 0 && strcmp(cur.low, "lo") == 0) ||
                           (strcmp(prev_tok.low, "tỉnh") == 0 && strcmp(cur.low, "lộ") == 0) ||
                           (strcmp(prev_tok.low, "cao") == 0 && strcmp(cur.low, "toc") == 0) ||
                           (strcmp(prev_tok.low, "cao") == 0 && strcmp(cur.low, "tốc") == 0))));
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
