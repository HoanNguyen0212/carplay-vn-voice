#ifndef CPVN_VOICE_CORE_H
#define CPVN_VOICE_CORE_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CPVN_MAX_QUERY_LEN 512
#define CPVN_VIDEO_ID_LEN 11

typedef enum {
    CPVN_INTENT_UNKNOWN = 0,
    CPVN_INTENT_NAVIGATE,
    CPVN_INTENT_NAV_STOP,
    CPVN_INTENT_PLAY_YTMUSIC,
    CPVN_INTENT_PLAY_YOUTUBE,
    CPVN_INTENT_MEDIA_PAUSE,
    CPVN_INTENT_MEDIA_PLAY,
    CPVN_INTENT_MEDIA_NEXT,
    CPVN_INTENT_MEDIA_PREV,
    CPVN_INTENT_OPEN_APP,
    CPVN_INTENT_GO_HOME,
    CPVN_INTENT_VOLUME_UP,
    CPVN_INTENT_VOLUME_DOWN,
    CPVN_INTENT_VOLUME_MUTE,
    CPVN_INTENT_VOLUME_UNMUTE,
    CPVN_INTENT_VOLUME_SET,
    CPVN_INTENT_QUERY_TIME,
    CPVN_INTENT_QUERY_DATE
} cpvn_intent_t;

typedef struct {
    cpvn_intent_t intent;
    char query[CPVN_MAX_QUERY_LEN];
} cpvn_command_t;

/* Return a static string name for an intent enum value. */
const char *cpvn_intent_name(cpvn_intent_t intent);

/*
 * Parse a UTF-8 Vietnamese voice utterance into an intent and optional query.
 * Handles accented and unaccented Vietnamese, mixed case, and surrounding
 * whitespace/punctuation.
 * Returns 0 on success (including CPVN_INTENT_UNKNOWN), -1 on NULL arguments.
 */
int cpvn_parse_command(const char *utterance, cpvn_command_t *out);

/*
 * Strict RFC-3986 percent-encoding for UTF-8 bytes.
 * Returns written byte count (excluding NUL), or -1 on error / tiny buffer.
 */
int cpvn_url_encode(const char *src, char *dst, size_t dst_cap);

/*
 * Build Google Maps driving directions deep link:
 *   comgooglemaps://?daddr=<encoded>&directionsmode=driving
 * Returns written byte count (excluding NUL), or -1 on error / empty query.
 */
int cpvn_build_gmaps_url(const char *query, char *dst, size_t dst_cap);

/*
 * Build InnerTube WEB_REMIX JSON search body for music.youtube.com/youtubei/v1/search
 * (hl=vi, gl=VN, optional songs-only filter when songs_only != 0).
 * Returns written byte count (excluding NUL), or -1 on error / empty query.
 */
int cpvn_build_ytm_search_body(const char *query, int songs_only, char *dst, size_t dst_cap);

/*
 * Return 1 if the music query represents a Vietnamese genre/mood/collection/mix
 * request (e.g. "nhạc remix", "nhạc bolero", "trịnh", "liên khúc ...",
 * "tuyển tập ...", "nonstop ..."), or 0 for specific song/artist queries.
 */
int cpvn_is_genre_mix_query(const char *query);

/*
 * Extract up to max_ids distinct valid 11-character [A-Za-z0-9_-] "videoId"
 * values from an InnerTube JSON response into out_ids_flat.
 * Returns number of extracted IDs (0..max_ids), or -1 on invalid args.
 */
int cpvn_extract_video_ids(const char *json,
                           char out_ids_flat[][CPVN_VIDEO_ID_LEN + 1],
                           size_t max_ids);

/*
 * Extract the first valid 11-character [A-Za-z0-9_-] "videoId" value from an
 * InnerTube JSON response.
 * Returns 0 on success, -1 if missing/invalid or cap < CPVN_VIDEO_ID_LEN + 1.
 */
int cpvn_extract_first_video_id(const char *json, char *video_id_out, size_t cap);

/*
 * Normalize unambiguous Vietnamese spoken numbers in a UTF-8 string while
 * preserving diacritics and capitalization of non-number words.
 * Converts linh/le/tram/nghin/muoi compounds, context-gated address numbers,
 * and sub-address slash connectors (xuyet/xet/set/gach cheo -> '/').
 * Proper place names without number structure or address cue stay untouched.
 * Returns written byte count (excluding NUL), or -1 on error / tiny buffer.
 */
int cpvn_normalize_vn_spoken_numbers(const char *src, char *dst, size_t dst_cap);

/*
 * Build YouTube Music watch URL: youtubemusic://music.youtube.com/watch?v=<id>
 * Validates video_id is exactly 11 chars matching [A-Za-z0-9_-].
 * Returns written byte count (excluding NUL), or -1 on invalid id / tiny buffer.
 */
int cpvn_build_ytm_watch_url(const char *video_id, char *dst, size_t dst_cap);

/*
 * Build YouTube Music AppLink URL:
 *   use_vnd_scheme != 0 -> vnd.youtube.music://music.youtube.com/watch?v=<id>...
 *   use_vnd_scheme == 0 -> youtubemusic://music.youtube.com/watch?v=<id>...
 *   include_radio_list != 0 appends &list=RDAMVM<id>&feature=applinks
 *   include_radio_list == 0 appends &feature=applinks
 * Validates video_id is exactly 11 chars matching [A-Za-z0-9_-].
 * Returns written byte count (excluding NUL), or -1 on invalid id / tiny buffer.
 */
int cpvn_build_ytm_applink_url(const char *video_id,
                               int use_vnd_scheme,
                               int include_radio_list,
                               char *dst,
                               size_t dst_cap);

/*
 * Build YouTube watch URL: youtube://watch?v=<id>
 * Validates video_id is exactly 11 chars matching [A-Za-z0-9_-].
 * Returns written byte count (excluding NUL), or -1 on invalid id / tiny buffer.
 */
int cpvn_build_yt_watch_url(const char *video_id, char *dst, size_t dst_cap);

/*
 * Build YouTube AppLink URL:
 *   use_vnd_scheme != 0 -> vnd.youtube://www.youtube.com/watch?v=<id>&feature=applinks
 *   use_vnd_scheme == 0 -> youtube://watch?v=<id>
 * Validates video_id is exactly 11 chars matching [A-Za-z0-9_-].
 * Returns written byte count (excluding NUL), or -1 on invalid id / tiny buffer.
 */
int cpvn_build_yt_applink_url(const char *video_id,
                              int use_vnd_scheme,
                              char *dst,
                              size_t dst_cap);

#ifdef __cplusplus
}
#endif

#endif /* CPVN_VOICE_CORE_H */
