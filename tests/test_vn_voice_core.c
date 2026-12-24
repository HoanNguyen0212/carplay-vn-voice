#include "../core/vn_voice_core.h"

#include <stdio.h>
#include <string.h>

static int g_tests_run = 0;
static int g_tests_failed = 0;

#define ASSERT_TRUE(cond, msg)                                                      \
    do {                                                                            \
        g_tests_run++;                                                              \
        if (!(cond)) {                                                              \
            fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, (msg));       \
            g_tests_failed++;                                                       \
        }                                                                           \
    } while (0)

#define ASSERT_INT_EQ(actual, expected, msg)                                        \
    do {                                                                            \
        int _a = (actual);                                                          \
        int _e = (expected);                                                        \
        g_tests_run++;                                                              \
        if (_a != _e) {                                                             \
            fprintf(stderr, "FAIL [%s:%d]: %s (got %d, expected %d)\n",             \
                    __FILE__, __LINE__, (msg), _a, _e);                             \
            g_tests_failed++;                                                       \
        }                                                                           \
    } while (0)

#define ASSERT_STR_EQ(actual, expected, msg)                                        \
    do {                                                                            \
        const char *_a = (actual);                                                  \
        const char *_e = (expected);                                                \
        g_tests_run++;                                                              \
        if (strcmp(_a, _e) != 0) {                                                  \
            fprintf(stderr, "FAIL [%s:%d]: %s (got '%s', expected '%s')\n",         \
                    __FILE__, __LINE__, (msg), _a, _e);                             \
            g_tests_failed++;                                                       \
        }                                                                           \
    } while (0)

static void check_parse(const char *input,
                        cpvn_intent_t expected_intent,
                        const char *expected_query,
                        const char *label) {
    cpvn_command_t cmd;
    int rc = cpvn_parse_command(input, &cmd);
    ASSERT_INT_EQ(rc, 0, label);
    ASSERT_INT_EQ((int)cmd.intent, (int)expected_intent, label);
    ASSERT_STR_EQ(cmd.query, expected_query, label);
}

static void test_navigation_intents(void) {
    check_parse("chi duong toi San bay Tan Son Nhat", CPVN_INTENT_NAVIGATE, "San bay Tan Son Nhat", "nav unaccented chi duong toi");
    check_parse("chi duong den Ho Hoan Kiem", CPVN_INTENT_NAVIGATE, "Ho Hoan Kiem", "nav unaccented chi duong den");
    check_parse("chỉ đường tới Sân bay Tân Sơn Nhất", CPVN_INTENT_NAVIGATE, "Sân bay Tân Sơn Nhất", "nav accented chi duong toi");
    check_parse("CHỈ ĐƯỜNG ĐẾN Hồ Hoàn Kiếm!", CPVN_INTENT_NAVIGATE, "Hồ Hoàn Kiếm", "nav uppercase accented + punct");
    check_parse("dan duong toi Benh vien Bach Mai", CPVN_INTENT_NAVIGATE, "Benh vien Bach Mai", "nav dan duong toi");
    check_parse("dan duong den Ho Hoan Kiem", CPVN_INTENT_NAVIGATE, "Ho Hoan Kiem", "nav dan duong den");
    check_parse("Dẫn đường tới Bệnh viện Bạch Mai.", CPVN_INTENT_NAVIGATE, "Bệnh viện Bạch Mai", "nav accented dan duong toi");
    check_parse("dẫn đường đến Sân bay Tân Sơn Nhất?", CPVN_INTENT_NAVIGATE, "Sân bay Tân Sơn Nhất", "nav accented dan duong den");
    check_parse("di toi Ho Hoan Kiem", CPVN_INTENT_NAVIGATE, "Ho Hoan Kiem", "nav di toi");
    check_parse("di den San bay Tan Son Nhat", CPVN_INTENT_NAVIGATE, "San bay Tan Son Nhat", "nav di den");
    check_parse("Đi tới Bệnh viện Bạch Mai", CPVN_INTENT_NAVIGATE, "Bệnh viện Bạch Mai", "nav accented di toi");
    check_parse("ĐI ĐẾN Hồ Hoàn Kiếm…", CPVN_INTENT_NAVIGATE, "Hồ Hoàn Kiếm", "nav uppercase DI DEN + ellipsis");
    check_parse("tim duong toi Benh vien Bach Mai", CPVN_INTENT_NAVIGATE, "Benh vien Bach Mai", "nav tim duong toi");
    check_parse("tim duong den San bay Tan Son Nhat", CPVN_INTENT_NAVIGATE, "San bay Tan Son Nhat", "nav tim duong den");
    check_parse("Tìm đường tới Hồ Hoàn Kiếm", CPVN_INTENT_NAVIGATE, "Hồ Hoàn Kiếm", "nav accented tim duong toi");
    check_parse("tìm đường đến Sân bay Tân Sơn Nhất", CPVN_INTENT_NAVIGATE, "Sân bay Tân Sơn Nhất", "nav accented tim duong den");
    check_parse("dua toi den Ho Hoan Kiem", CPVN_INTENT_NAVIGATE, "Ho Hoan Kiem", "nav dua toi den");
    check_parse("  Đưa   tôi  đến   Sân bay Tân Sơn Nhất!!!  ", CPVN_INTENT_NAVIGATE, "Sân bay Tân Sơn Nhất", "nav multi-space & trim");
    /* v0.2.0 natural driving phrases */
    check_parse("dan toi toi Ho Hoan Kiem", CPVN_INTENT_NAVIGATE, "Ho Hoan Kiem", "nav dan toi toi");
    check_parse("dẫn tôi tới Hồ Hoàn Kiếm", CPVN_INTENT_NAVIGATE, "Hồ Hoàn Kiếm", "nav accented dan toi toi");
    check_parse("dan toi den San bay Noi Bai", CPVN_INTENT_NAVIGATE, "San bay Noi Bai", "nav dan toi den");
    check_parse("Dẫn tôi đến Sân bay Nội Bài!", CPVN_INTENT_NAVIGATE, "Sân bay Nội Bài", "nav accented dan toi den");
    check_parse("chi toi toi Benh vien Viet Duc", CPVN_INTENT_NAVIGATE, "Benh vien Viet Duc", "nav chi toi toi");
    check_parse("chỉ tôi tới Bệnh viện Việt Đức", CPVN_INTENT_NAVIGATE, "Bệnh viện Việt Đức", "nav accented chi toi toi");
    check_parse("chi toi den Ho Tay", CPVN_INTENT_NAVIGATE, "Ho Tay", "nav chi toi den");
    check_parse("CHỈ TÔI ĐẾN Hồ Tây?", CPVN_INTENT_NAVIGATE, "Hồ Tây", "nav uppercase accented chi toi den");
    check_parse("di ve nha", CPVN_INTENT_NAVIGATE, "nha", "nav di ve");
    check_parse("đi về nhà.", CPVN_INTENT_NAVIGATE, "nhà", "nav accented di ve");
    check_parse("Đi về Quận 1…", CPVN_INTENT_NAVIGATE, "Quận 1", "nav accented di ve ellipsis");
}

static void test_nav_stop_intents(void) {
    check_parse("tat dan duong", CPVN_INTENT_NAV_STOP, "", "nav stop unaccented tat");
    check_parse("Tắt dẫn đường!", CPVN_INTENT_NAV_STOP, "", "nav stop accented tat");
    check_parse("huy chi duong", CPVN_INTENT_NAV_STOP, "", "nav stop unaccented huy");
    check_parse("HỦY CHỈ ĐƯỜNG.", CPVN_INTENT_NAV_STOP, "", "nav stop uppercase huy");
    check_parse("dung chi duong", CPVN_INTENT_NAV_STOP, "", "nav stop unaccented dung");
    check_parse("  dừng chỉ đường?  ", CPVN_INTENT_NAV_STOP, "", "nav stop accented dung");
    /* v0.2.0 nav stop phrases */
    check_parse("dung dan duong", CPVN_INTENT_NAV_STOP, "", "nav stop unaccented dung dan duong");
    check_parse("Dừng dẫn đường!", CPVN_INTENT_NAV_STOP, "", "nav stop accented dung dan duong");
    check_parse("huy dan duong", CPVN_INTENT_NAV_STOP, "", "nav stop unaccented huy dan duong");
    check_parse("HỦY DẪN ĐƯỜNG.", CPVN_INTENT_NAV_STOP, "", "nav stop uppercase huy dan duong");
    check_parse("tat chi duong", CPVN_INTENT_NAV_STOP, "", "nav stop unaccented tat chi duong");
    check_parse("tắt chỉ đường", CPVN_INTENT_NAV_STOP, "", "nav stop accented tat chi duong");
}

static void test_youtube_and_music_intents(void) {
    /* Precedence: YouTube Music MUST match before generic YouTube */
    check_parse("mo youtube music Noi nay co anh Son Tung", CPVN_INTENT_PLAY_YTMUSIC, "Noi nay co anh Son Tung", "ytm explicit unaccented mo");
    check_parse("Mở YouTube Music Nơi này có anh Sơn Tùng!", CPVN_INTENT_PLAY_YTMUSIC, "Nơi này có anh Sơn Tùng", "ytm explicit accented mo");
    check_parse("phat youtube music Noi nay co anh Son Tung", CPVN_INTENT_PLAY_YTMUSIC, "Noi nay co anh Son Tung", "ytm explicit unaccented phat");
    check_parse("phát youtube music Nơi này có anh Sơn Tùng", CPVN_INTENT_PLAY_YTMUSIC, "Nơi này có anh Sơn Tùng", "ytm explicit accented phat");

    /* Generic YouTube video */
    check_parse("mo youtube tin tuc cong nghe", CPVN_INTENT_PLAY_YOUTUBE, "tin tuc cong nghe", "yt unaccented mo");
    check_parse("Mở YouTube bản tin thời tiết", CPVN_INTENT_PLAY_YOUTUBE, "bản tin thời tiết", "yt accented mo");
    check_parse("xem youtube phong su du lich", CPVN_INTENT_PLAY_YOUTUBE, "phong su du lich", "yt xem youtube");
    check_parse("tim youtube du lich Viet Nam", CPVN_INTENT_PLAY_YOUTUBE, "du lich Viet Nam", "yt unaccented tim");
    check_parse("Tìm youtube ẩm thực Hà Nội", CPVN_INTENT_PLAY_YOUTUBE, "ẩm thực Hà Nội", "yt accented tim");

    /* Song / music prefixes -> YouTube Music */
    check_parse("mo bai Noi nay co anh Son Tung", CPVN_INTENT_PLAY_YTMUSIC, "Noi nay co anh Son Tung", "ytm mo bai");
    check_parse("Mở bài Nơi này có anh Sơn Tùng", CPVN_INTENT_PLAY_YTMUSIC, "Nơi này có anh Sơn Tùng", "ytm accented mo bai");
    check_parse("phat bai Noi nay co anh Son Tung", CPVN_INTENT_PLAY_YTMUSIC, "Noi nay co anh Son Tung", "ytm phat bai");
    check_parse("Phát bài Nơi này có anh Sơn Tùng", CPVN_INTENT_PLAY_YTMUSIC, "Nơi này có anh Sơn Tùng", "ytm accented phat bai");
    check_parse("nghe bai Noi nay co anh Son Tung", CPVN_INTENT_PLAY_YTMUSIC, "Noi nay co anh Son Tung", "ytm nghe bai");
    check_parse("nghe bài Nơi này có anh Sơn Tùng", CPVN_INTENT_PLAY_YTMUSIC, "Nơi này có anh Sơn Tùng", "ytm accented nghe bai");
    check_parse("mo nhac acoustic", CPVN_INTENT_PLAY_YTMUSIC, "acoustic", "ytm mo nhac");
    check_parse("MỞ NHẠC bolero", CPVN_INTENT_PLAY_YTMUSIC, "bolero", "ytm uppercase accented mo nhac");
    check_parse("phat nhac lofi", CPVN_INTENT_PLAY_YTMUSIC, "lofi", "ytm phat nhac");
    check_parse("phát nhạc nhẹ", CPVN_INTENT_PLAY_YTMUSIC, "nhẹ", "ytm accented phat nhac");
    check_parse("nghe nhac jazz", CPVN_INTENT_PLAY_YTMUSIC, "jazz", "ytm nghe nhac");
    check_parse("nghe nhạc trịnh", CPVN_INTENT_PLAY_YTMUSIC, "trịnh", "ytm accented nghe nhac");
    /* v0.2.0 natural music phrases */
    check_parse("bat bai Lac troi", CPVN_INTENT_PLAY_YTMUSIC, "Lac troi", "ytm bat bai");
    check_parse("Bật bài Lạc trôi!", CPVN_INTENT_PLAY_YTMUSIC, "Lạc trôi", "ytm accented bat bai");
    check_parse("bat nhac lofi chill", CPVN_INTENT_PLAY_YTMUSIC, "lofi chill", "ytm bat nhac with query");
    check_parse("BẬT NHẠC Nơi này có anh", CPVN_INTENT_PLAY_YTMUSIC, "Nơi này có anh", "ytm accented bat nhac with query");
    check_parse("  bật   nhạc   bolero...  ", CPVN_INTENT_PLAY_YTMUSIC, "bolero", "ytm bat nhac multi-space & punct");
    check_parse("“bật bài Em của ngày hôm qua”", CPVN_INTENT_PLAY_YTMUSIC, "Em của ngày hôm qua", "ytm bat bai curly quotes");
}

static void test_media_control_intents(void) {
    /* Pause */
    check_parse("dung nhac", CPVN_INTENT_MEDIA_PAUSE, "", "pause dung nhac");
    check_parse("DỪNG NHẠC", CPVN_INTENT_MEDIA_PAUSE, "", "pause accented dung nhac");
    check_parse("tam dung", CPVN_INTENT_MEDIA_PAUSE, "", "pause tam dung");
    check_parse("tạm dừng.", CPVN_INTENT_MEDIA_PAUSE, "", "pause accented tam dung");
    check_parse("tam dung nhac", CPVN_INTENT_MEDIA_PAUSE, "", "pause tam dung nhac");
    check_parse("Tạm dừng nhạc!", CPVN_INTENT_MEDIA_PAUSE, "", "pause accented tam dung nhac");
    check_parse("dung phat nhac", CPVN_INTENT_MEDIA_PAUSE, "", "pause dung phat nhac");
    check_parse("DỪNG PHÁT NHẠC.", CPVN_INTENT_MEDIA_PAUSE, "", "pause uppercase accented dung phat nhac");
    check_parse("tat nhac", CPVN_INTENT_MEDIA_PAUSE, "", "pause tat nhac");
    check_parse("tắt nhạc!", CPVN_INTENT_MEDIA_PAUSE, "", "pause accented tat nhac");

    /* Play / resume */
    check_parse("phat tiep", CPVN_INTENT_MEDIA_PLAY, "", "play phat tiep");
    check_parse("Phát tiếp", CPVN_INTENT_MEDIA_PLAY, "", "play accented phat tiep");
    check_parse("tiep tuc", CPVN_INTENT_MEDIA_PLAY, "", "play tiep tuc");
    check_parse("tiếp tục!", CPVN_INTENT_MEDIA_PLAY, "", "play accented tiep tuc");
    check_parse("tiep tuc phat", CPVN_INTENT_MEDIA_PLAY, "", "play tiep tuc phat");
    check_parse("Tiếp tục phát!", CPVN_INTENT_MEDIA_PLAY, "", "play accented tiep tuc phat");
    check_parse("bat nhac", CPVN_INTENT_MEDIA_PLAY, "", "play bat nhac");
    check_parse("BẬT NHẠC", CPVN_INTENT_MEDIA_PLAY, "", "play accented bat nhac");
    check_parse("  bật nhạc   ... ", CPVN_INTENT_MEDIA_PLAY, "", "play bat nhac trimmed bare");

    /* Next */
    check_parse("qua bai", CPVN_INTENT_MEDIA_NEXT, "", "next qua bai");
    check_parse("qua bài", CPVN_INTENT_MEDIA_NEXT, "", "next accented qua bai");
    check_parse("bai tiep", CPVN_INTENT_MEDIA_NEXT, "", "next bai tiep");
    check_parse("bài tiếp", CPVN_INTENT_MEDIA_NEXT, "", "next accented bai tiep");
    check_parse("bai tiep theo", CPVN_INTENT_MEDIA_NEXT, "", "next bai tiep theo");
    check_parse("Bài tiếp theo!", CPVN_INTENT_MEDIA_NEXT, "", "next accented bai tiep theo");
    check_parse("chuyen bai", CPVN_INTENT_MEDIA_NEXT, "", "next chuyen bai");
    check_parse("chuyển bài", CPVN_INTENT_MEDIA_NEXT, "", "next accented chuyen bai");
    check_parse("chuyen sang bai tiep theo", CPVN_INTENT_MEDIA_NEXT, "", "next chuyen sang bai tiep theo");
    check_parse("Chuyển sang bài tiếp theo!", CPVN_INTENT_MEDIA_NEXT, "", "next accented chuyen sang bai tiep theo");

    /* Prev */
    check_parse("bai truoc", CPVN_INTENT_MEDIA_PREV, "", "prev bai truoc");
    check_parse("bài trước", CPVN_INTENT_MEDIA_PREV, "", "prev accented bai truoc");
    check_parse("quay lai bai truoc", CPVN_INTENT_MEDIA_PREV, "", "prev quay lai bai truoc");
    check_parse("Quay lại bài trước!", CPVN_INTENT_MEDIA_PREV, "", "prev accented quay lai bai truoc");
    check_parse("lui bai", CPVN_INTENT_MEDIA_PREV, "", "prev lui bai");
    check_parse("LÙI BÀI!", CPVN_INTENT_MEDIA_PREV, "", "prev uppercase accented lui bai");
}

static void test_edge_cases_and_bounds(void) {
    cpvn_command_t cmd;
    char big[700];
    const char *prefix = "chi duong toi ";
    size_t plen = strlen(prefix);

    ASSERT_INT_EQ(cpvn_parse_command(NULL, &cmd), -1, "parse NULL utterance");
    ASSERT_INT_EQ((int)cmd.intent, (int)CPVN_INTENT_UNKNOWN, "parse NULL sets UNKNOWN");
    ASSERT_INT_EQ(cpvn_parse_command("chi duong toi Ho Hoan Kiem", NULL), -1, "parse NULL out");

    check_parse("", CPVN_INTENT_UNKNOWN, "", "empty string");
    check_parse("   \t\n  ", CPVN_INTENT_UNKNOWN, "", "whitespace only");
    check_parse("...!!!???", CPVN_INTENT_UNKNOWN, "", "punctuation only");
    check_parse("chi duong toi", CPVN_INTENT_UNKNOWN, "", "nav prefix without query");
    check_parse("mở bài   ", CPVN_INTENT_UNKNOWN, "", "music prefix without query");
    check_parse("mở youtube music", CPVN_INTENT_UNKNOWN, "", "ytm prefix without query");
    check_parse("mở youtube", CPVN_INTENT_UNKNOWN, "", "yt prefix without query");
    check_parse("bat bai   ", CPVN_INTENT_UNKNOWN, "", "bat bai prefix without query");
    check_parse("di ve", CPVN_INTENT_UNKNOWN, "", "di ve prefix without query");
    check_parse("dan toi toi", CPVN_INTENT_UNKNOWN, "", "dan toi toi prefix without query");
    check_parse("chi toi den   ", CPVN_INTENT_UNKNOWN, "", "chi toi den prefix without query");
    check_parse("bat nhac", CPVN_INTENT_MEDIA_PLAY, "", "bare bat nhac stays MEDIA_PLAY");
    check_parse("bat nhac a", CPVN_INTENT_PLAY_YTMUSIC, "a", "bat nhac single-char query matches PLAY_YTMUSIC");
    check_parse("bat nhacnhac", CPVN_INTENT_UNKNOWN, "", "bat nhac boundary check");
    check_parse("di venha", CPVN_INTENT_UNKNOWN, "", "di ve boundary check");
    check_parse("hom nay thoi tiet the nao", CPVN_INTENT_UNKNOWN, "", "unrelated phrase");
    check_parse("“mở bài Nơi này có anh Sơn Tùng”", CPVN_INTENT_PLAY_YTMUSIC, "Nơi này có anh Sơn Tùng", "curly quotes trimmed");

    /* Oversized query truncates safely within CPVN_MAX_QUERY_LEN */
    memcpy(big, prefix, plen);
    memset(big + plen, 'A', sizeof(big) - plen - 1);
    big[sizeof(big) - 1] = '\0';
    ASSERT_INT_EQ(cpvn_parse_command(big, &cmd), 0, "oversized nav query parses");
    ASSERT_INT_EQ((int)cmd.intent, (int)CPVN_INTENT_NAVIGATE, "oversized nav intent");
    ASSERT_TRUE(strlen(cmd.query) == CPVN_MAX_QUERY_LEN - 1, "oversized query clamped");

    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_NAVIGATE), "NAVIGATE", "intent name NAVIGATE");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_PLAY_YTMUSIC), "PLAY_YTMUSIC", "intent name PLAY_YTMUSIC");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_UNKNOWN), "UNKNOWN", "intent name UNKNOWN");
}

static void test_url_and_gmaps(void) {
    char buf[512];
    char tiny[8];
    int n;

    n = cpvn_url_encode("abc-XYZ_0.9~", buf, sizeof(buf));
    ASSERT_INT_EQ(n, 12, "url encode unreserved len");
    ASSERT_STR_EQ(buf, "abc-XYZ_0.9~", "url encode unreserved unchanged");

    n = cpvn_url_encode("Hồ Hoàn Kiếm", buf, sizeof(buf));
    ASSERT_TRUE(n > 0, "url encode Vietnamese ok");
    ASSERT_STR_EQ(buf, "H%E1%BB%93%20Ho%C3%A0n%20Ki%E1%BA%BFm", "url encode Ho Hoan Kiem UTF-8");

    ASSERT_INT_EQ(cpvn_url_encode("Hồ Hoàn Kiếm", tiny, sizeof(tiny)), -1, "url encode tiny buffer fails");
    ASSERT_STR_EQ(tiny, "", "url encode tiny buffer cleared");
    ASSERT_INT_EQ(cpvn_url_encode(NULL, buf, sizeof(buf)), -1, "url encode NULL src");
    ASSERT_INT_EQ(cpvn_url_encode("a", NULL, 10), -1, "url encode NULL dst");
    ASSERT_INT_EQ(cpvn_url_encode("a", buf, 0), -1, "url encode zero cap");

    n = cpvn_build_gmaps_url("Hồ Hoàn Kiếm", buf, sizeof(buf));
    ASSERT_TRUE(n > 0, "gmaps url ok");
    ASSERT_STR_EQ(buf,
                  "comgooglemaps://?daddr=H%E1%BB%93%20Ho%C3%A0n%20Ki%E1%BA%BFm&directionsmode=driving",
                  "gmaps url Ho Hoan Kiem");

    ASSERT_INT_EQ(cpvn_build_gmaps_url("   ", buf, sizeof(buf)), -1, "gmaps rejects blank query");
    ASSERT_INT_EQ(cpvn_build_gmaps_url("Ho Hoan Kiem", tiny, sizeof(tiny)), -1, "gmaps tiny buffer fails");
}

static void test_ytm_search_body(void) {
    char buf[1024];
    char tiny[32];
    int n;

    n = cpvn_build_ytm_search_body("Nơi này \"có\" anh\\Sơn Tùng\n", 1, buf, sizeof(buf));
    ASSERT_TRUE(n > 0, "ytm search body songs_only ok");
    ASSERT_TRUE(strstr(buf, "\"clientName\":\"WEB_REMIX\"") != NULL, "ytm clientName WEB_REMIX");
    ASSERT_TRUE(strstr(buf, "\"hl\":\"vi\"") != NULL, "ytm hl vi");
    ASSERT_TRUE(strstr(buf, "\"gl\":\"VN\"") != NULL, "ytm gl VN");
    ASSERT_TRUE(strstr(buf, "\"query\":\"Nơi này \\\"có\\\" anh\\\\Sơn Tùng\"") != NULL,
                "ytm query escaped quotes/backslash and trimmed trailing newline");
    ASSERT_TRUE(strstr(buf, "\"params\":\"EgWKAQIIAWoKEAMQBBAJEAoQBQ%3D%3D\"") != NULL,
                "ytm songs_only params present");

    n = cpvn_build_ytm_search_body("Noi nay\tco\nanh", 0, buf, sizeof(buf));
    ASSERT_TRUE(n > 0, "ytm search body no filter ok");
    ASSERT_TRUE(strstr(buf, "\"query\":\"Noi nay\\tco\\nanh\"") != NULL,
                "ytm query escaped tab/newline");
    ASSERT_TRUE(strstr(buf, "\"params\"") == NULL, "ytm params omitted when songs_only=0");

    ASSERT_INT_EQ(cpvn_build_ytm_search_body("", 1, buf, sizeof(buf)), -1, "ytm rejects empty query");
    ASSERT_INT_EQ(cpvn_build_ytm_search_body("Noi nay", 1, tiny, sizeof(tiny)), -1, "ytm tiny buffer fails");
}

static void test_video_id_and_watch_urls(void) {
    char id[16];
    char small_id[11];
    char url[128];
    char tiny[16];

    const char *sample_json =
        "{\"bad1\":{\"videoId\":\"short123\"},"
        "\"bad2\":{\"videoId\":\"tooLong123456\"},"
        "\"bad3\":{\"videoId\":\"bad!char123\"},"
        "\"good\":{\"videoId\" : \"AbCdE_1-9xy\"},"
        "\"later\":{\"videoId\":\"ZZZZZZZZZZZ\"}}";

    ASSERT_INT_EQ(cpvn_extract_first_video_id(sample_json, id, sizeof(id)), 0, "extract skips invalid and finds valid");
    ASSERT_STR_EQ(id, "AbCdE_1-9xy", "extracted exact 11-char videoId");

    ASSERT_INT_EQ(cpvn_extract_first_video_id("{\"title\":\"none\"}", id, sizeof(id)), -1, "extract missing key");
    ASSERT_INT_EQ(cpvn_extract_first_video_id("{\"videoId\":\"12345\"}", id, sizeof(id)), -1, "extract only short id");
    ASSERT_INT_EQ(cpvn_extract_first_video_id(sample_json, small_id, sizeof(small_id)), -1, "extract cap too small");
    ASSERT_INT_EQ(cpvn_extract_first_video_id(NULL, id, sizeof(id)), -1, "extract NULL json");

    ASSERT_TRUE(cpvn_build_ytm_watch_url("AbCdE_1-9xy", url, sizeof(url)) > 0, "ytm watch url ok");
    ASSERT_STR_EQ(url, "youtubemusic://watch?v=AbCdE_1-9xy", "ytm watch url format");

    ASSERT_TRUE(cpvn_build_yt_watch_url("AbCdE_1-9xy", url, sizeof(url)) > 0, "yt watch url ok");
    ASSERT_STR_EQ(url, "youtube://watch?v=AbCdE_1-9xy", "yt watch url format");

    ASSERT_INT_EQ(cpvn_build_ytm_watch_url("short", url, sizeof(url)), -1, "ytm watch rejects short id");
    ASSERT_INT_EQ(cpvn_build_ytm_watch_url("tooLong12345", url, sizeof(url)), -1, "ytm watch rejects long id");
    ASSERT_INT_EQ(cpvn_build_ytm_watch_url("bad?id=1234", url, sizeof(url)), -1, "ytm watch rejects invalid chars");
    ASSERT_INT_EQ(cpvn_build_yt_watch_url("AbCdE_1-9xy", tiny, sizeof(tiny)), -1, "yt watch rejects tiny buffer");
}

int main(void) {
    test_navigation_intents();
    test_nav_stop_intents();
    test_youtube_and_music_intents();
    test_media_control_intents();
    test_edge_cases_and_bounds();
    test_url_and_gmaps();
    test_ytm_search_body();
    test_video_id_and_watch_urls();

    if (g_tests_failed > 0) {
        fprintf(stderr, "FAILED: %d/%d assertions failed\n", g_tests_failed, g_tests_run);
        return 1;
    }
    printf("PASS: %d/%d assertions passed\n", g_tests_run, g_tests_run);
    return 0;
}
