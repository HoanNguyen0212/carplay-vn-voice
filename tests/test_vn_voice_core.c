#include "../core/vn_voice_core.h"
#include "../core/cpvn_ytm_ipc.h"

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
    check_parse("mo nhac acoustic", CPVN_INTENT_PLAY_YTMUSIC, "nhạc acoustic", "ytm mo nhac");
    check_parse("MỞ NHẠC bolero", CPVN_INTENT_PLAY_YTMUSIC, "nhạc bolero", "ytm uppercase accented mo nhac");
    check_parse("phat nhac lofi", CPVN_INTENT_PLAY_YTMUSIC, "nhạc lofi", "ytm phat nhac");
    check_parse("phát nhạc nhẹ", CPVN_INTENT_PLAY_YTMUSIC, "nhạc nhẹ", "ytm accented phat nhac");
    check_parse("nghe nhac jazz", CPVN_INTENT_PLAY_YTMUSIC, "nhạc jazz", "ytm nghe nhac");
    check_parse("nghe nhạc trịnh", CPVN_INTENT_PLAY_YTMUSIC, "trịnh", "ytm accented nghe nhac");
    /* v0.2.0 natural music phrases */
    check_parse("bat bai Lac troi", CPVN_INTENT_PLAY_YTMUSIC, "Lac troi", "ytm bat bai");
    check_parse("Bật bài Lạc trôi!", CPVN_INTENT_PLAY_YTMUSIC, "Lạc trôi", "ytm accented bat bai");
    check_parse("bat nhac lofi chill", CPVN_INTENT_PLAY_YTMUSIC, "nhạc lofi chill", "ytm bat nhac with query");
    check_parse("BẬT NHẠC Nơi này có anh", CPVN_INTENT_PLAY_YTMUSIC, "Nơi này có anh", "ytm accented bat nhac with query");
    check_parse("  bật   nhạc   bolero...  ", CPVN_INTENT_PLAY_YTMUSIC, "nhạc bolero", "ytm bat nhac multi-space & punct");
    check_parse("“bật bài Em của ngày hôm qua”", CPVN_INTENT_PLAY_YTMUSIC, "Em của ngày hôm qua", "ytm bat bai curly quotes");

    /* v0.3.2 natural music prefixes (longest-match first) & query cleanup */
    check_parse("mở bài hát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm mo bai hat accented");
    check_parse("mo bai hat doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm mo bai hat unaccented");
    check_parse("phát bài hát Lạc trôi", CPVN_INTENT_PLAY_YTMUSIC, "Lạc trôi", "ytm phat bai hat accented");
    check_parse("phat bai hat lac troi", CPVN_INTENT_PLAY_YTMUSIC, "lac troi", "ytm phat bai hat unaccented");
    check_parse("nghe bài hát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm nghe bai hat accented");
    check_parse("nghe bai hat doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm nghe bai hat unaccented");
    check_parse("bật bài hát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm bat bai hat accented");
    check_parse("bat bai hat doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm bat bai hat unaccented");
    check_parse("mở ca khúc Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm mo ca khuc accented");
    check_parse("mo ca khuc doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm mo ca khuc unaccented");
    check_parse("phát ca khúc Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm phat ca khuc");
    check_parse("nghe ca khúc Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm nghe ca khuc");
    check_parse("bật ca khúc Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm bat ca khuc");
    check_parse("mở bản nhạc Mùa thu", CPVN_INTENT_PLAY_YTMUSIC, "Mùa thu", "ytm mo ban nhac accented");
    check_parse("phat ban nhac mua thu", CPVN_INTENT_PLAY_YTMUSIC, "mua thu", "ytm phat ban nhac unaccented");
    check_parse("nghe bản nhạc Mùa thu", CPVN_INTENT_PLAY_YTMUSIC, "Mùa thu", "ytm nghe ban nhac");
    check_parse("bat ban nhac mua thu", CPVN_INTENT_PLAY_YTMUSIC, "mua thu", "ytm bat ban nhac");
    check_parse("cho tôi nghe bài hát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm cho toi nghe bai hat");
    check_parse("cho toi nghe bai doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm cho toi nghe bai");
    check_parse("cho tôi nghe nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "ytm cho toi nghe nhac");
    check_parse("cho toi nghe doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm cho toi nghe");
    check_parse("cho nghe bài hát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm cho nghe bai hat");
    check_parse("cho nghe bai doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm cho nghe bai");
    check_parse("cho nghe nhac tuan hung", CPVN_INTENT_PLAY_YTMUSIC, "tuan hung", "ytm cho nghe nhac");
    check_parse("cho nghe doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm cho nghe");
    check_parse("mở cho tôi bài hát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm mo cho toi bai hat");
    check_parse("mo cho toi bai doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm mo cho toi bai");
    check_parse("mở cho tôi nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "ytm mo cho toi nhac");
    check_parse("mở giúp bài hát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm mo giup bai hat");
    check_parse("mo giup bai doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm mo giup bai");
    check_parse("mở giúp nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "ytm mo giup nhac");
    check_parse("phát cho tôi bài hát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm phat cho toi bai hat");
    check_parse("phat cho toi bai doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm phat cho toi bai");
    check_parse("phát cho tôi nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "ytm phat cho toi nhac");
    check_parse("bật cho tôi nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "ytm bat cho toi nhac");
    check_parse("bat cho toi bai doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm bat cho toi bai");
    check_parse("tìm bài hát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm tim bai hat");
    check_parse("tim bai doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm tim bai");
    check_parse("tìm nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "ytm tim nhac");
    check_parse("hát bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm hat bai");
    check_parse("phat doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm bare phat");
    check_parse("Phát Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm bare phat accented");
    check_parse("nghe doi bo", CPVN_INTENT_PLAY_YTMUSIC, "doi bo", "ytm bare nghe");
    check_parse("nghe Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "ytm bare nghe accented");

    /* Leading filler cleanup (up to 3 passes, never emptying query, never stripping trailing words) */
    check_parse("mo nhac cua tuan hung", CPVN_INTENT_PLAY_YTMUSIC, "tuan hung", "filler strip cua");
    check_parse("mở nhạc của ca sĩ Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "filler strip cua ca si");
    check_parse("mở nhạc bài hát của ca sĩ Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "filler strip 3 passes");
    check_parse("mở giúp tôi bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "filler strip giup toi before bai");
    check_parse("mở cho tôi bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "filler strip cho toi before bai");
    check_parse("mở bài giúp tôi bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "filler strip giup toi before noun");
    check_parse("mở bài cho tôi bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "filler strip cho toi before noun");
    check_parse("mở bài Cho Tôi Xin Một Vé Đi Tuổi Thơ", CPVN_INTENT_PLAY_YTMUSIC, "Cho Tôi Xin Một Vé Đi Tuổi Thơ", "preserve cho toi inside song title");
    check_parse("mở youtube bài hát Đợi bờ", CPVN_INTENT_PLAY_YOUTUBE, "Đợi bờ", "yt filler strip bai hat");
    check_parse("mở bài bài", CPVN_INTENT_PLAY_YTMUSIC, "bài", "filler never empties query");
    check_parse("mở bài Đi với", CPVN_INTENT_PLAY_YTMUSIC, "Đi với", "never strip trailing voi");
    check_parse("mở bài Cứ đi đi", CPVN_INTENT_PLAY_YTMUSIC, "Cứ đi đi", "never strip trailing di");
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
    check_parse("mở youtube music", CPVN_INTENT_OPEN_APP, "youtube_music", "ytm without query opens app");
    check_parse("mở youtube", CPVN_INTENT_OPEN_APP, "youtube", "yt without query opens app");
    check_parse("bat bai   ", CPVN_INTENT_UNKNOWN, "", "bat bai prefix without query");
    check_parse("di ve", CPVN_INTENT_UNKNOWN, "", "di ve prefix without query");
    check_parse("dan toi toi", CPVN_INTENT_UNKNOWN, "", "dan toi toi prefix without query");
    check_parse("chi toi den   ", CPVN_INTENT_UNKNOWN, "", "chi toi den prefix without query");
    check_parse("bat nhac", CPVN_INTENT_MEDIA_PLAY, "", "bare bat nhac stays MEDIA_PLAY");
    check_parse("bat nhac a", CPVN_INTENT_PLAY_YTMUSIC, "a", "bat nhac single-char query matches PLAY_YTMUSIC");
    check_parse("mo", CPVN_INTENT_UNKNOWN, "", "bare mo stays UNKNOWN");
    check_parse("mo cua", CPVN_INTENT_UNKNOWN, "", "non-music mo cua stays UNKNOWN");
    check_parse("phat", CPVN_INTENT_UNKNOWN, "", "bare phat stays UNKNOWN");
    check_parse("nghe", CPVN_INTENT_UNKNOWN, "", "bare nghe stays UNKNOWN");
    check_parse("phat bai hat   ", CPVN_INTENT_UNKNOWN, "", "phat bai hat without query stays UNKNOWN");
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
    ASSERT_STR_EQ(url, "youtubemusic://music.youtube.com/watch?v=AbCdE_1-9xy", "ytm watch url includes host");

    ASSERT_TRUE(cpvn_build_ytm_applink_url("npFLaV5u3nk", 1, 1, url, sizeof(url)) > 0, "ytm applink vnd radio ok");
    ASSERT_STR_EQ(url,
                  "vnd.youtube.music://music.youtube.com/watch?v=npFLaV5u3nk&list=RDAMVMnpFLaV5u3nk&feature=applinks",
                  "ytm applink vnd radio format");

    ASSERT_TRUE(cpvn_build_ytm_applink_url("npFLaV5u3nk", 1, 0, url, sizeof(url)) > 0, "ytm applink vnd no radio ok");
    ASSERT_STR_EQ(url,
                  "vnd.youtube.music://music.youtube.com/watch?v=npFLaV5u3nk&feature=applinks",
                  "ytm applink vnd no radio format");

    ASSERT_TRUE(cpvn_build_ytm_applink_url("npFLaV5u3nk", 0, 1, url, sizeof(url)) > 0, "ytm applink fallback radio ok");
    ASSERT_STR_EQ(url,
                  "youtubemusic://music.youtube.com/watch?v=npFLaV5u3nk&list=RDAMVMnpFLaV5u3nk&feature=applinks",
                  "ytm applink fallback radio format");

    ASSERT_TRUE(cpvn_build_ytm_applink_url("npFLaV5u3nk", 0, 0, url, sizeof(url)) > 0, "ytm applink fallback no radio ok");
    ASSERT_STR_EQ(url,
                  "youtubemusic://music.youtube.com/watch?v=npFLaV5u3nk&feature=applinks",
                  "ytm applink fallback no radio format");

    ASSERT_TRUE(cpvn_build_yt_watch_url("AbCdE_1-9xy", url, sizeof(url)) > 0, "yt watch url ok");
    ASSERT_STR_EQ(url, "youtube://watch?v=AbCdE_1-9xy", "yt watch url format");

    ASSERT_TRUE(cpvn_build_yt_applink_url("AbCdE_1-9xy", 1, url, sizeof(url)) > 0, "yt applink vnd ok");
    ASSERT_STR_EQ(url,
                  "vnd.youtube://www.youtube.com/watch?v=AbCdE_1-9xy&feature=applinks",
                  "yt applink vnd format");

    ASSERT_TRUE(cpvn_build_yt_applink_url("AbCdE_1-9xy", 0, url, sizeof(url)) > 0, "yt applink fallback ok");
    ASSERT_STR_EQ(url, "youtube://watch?v=AbCdE_1-9xy", "yt applink fallback format");

    ASSERT_INT_EQ(cpvn_build_ytm_watch_url("short", url, sizeof(url)), -1, "ytm watch rejects short id");
    ASSERT_INT_EQ(cpvn_build_ytm_watch_url("tooLong12345", url, sizeof(url)), -1, "ytm watch rejects long id");
    ASSERT_INT_EQ(cpvn_build_ytm_watch_url("bad?id=1234", url, sizeof(url)), -1, "ytm watch rejects invalid chars");
    ASSERT_INT_EQ(cpvn_build_ytm_applink_url("short", 1, 1, url, sizeof(url)), -1, "ytm applink rejects short id");
    ASSERT_INT_EQ(cpvn_build_ytm_applink_url("npFLaV5u3nk", 1, 1, tiny, sizeof(tiny)), -1, "ytm applink rejects tiny buffer");
    ASSERT_INT_EQ(cpvn_build_yt_applink_url("bad?id=1234", 1, url, sizeof(url)), -1, "yt applink rejects invalid id");
    ASSERT_INT_EQ(cpvn_build_yt_applink_url("AbCdE_1-9xy", 1, tiny, sizeof(tiny)), -1, "yt applink rejects tiny buffer");
    ASSERT_INT_EQ(cpvn_build_yt_watch_url("AbCdE_1-9xy", tiny, sizeof(tiny)), -1, "yt watch rejects tiny buffer");
}

static void check_norm_num(const char *input, const char *expected, const char *label) {
    char out[CPVN_MAX_QUERY_LEN];
    int n = cpvn_normalize_vn_spoken_numbers(input, out, sizeof(out));
    ASSERT_TRUE(n >= 0, label);
    ASSERT_STR_EQ(out, expected, label);
}

static void test_vn_spoken_numbers(void) {
    char tiny[8];

    ASSERT_INT_EQ(cpvn_normalize_vn_spoken_numbers(NULL, tiny, sizeof(tiny)), -1, "norm NULL src");
    ASSERT_INT_EQ(cpvn_normalize_vn_spoken_numbers("1 linh 5", NULL, sizeof(tiny)), -1, "norm NULL dst");
    ASSERT_INT_EQ(cpvn_normalize_vn_spoken_numbers("1 linh 5", tiny, 0), -1, "norm zero cap");
    ASSERT_INT_EQ(cpvn_normalize_vn_spoken_numbers("105 Láng Hạ", tiny, sizeof(tiny)), -1, "norm tiny buf");
    ASSERT_STR_EQ(tiny, "", "norm tiny buf cleared");

    /* Unambiguous linh/le hundreds */
    check_norm_num("1 linh 5", "105", "1 linh 5");
    check_norm_num("1 le 5", "105", "1 le 5");
    check_norm_num("1 lẻ 5", "105", "1 lẻ 5");
    check_norm_num("một linh năm", "105", "một linh năm");
    check_norm_num("một lẻ năm", "105", "một lẻ năm");
    check_norm_num("mot linh nam", "105", "mot linh nam");
    check_norm_num("mot le nam", "105", "mot le nam");
    check_norm_num("một trăm linh năm", "105", "một trăm linh năm");
    check_norm_num("một trăm lẻ năm", "105", "một trăm lẻ năm");
    check_norm_num("2 linh 8", "208", "2 linh 8");
    check_norm_num("ba lẻ tư", "304", "ba lẻ tư");
    check_norm_num("chín linh chín", "909", "chín linh chín");

    /* Thousands */
    check_norm_num("một nghìn hai trăm linh năm", "1205", "1205 full");
    check_norm_num("2 nghìn linh 5", "2005", "2005 short");
    check_norm_num("một ngàn không trăm linh năm", "1005", "1005 ngan khong tram");
    check_norm_num("ba nghìn rưỡi", "3500", "3500 ruoi");

    /* tram / muoi / teen compounds */
    check_norm_num("một trăm rưỡi", "150", "một trăm rưỡi");
    check_norm_num("một trăm hai mươi lăm", "125", "125 full");
    check_norm_num("một trăm hai lăm", "125", "125 compact");
    check_norm_num("1 trăm 25", "125", "1 tram 25");
    check_norm_num("2 trăm 05", "205", "2 tram 05");
    check_norm_num("ba trăm", "300", "ba trăm");
    check_norm_num("một trăm năm", "100 năm", "một trăm năm stays 100 năm");
    check_norm_num("hai mươi lăm", "25", "hai mươi lăm");
    check_norm_num("ba mươi tư", "34", "ba mươi tư");
    check_norm_num("bốn mươi mốt", "41", "bốn mươi mốt");
    check_norm_num("hai muoi", "20", "hai muoi");
    check_norm_num("mười lăm", "15", "mười lăm");
    check_norm_num("muoi lam", "15", "muoi lam");
    check_norm_num("mười bốn", "14", "mười bốn");

    /* Context-gated address numbers */
    check_norm_num("số năm", "số 5", "số năm");
    check_norm_num("so nam", "so 5", "so nam");
    check_norm_num("ngõ hai lăm", "ngõ 25", "ngõ hai lăm");
    check_norm_num("số một không năm", "số 105", "số một không năm");
    check_norm_num("ngõ mười", "ngõ 10", "ngõ mười");
    check_norm_num("số 1 không 5", "số 105", "số 1 không 5");
    check_norm_num("ngách ba tư", "ngách 34", "ngách ba tư");
    check_norm_num("hẻm hai mươi lăm", "hẻm 25", "hẻm hai mươi lăm");
    check_norm_num("kiệt năm", "kiệt 5", "kiệt năm");
    check_norm_num("lô bốn", "lô 4", "lô bốn");
    check_norm_num("tổ sáu", "tổ 6", "tổ sáu");
    check_norm_num("tầng ba", "tầng 3", "tầng ba");
    check_norm_num("phòng hai linh tám", "phòng 208", "phòng hai linh tám");
    check_norm_num("km mười lăm", "km 15", "km mười lăm");
    check_norm_num("quốc lộ một", "quốc lộ 1", "quốc lộ một");
    check_norm_num("tỉnh lộ tám", "tỉnh lộ 8", "tỉnh lộ tám");
    check_norm_num("ql một", "ql 1", "ql một");
    check_norm_num("tl hai", "tl 2", "tl hai");

    /* Sub-address slash connectors */
    check_norm_num("1 linh 5 xuyệt 2 Láng Hạ", "105/2 Láng Hạ", "xuyệt slash");
    check_norm_num("1 linh 5 xuyet 2 Lang Ha", "105/2 Lang Ha", "xuyet slash");
    check_norm_num("105 xẹt 2 Láng Hạ", "105/2 Láng Hạ", "xẹt slash");
    check_norm_num("105 sẹt 2 Láng Hạ", "105/2 Láng Hạ", "sẹt slash");
    check_norm_num("105 gạch chéo 2 Láng Hạ", "105/2 Láng Hạ", "gạch chéo slash");
    check_norm_num("105 gach cheo 2 Lang Ha", "105/2 Lang Ha", "gach cheo slash");
    check_norm_num("1 linh 5 xuyệt hai Láng Hạ", "105/2 Láng Hạ", "xuyệt spoken rhs");
    check_norm_num("10 xuyệt 2 xuyệt 5", "10/2/5", "chained slash");

    /* CRITICAL preservation of proper place names */
    check_norm_num("Hai Bà Trưng", "Hai Bà Trưng", "preserve Hai Bà Trưng");
    check_norm_num("Ba Đình", "Ba Đình", "preserve Ba Đình");
    check_norm_num("Ngã Tư Sở", "Ngã Tư Sở", "preserve Ngã Tư Sở");
    check_norm_num("Bảy Hiền", "Bảy Hiền", "preserve Bảy Hiền");
    check_norm_num("Chín Nghĩa", "Chín Nghĩa", "preserve Chín Nghĩa");
    check_norm_num("Năm Căn", "Năm Căn", "preserve Năm Căn");
    check_norm_num("Bốn Mùa", "Bốn Mùa", "preserve Bốn Mùa");
    check_norm_num("Quận 1", "Quận 1", "preserve Quận 1");
    check_norm_num("số 1 Ba Đình", "số 1 Ba Đình", "preserve số 1 Ba Đình");
    check_norm_num("số Ba Đình", "số Ba Đình", "preserve số Ba Đình");

    /* End-to-end cpvn_parse_command NAVIGATE integration */
    check_parse("chỉ đường tới 1 linh 5 Láng Hạ", CPVN_INTENT_NAVIGATE, "105 Láng Hạ", "nav parse 1 linh 5");
    check_parse("dẫn đường đến một lẻ năm xuyệt hai Láng Hạ", CPVN_INTENT_NAVIGATE, "105/2 Láng Hạ", "nav parse một lẻ năm xuyệt hai");
    check_parse("đi tới số một không năm ngõ hai lăm Láng Hạ", CPVN_INTENT_NAVIGATE, "số 105 ngõ 25 Láng Hạ", "nav parse compound addr");
    check_parse("đi đến Hai Bà Trưng", CPVN_INTENT_NAVIGATE, "Hai Bà Trưng", "nav parse preserves Hai Bà Trưng");
    check_parse("dẫn tôi tới Ngã Tư Sở", CPVN_INTENT_NAVIGATE, "Ngã Tư Sở", "nav parse preserves Ngã Tư Sở");
}

static void test_v040_intent_names(void) {
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_OPEN_APP), "OPEN_APP", "intent name OPEN_APP");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_GO_HOME), "GO_HOME", "intent name GO_HOME");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_VOLUME_UP), "VOLUME_UP", "intent name VOLUME_UP");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_VOLUME_DOWN), "VOLUME_DOWN", "intent name VOLUME_DOWN");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_VOLUME_MUTE), "VOLUME_MUTE", "intent name VOLUME_MUTE");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_VOLUME_UNMUTE), "VOLUME_UNMUTE", "intent name VOLUME_UNMUTE");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_VOLUME_SET), "VOLUME_SET", "intent name VOLUME_SET");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_QUERY_TIME), "QUERY_TIME", "intent name QUERY_TIME");
    ASSERT_STR_EQ(cpvn_intent_name(CPVN_INTENT_QUERY_DATE), "QUERY_DATE", "intent name QUERY_DATE");
}

static void test_v040_wrappers_and_politeness(void) {
    /* Leading wake / addressing / polite / desire wrappers */
    check_parse("em ơi chỉ đường tới Hồ Gươm", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "wrap em oi nav");
    check_parse("Mina ơi, dẫn đường tới Hồ Hoàn Kiếm", CPVN_INTENT_NAVIGATE, "Hồ Hoàn Kiếm", "wrap mina oi nav");
    check_parse("trợ lý ơi mở nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "wrap tro ly oi music");
    check_parse("chị ơi mở bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "wrap chi oi music");
    check_parse("bạn ơi bật VietMap", CPVN_INTENT_OPEN_APP, "vietmap", "wrap ban oi open app");
    check_parse("ơi chỉ đường tới Hồ Tây", CPVN_INTENT_NAVIGATE, "Hồ Tây", "wrap bare oi nav");
    check_parse("alo mở Google Maps", CPVN_INTENT_OPEN_APP, "google_maps", "wrap alo open app");
    check_parse("a lo tắt tiếng", CPVN_INTENT_VOLUME_MUTE, "", "wrap a lo mute");
    check_parse("này tăng âm lượng", CPVN_INTENT_VOLUME_UP, "", "wrap nay vol up");
    check_parse("nè giảm âm lượng", CPVN_INTENT_VOLUME_DOWN, "", "wrap ne vol down");
    check_parse("ê mấy giờ rồi", CPVN_INTENT_QUERY_TIME, "", "wrap e time");
    check_parse("hey, mở Spotify", CPVN_INTENT_OPEN_APP, "spotify", "wrap hey open app");
    check_parse("ok về màn hình chính", CPVN_INTENT_GO_HOME, "", "wrap ok go home");
    check_parse("okay dừng nhạc", CPVN_INTENT_MEDIA_PAUSE, "", "wrap okay pause");
    check_parse("xin chào em ơi cho anh biết mấy giờ rồi", CPVN_INTENT_QUERY_TIME, "", "wrap xin chao + em oi + cho anh biet");
    check_parse("chào em làm ơn vui lòng mở VietMap giúp anh đi", CPVN_INTENT_OPEN_APP, "vietmap", "wrap stacked polite open app");
    check_parse("nhờ em chỉ đường tới Sân bay Nội Bài giúp anh nhé", CPVN_INTENT_NAVIGATE, "Sân bay Nội Bài", "wrap nho em + trailing help");
    check_parse("giúp tôi tắt dẫn đường đi em", CPVN_INTENT_NAV_STOP, "", "wrap giup toi + trailing di em");
    check_parse("giùm mình bỏ qua bài này nhé", CPVN_INTENT_MEDIA_NEXT, "", "wrap gium minh + trailing nhe");
    check_parse("hộ anh dừng phát đi", CPVN_INTENT_MEDIA_PAUSE, "", "wrap ho anh + trailing di");
    check_parse("hãy quay lại bài trước nha", CPVN_INTENT_MEDIA_PREV, "", "wrap hay + trailing nha");
    check_parse("anh muốn đi tới Hồ Hoàn Kiếm", CPVN_INTENT_NAVIGATE, "Hồ Hoàn Kiếm", "wrap anh muon nav");
    check_parse("tôi muốn nghe nhạc bolero", CPVN_INTENT_PLAY_YTMUSIC, "nhạc bolero", "wrap toi muon music");
    check_parse("mình muốn về màn hình chính", CPVN_INTENT_GO_HOME, "", "wrap minh muon home");
    check_parse("em muốn tăng âm lượng", CPVN_INTENT_VOLUME_UP, "", "wrap em muon vol up");
    check_parse("anh cần tới Bệnh viện Bạch Mai", CPVN_INTENT_NAVIGATE, "Bệnh viện Bạch Mai", "wrap anh can nav");
    check_parse("tôi cần tìm cây xăng gần đây", CPVN_INTENT_NAVIGATE, "cây xăng gần đây", "wrap toi can poi");
    check_parse("mình cần biết hôm nay ngày mấy", CPVN_INTENT_QUERY_DATE, "", "wrap minh can date");
    check_parse("cho anh biết hôm nay thứ mấy", CPVN_INTENT_QUERY_DATE, "", "wrap cho anh biet date");
    check_parse("cho tôi biết bây giờ là mấy giờ", CPVN_INTENT_QUERY_TIME, "", "wrap cho toi biet time");
    check_parse("cho mình biết hôm nay là ngày bao nhiêu", CPVN_INTENT_QUERY_DATE, "", "wrap cho minh biet date");
    check_parse("cho anh nghe bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "wrap cho anh nghe bai");
    check_parse("cho anh bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "wrap cho anh bai");
    check_parse("cho tôi bài Lạc trôi", CPVN_INTENT_PLAY_YTMUSIC, "Lạc trôi", "wrap cho toi bai");
    check_parse("cho anh về nhà", CPVN_INTENT_NAVIGATE, "nhà", "wrap cho anh ve nha");
    check_parse("cho anh tới 105 Láng Hạ", CPVN_INTENT_NAVIGATE, "105 Láng Hạ", "wrap cho anh toi addr");
    check_parse("cho tôi tới Hồ Gươm", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "wrap cho toi toi place");
    check_parse("em ơi làm ơn cho anh đi về nhà nhanh lên nhé", CPVN_INTENT_NAVIGATE, "nhà", "wrap stacked desire + nav trailing");
    check_parse("mở giúp anh bài Đợi bờ nhé em", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "wrap mo giup anh + trailing nhe em");
    check_parse("em ơi cho em nghe nhạc trẻ được không ạ", CPVN_INTENT_PLAY_YTMUSIC, "nhạc trẻ", "wrap cho em nghe + trailing");
    /* Trailing politeness on exact commands */
    check_parse("dừng nhạc đi em ơi", CPVN_INTENT_MEDIA_PAUSE, "", "trail di em oi pause");
    check_parse("tiếp tục nhạc giúp anh nha", CPVN_INTENT_MEDIA_PLAY, "", "trail giup anh nha play");
    check_parse("đổi bài cho tôi được không", CPVN_INTENT_MEDIA_NEXT, "", "trail cho toi duoc khong next");
    check_parse("lùi lại một chút đi", CPVN_INTENT_MEDIA_PREV, "", "trail mot chut di prev");
    check_parse("tăng âm lượng một tí nhé", CPVN_INTENT_VOLUME_UP, "", "trail mot ti nhe vol up");
    check_parse("giảm âm lượng một cái xem nào", CPVN_INTENT_VOLUME_DOWN, "", "trail mot cai xem nao vol down");
    check_parse("về home luôn ngay đi", CPVN_INTENT_GO_HOME, "", "trail luon ngay di home");
    check_parse("tắt tiếng thôi ạ", CPVN_INTENT_VOLUME_MUTE, "", "trail thoi a mute");
    check_parse("bật tiếng với nào", CPVN_INTENT_VOLUME_UNMUTE, "", "trail voi nao unmute");
    check_parse("hủy lộ trình giùm mình em", CPVN_INTENT_NAV_STOP, "", "trail gium minh em nav stop");
    /* Single wrapper alone must stay UNKNOWN */
    check_parse("em ơi", CPVN_INTENT_UNKNOWN, "", "bare wake stays UNKNOWN");
    check_parse("làm ơn", CPVN_INTENT_UNKNOWN, "", "bare polite stays UNKNOWN");
    check_parse("xin chào", CPVN_INTENT_UNKNOWN, "", "bare greeting stays UNKNOWN");
}

static void test_v040_music_smart_nlu(void) {
    /* Real Vietnamese song titles ending in words like đi / cho anh / em / anh / với */
    check_parse("mở bài Chạy Ngay Đi", CPVN_INTENT_PLAY_YTMUSIC, "Chạy Ngay Đi", "preserve song ending Di");
    check_parse("phát bài Hãy Trao Cho Anh", CPVN_INTENT_PLAY_YTMUSIC, "Hãy Trao Cho Anh", "preserve song ending Cho Anh");
    check_parse("nghe bài Về Đây Nghe Em", CPVN_INTENT_PLAY_YTMUSIC, "Về Đây Nghe Em", "preserve song ending Em");
    check_parse("bật bài Nắm Lấy Tay Anh", CPVN_INTENT_PLAY_YTMUSIC, "Nắm Lấy Tay Anh", "preserve song ending Anh");
    check_parse("mở bài Cho Tôi Xin Một Vé Đi Tuổi Thơ", CPVN_INTENT_PLAY_YTMUSIC, "Cho Tôi Xin Một Vé Đi Tuổi Thơ", "preserve Cho Toi song title");
    check_parse("mở bài Chạy Ngay Đi giúp anh nhé em", CPVN_INTENT_PLAY_YTMUSIC, "Chạy Ngay Đi", "strip assistant suffix keep song Di");
    check_parse("nghe bài Hãy Trao Cho Anh đi em", CPVN_INTENT_PLAY_YTMUSIC, "Hãy Trao Cho Anh", "strip di em keep Cho Anh");
    check_parse("phát bài Về Đây Nghe Em được không ạ", CPVN_INTENT_PLAY_YTMUSIC, "Về Đây Nghe Em", "strip duoc khong a keep Em");

    /* Smart genre/mood preservation when prefix ends with nhac */
    check_parse("mở nhạc không lời", CPVN_INTENT_PLAY_YTMUSIC, "nhạc không lời", "genre khong loi");
    check_parse("mo nhac khong loi", CPVN_INTENT_PLAY_YTMUSIC, "nhạc khong loi", "genre unaccented khong loi");
    check_parse("mở nhạc trẻ", CPVN_INTENT_PLAY_YTMUSIC, "nhạc trẻ", "genre tre");
    check_parse("mở nhạc vàng", CPVN_INTENT_PLAY_YTMUSIC, "nhạc vàng", "genre vang");
    check_parse("mở nhạc đỏ", CPVN_INTENT_PLAY_YTMUSIC, "nhạc đỏ", "genre do");
    check_parse("mở nhạc bolero", CPVN_INTENT_PLAY_YTMUSIC, "nhạc bolero", "genre bolero");
    check_parse("mở nhạc lái xe", CPVN_INTENT_PLAY_YTMUSIC, "nhạc lái xe", "genre lai xe");
    check_parse("nghe nhạc chill", CPVN_INTENT_PLAY_YTMUSIC, "nhạc chill", "genre chill");
    check_parse("bật nhạc trữ tình", CPVN_INTENT_PLAY_YTMUSIC, "nhạc trữ tình", "genre tru tinh");
    check_parse("phát nhạc thiếu nhi", CPVN_INTENT_PLAY_YTMUSIC, "nhạc thiếu nhi", "genre thieu nhi");
    check_parse("mở nhạc quê hương", CPVN_INTENT_PLAY_YTMUSIC, "nhạc quê hương", "genre que huong");
    check_parse("mở nhạc remix", CPVN_INTENT_PLAY_YTMUSIC, "nhạc remix", "genre remix");
    check_parse("mở nhạc sôi động", CPVN_INTENT_PLAY_YTMUSIC, "nhạc sôi động", "genre soi dong");
    check_parse("mở nhạc thư giãn", CPVN_INTENT_PLAY_YTMUSIC, "nhạc thư giãn", "genre thu gian");
    check_parse("mở nhạc tập trung", CPVN_INTENT_PLAY_YTMUSIC, "nhạc tập trung", "genre tap trung");
    check_parse("mở nhạc buồn", CPVN_INTENT_PLAY_YTMUSIC, "nhạc buồn", "genre buon");
    check_parse("mở nhạc acoustic", CPVN_INTENT_PLAY_YTMUSIC, "nhạc acoustic", "genre acoustic");
    check_parse("mở nhạc piano", CPVN_INTENT_PLAY_YTMUSIC, "nhạc piano", "genre piano");
    check_parse("mở nhạc guitar", CPVN_INTENT_PLAY_YTMUSIC, "nhạc guitar", "genre guitar");
    check_parse("mở nhạc vinahouse", CPVN_INTENT_PLAY_YTMUSIC, "nhạc vinahouse", "genre vinahouse");
    check_parse("mở nhạc edm", CPVN_INTENT_PLAY_YTMUSIC, "nhạc edm", "genre edm");
    check_parse("mở nhạc ballad", CPVN_INTENT_PLAY_YTMUSIC, "nhạc ballad", "genre ballad");
    check_parse("mở nhạc ru ngủ", CPVN_INTENT_PLAY_YTMUSIC, "nhạc ru ngủ", "genre ru ngu");
    check_parse("nhạc không lời", CPVN_INTENT_PLAY_YTMUSIC, "nhạc không lời", "verbless genre khong loi");
    check_parse("nhạc trẻ", CPVN_INTENT_PLAY_YTMUSIC, "nhạc trẻ", "verbless genre tre");
    check_parse("nhạc bolero", CPVN_INTENT_PLAY_YTMUSIC, "nhạc bolero", "verbless genre bolero");
    check_parse("nhạc 8x", CPVN_INTENT_PLAY_YTMUSIC, "nhạc 8x", "verbless genre 8x");
    check_parse("mở nhạc tết", CPVN_INTENT_PLAY_YTMUSIC, "nhạc tết", "genre tet");
    check_parse("mở nhạc giáng sinh", CPVN_INTENT_PLAY_YTMUSIC, "nhạc giáng sinh", "genre giang sinh");
    check_parse("mở nhạc cổ điển", CPVN_INTENT_PLAY_YTMUSIC, "nhạc cổ điển", "genre co dien");

    /* Artist / song queries must NOT get 'nhạc ' prepended */
    check_parse("mở nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "artist query no nhac prefix");
    check_parse("mở nhạc của Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "artist cua query no nhac prefix");
    check_parse("nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "verbless artist query");
    check_parse("bài Đôi Bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đôi Bờ", "verbless bai query");
    check_parse("bài hát Đôi Bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đôi Bờ", "verbless bai hat query");
    check_parse("ca khúc Mùa Thu", CPVN_INTENT_PLAY_YTMUSIC, "Mùa Thu", "verbless ca khuc query");
    check_parse("bản nhạc Nỗi Buồn", CPVN_INTENT_PLAY_YTMUSIC, "Nỗi Buồn", "verbless ban nhac query");

    /* Collection keywords preserved */
    check_parse("mở liên khúc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "liên khúc Tuấn Hưng", "preserve lien khuc");
    check_parse("tuyển tập Lệ Quyên", CPVN_INTENT_PLAY_YTMUSIC, "tuyển tập Lệ Quyên", "preserve tuyen tap");
    check_parse("mở tuyển tập Mỹ Tâm", CPVN_INTENT_PLAY_YTMUSIC, "tuyển tập Mỹ Tâm", "preserve mo tuyen tap");
    check_parse("album Sơn Tùng", CPVN_INTENT_PLAY_YTMUSIC, "album Sơn Tùng", "preserve album");
    check_parse("playlist lái xe", CPVN_INTENT_PLAY_YTMUSIC, "playlist lái xe", "preserve playlist");

    /* Trailing platform overrides */
    check_parse("mở bài Đôi Bờ trên YouTube", CPVN_INTENT_PLAY_YOUTUBE, "Đôi Bờ", "override to youtube tren");
    check_parse("mở bài Đôi Bờ bằng YouTube", CPVN_INTENT_PLAY_YOUTUBE, "Đôi Bờ", "override to youtube bang");
    check_parse("nghe bài Đôi Bờ ở YouTube", CPVN_INTENT_PLAY_YOUTUBE, "Đôi Bờ", "override to youtube o");
    check_parse("bật nhạc trẻ trên YouTube", CPVN_INTENT_PLAY_YOUTUBE, "nhạc trẻ", "genre + override to youtube");
    check_parse("mở bài Đôi Bờ trên YouTube Music", CPVN_INTENT_PLAY_YTMUSIC, "Đôi Bờ", "override to ytm tren");
    check_parse("mở video hài bằng YouTube Music", CPVN_INTENT_PLAY_YTMUSIC, "hài", "override video to ytm bang");
    check_parse("phát bài Lạc Trôi ở youtube music giúp anh nhé", CPVN_INTENT_PLAY_YTMUSIC, "Lạc Trôi", "override ytm + strip trailing");

    /* Expanded music & video starters */
    check_parse("bật youtube music Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "bat youtube music query");
    check_parse("nghe youtube music Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "nghe youtube music query");
    check_parse("tìm youtube music bolero", CPVN_INTENT_PLAY_YTMUSIC, "bolero", "tim youtube music query");
    check_parse("bật youtube ẩm thực", CPVN_INTENT_PLAY_YOUTUBE, "ẩm thực", "bat youtube query");
    check_parse("xem video du lịch Đà Lạt", CPVN_INTENT_PLAY_YOUTUBE, "du lịch Đà Lạt", "xem video query");
    check_parse("mở video đánh giá xe", CPVN_INTENT_PLAY_YOUTUBE, "đánh giá xe", "mo video query");
    check_parse("phát video tin tức", CPVN_INTENT_PLAY_YOUTUBE, "tin tức", "phat video query");
    check_parse("youtube review công nghệ", CPVN_INTENT_PLAY_YOUTUBE, "review công nghệ", "bare youtube prefix query");
    check_parse("mở giúp anh bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "mo giup anh bai");
    check_parse("mở giùm anh nhạc Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "mo gium anh nhac");
    check_parse("mở hộ anh ca khúc Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "mo ho anh ca khuc");
    check_parse("mở cho anh bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "mo cho anh bai");
    check_parse("bật giúp bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "bat giup bai");
    check_parse("bật giùm nhạc trẻ", CPVN_INTENT_PLAY_YTMUSIC, "nhạc trẻ", "bat gium nhac tre");
    check_parse("phát giúp bài Đợi bờ", CPVN_INTENT_PLAY_YTMUSIC, "Đợi bờ", "phat giup bai");
    check_parse("phát giùm nhạc vàng", CPVN_INTENT_PLAY_YTMUSIC, "nhạc vàng", "phat gium nhac vang");
}

static void test_v040_flexible_nav_and_poi(void) {
    /* Preposition-optional & direction forms */
    check_parse("chỉ đường 105 Phan Đình Phùng", CPVN_INTENT_NAVIGATE, "105 Phan Đình Phùng", "nav no prep");
    check_parse("dẫn đường Hồ Hoàn Kiếm", CPVN_INTENT_NAVIGATE, "Hồ Hoàn Kiếm", "nav dan duong no prep");
    check_parse("điều hướng tới Hồ Tây", CPVN_INTENT_NAVIGATE, "Hồ Tây", "nav dieu huong toi");
    check_parse("điều hướng đến Sân bay Nội Bài", CPVN_INTENT_NAVIGATE, "Sân bay Nội Bài", "nav dieu huong den");
    check_parse("điều hướng Hồ Gươm", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "nav dieu huong bare");
    check_parse("mở bản đồ tới Hồ Gươm", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "nav mo ban do toi");
    check_parse("mở bản đồ đến Hồ Tây", CPVN_INTENT_NAVIGATE, "Hồ Tây", "nav mo ban do den");
    check_parse("mở Google Maps tới Hồ Gươm", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "nav mo gmaps toi");
    check_parse("mở Google Maps đến Bến Thành", CPVN_INTENT_NAVIGATE, "Bến Thành", "nav mo gmaps den");
    check_parse("Google Maps tới Hồ Gươm", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "nav gmaps toi");
    check_parse("tới Hồ Gươm", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "nav bare toi");
    check_parse("đến Sân bay Tân Sơn Nhất", CPVN_INTENT_NAVIGATE, "Sân bay Tân Sơn Nhất", "nav bare den");
    check_parse("về nhà", CPVN_INTENT_NAVIGATE, "nhà", "nav bare ve nha");
    check_parse("chỉ đường ra sân bay", CPVN_INTENT_NAVIGATE, "sân bay", "nav chi duong ra");
    check_parse("chỉ đường vào phố cổ", CPVN_INTENT_NAVIGATE, "phố cổ", "nav chi duong vao");
    check_parse("chỉ đường lên Đà Lạt", CPVN_INTENT_NAVIGATE, "Đà Lạt", "nav chi duong len");
    check_parse("chỉ đường xuống Vũng Tàu", CPVN_INTENT_NAVIGATE, "Vũng Tàu", "nav chi duong xuong");
    check_parse("chỉ đường về nhà", CPVN_INTENT_NAVIGATE, "nhà", "nav chi duong ve");
    check_parse("dẫn anh đến Hồ Tây", CPVN_INTENT_NAVIGATE, "Hồ Tây", "nav dan anh den");
    check_parse("đưa anh về nhà", CPVN_INTENT_NAVIGATE, "nhà", "nav dua anh ve");
    check_parse("đưa tôi về công ty", CPVN_INTENT_NAVIGATE, "công ty", "nav dua toi ve");
    check_parse("chạy tới Hồ Hoàn Kiếm", CPVN_INTENT_NAVIGATE, "Hồ Hoàn Kiếm", "nav chay toi");
    check_parse("lái xe đến Sân bay Nội Bài", CPVN_INTENT_NAVIGATE, "Sân bay Nội Bài", "nav lai xe den");
    check_parse("ghé qua siêu thị", CPVN_INTENT_NAVIGATE, "siêu thị", "nav ghe qua");
    check_parse("đi ra Hồ Tây", CPVN_INTENT_NAVIGATE, "Hồ Tây", "nav di ra");
    check_parse("đi qua Cầu Giấy", CPVN_INTENT_NAVIGATE, "Cầu Giấy", "nav di qua");
    check_parse("đi sang Long Biên", CPVN_INTENT_NAVIGATE, "Long Biên", "nav di sang");

    /* Trailing request suffixes & protecting place names */
    check_parse("chỉ đường tới Đông Anh", CPVN_INTENT_NAVIGATE, "Đông Anh", "preserve Dong Anh");
    check_parse("chỉ đường tới Đông Anh giúp anh nhé", CPVN_INTENT_NAVIGATE, "Đông Anh", "preserve Dong Anh strip suffix");
    check_parse("dẫn đường đến Ba Vì", CPVN_INTENT_NAVIGATE, "Ba Vì", "preserve Ba Vi");
    check_parse("tới Ba Vì đi em", CPVN_INTENT_NAVIGATE, "Ba Vì", "preserve Ba Vi strip di em");
    check_parse("chỉ đường tới Hồ Gươm bằng Google Maps", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "strip bang google maps");
    check_parse("dẫn đường tới Hồ Tây trên bản đồ", CPVN_INTENT_NAVIGATE, "Hồ Tây", "strip tren ban do");
    check_parse("chỉ đường tới địa chỉ 105 Láng Hạ", CPVN_INTENT_NAVIGATE, "105 Láng Hạ", "strip nav filler dia chi");
    check_parse("dẫn đường tới vị trí Hồ Gươm", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "strip nav filler vi tri");

    /* Nearby POI queries */
    check_parse("tìm cây xăng gần đây", CPVN_INTENT_NAVIGATE, "cây xăng gần đây", "poi tim cay xang gan day");
    check_parse("tìm trạm sạc điện", CPVN_INTENT_NAVIGATE, "trạm sạc điện", "poi tim tram sac dien");
    check_parse("tìm quán phở gần nhất", CPVN_INTENT_NAVIGATE, "quán phở gần nhất", "poi tim quan pho gan nhat");
    check_parse("tìm bãi đỗ xe", CPVN_INTENT_NAVIGATE, "bãi đỗ xe", "poi tim bai do xe");
    check_parse("tìm bệnh viện gần đây", CPVN_INTENT_NAVIGATE, "bệnh viện gần đây", "poi tim benh vien gan day");
    check_parse("tìm chỗ rửa xe gần nhất", CPVN_INTENT_NAVIGATE, "rửa xe gần nhất", "poi tim cho rua xe");
    check_parse("tìm nhà thuốc", CPVN_INTENT_NAVIGATE, "nhà thuốc", "poi tim nha thuoc");
    check_parse("tìm atm gần đây", CPVN_INTENT_NAVIGATE, "atm gần đây", "poi tim atm gan day");
    check_parse("cây xăng gần đây", CPVN_INTENT_NAVIGATE, "cây xăng gần đây", "poi standalone cay xang gan day");
    check_parse("quán cà phê gần nhất", CPVN_INTENT_NAVIGATE, "quán cà phê gần nhất", "poi standalone cafe gan nhat");
    check_parse("bãi đỗ xe gần đây", CPVN_INTENT_NAVIGATE, "bãi đỗ xe gần đây", "poi standalone bai do xe");
    check_parse("trạm sạc gần nhất", CPVN_INTENT_NAVIGATE, "trạm sạc gần nhất", "poi standalone tram sac");
    check_parse("đổ xăng gần đây", CPVN_INTENT_NAVIGATE, "cây xăng gần đây", "poi do xang maps to cay xang");
    check_parse("chỗ đổ xăng gần nhất", CPVN_INTENT_NAVIGATE, "cây xăng gần nhất", "poi cho do xang maps to cay xang");
}

static void test_v040_spoken_numbers_extended(void) {
    /* Chained slashes & extra slash words */
    check_norm_num("1 linh 5 xuyệt 2 xuyệt 3", "105/2/3", "chained 1 linh 5 xuyet 2 xuyet 3");
    check_norm_num("25 gạch chéo 3", "25/3", "25 gach cheo 3");
    check_norm_num("25 xẹt 3", "25/3", "25 xet 3");
    check_norm_num("25 trên 3", "25/3", "25 tren 3");
    check_norm_num("10 trên 2 trên 4", "10/2/4", "chained tren slash");

    /* Compact hundreds */
    check_norm_num("một trăm mốt", "110", "110 compact mot tram mot");
    check_norm_num("hai trăm mốt", "210", "210 compact hai tram mot");
    check_norm_num("ba trăm hai", "320", "320 compact ba tram hai");
    check_norm_num("một trăm tư", "140", "140 compact mot tram tu");
    check_norm_num("một trăm rưỡi", "150", "150 compact mot tram ruoi");
    check_norm_num("hai trăm ba", "230", "230 compact hai tram ba");

    /* Administrative & road cues */
    check_norm_num("Quận một", "Quận 1", "Quan mot -> Quan 1");
    check_norm_num("Phường mười hai", "Phường 12", "Phuong muoi hai -> Phuong 12");
    check_norm_num("Vành đai ba", "Vành đai 3", "Vanh dai ba -> Vanh dai 3");
    check_norm_num("Quốc lộ một A", "Quốc lộ 1A", "Quoc lo mot A -> Quoc lo 1A");
    check_norm_num("số hai ba tư", "số 234", "so hai ba tu -> so 234");
    check_norm_num("ngõ hai bốn", "ngõ 24", "ngo hai bon -> ngo 24");
    check_norm_num("đường số bảy", "đường số 7", "duong so bay -> duong so 7");
    check_norm_num("cao tốc năm B", "cao tốc 5B", "cao toc nam B -> cao toc 5B");
    check_norm_num("khu hai", "khu 2", "khu hai -> khu 2");
    check_norm_num("tòa ba", "tòa 3", "toa ba -> toa 3");
    check_norm_num("nhà số mười lăm", "nhà số 15", "nha so muoi lam -> nha so 15");
    check_norm_num("xã hai", "xã 2", "xa hai -> xa 2");

    /* Proper noun preservation */
    check_norm_num("Hai Bà Trưng", "Hai Bà Trưng", "keep Hai Ba Trung");
    check_norm_num("Ba Đình", "Ba Đình", "keep Ba Dinh");
    check_norm_num("Ngã Tư Sở", "Ngã Tư Sở", "keep Nga Tu So");
    check_norm_num("Ngã Năm", "Ngã Năm", "keep Nga Nam");
    check_norm_num("Ngã Ba", "Ngã Ba", "keep Nga Ba");
    check_norm_num("Bảy Hiền", "Bảy Hiền", "keep Bay Hien");
    check_norm_num("Chín Nghĩa", "Chín Nghĩa", "keep Chin Nghia");
    check_norm_num("Năm Căn", "Năm Căn", "keep Nam Can");
    check_norm_num("Bốn Mùa", "Bốn Mùa", "keep Bon Mua");
    check_norm_num("Tam Đảo", "Tam Đảo", "keep Tam Dao");
    check_norm_num("Tứ Hiệp", "Tứ Hiệp", "keep Tu Hiep");
    check_norm_num("Đông Anh", "Đông Anh", "keep Dong Anh");
    check_norm_num("Ba Vì", "Ba Vì", "keep Ba Vi");
    check_norm_num("Mỹ Đình", "Mỹ Đình", "keep My Dinh");

    /* End-to-end NAVIGATE with spoken numbers */
    check_parse("chỉ đường tới 1 linh 5 xuyệt 2 xuyệt 3 Láng Hạ", CPVN_INTENT_NAVIGATE, "105/2/3 Láng Hạ", "nav chained slashes");
    check_parse("dẫn đường tới Quận một", CPVN_INTENT_NAVIGATE, "Quận 1", "nav Quan mot");
    check_parse("tới Phường mười hai", CPVN_INTENT_NAVIGATE, "Phường 12", "nav Phuong muoi hai");
    check_parse("chỉ đường tới Vành đai ba", CPVN_INTENT_NAVIGATE, "Vành đai 3", "nav Vanh dai ba");
    check_parse("chỉ đường tới số hai ba tư Hai Bà Trưng", CPVN_INTENT_NAVIGATE, "số 234 Hai Bà Trưng", "nav addr + proper noun");
}

static void test_v040_open_app_and_disambiguation(void) {
    check_parse("mở VietMap", CPVN_INTENT_OPEN_APP, "vietmap", "open vietmap");
    check_parse("mở VietMap Live", CPVN_INTENT_OPEN_APP, "vietmap", "open vietmap live");
    check_parse("mở Việt Map", CPVN_INTENT_OPEN_APP, "vietmap", "open viet map");
    check_parse("mở việt map live", CPVN_INTENT_OPEN_APP, "vietmap", "open viet map live");
    check_parse("bật việc map", CPVN_INTENT_OPEN_APP, "vietmap", "open stt viec map");
    check_parse("mở việt mát", CPVN_INTENT_OPEN_APP, "vietmap", "open stt viet mat");
    check_parse("mở việt mét", CPVN_INTENT_OPEN_APP, "vietmap", "open stt viet met");
    check_parse("mở Google Maps", CPVN_INTENT_OPEN_APP, "google_maps", "open google maps");
    check_parse("mở google map", CPVN_INTENT_OPEN_APP, "google_maps", "open google map");
    check_parse("mở bản đồ", CPVN_INTENT_OPEN_APP, "google_maps", "open ban do");
    check_parse("mở bản đồ Google", CPVN_INTENT_OPEN_APP, "google_maps", "open ban do google");
    check_parse("vào maps", CPVN_INTENT_OPEN_APP, "google_maps", "vao maps");
    check_parse("mở gu go map", CPVN_INTENT_OPEN_APP, "google_maps", "open stt gu go map");
    check_parse("mở YouTube Music", CPVN_INTENT_OPEN_APP, "youtube_music", "open ytm");
    check_parse("mở YouTube Music giúp anh đi", CPVN_INTENT_OPEN_APP, "youtube_music", "open ytm trailing polite");
    check_parse("chuyển sang yt music", CPVN_INTENT_OPEN_APP, "youtube_music", "chuyen sang yt music");
    check_parse("mở ứng dụng nhạc", CPVN_INTENT_OPEN_APP, "youtube_music", "open ung dung nhac");
    check_parse("mở YouTube", CPVN_INTENT_OPEN_APP, "youtube", "open youtube");
    check_parse("mở opaline", CPVN_INTENT_OPEN_APP, "youtube", "open opaline");
    check_parse("mở ytlite", CPVN_INTENT_OPEN_APP, "youtube", "open ytlite");
    check_parse("mở Spotify", CPVN_INTENT_OPEN_APP, "spotify", "open spotify");
    check_parse("mở áp suất lốp", CPVN_INTENT_OPEN_APP, "tpms", "open ap suat lop");
    check_parse("xem áp suất lốp", CPVN_INTENT_OPEN_APP, "tpms", "xem ap suat lop");
    check_parse("kiểm tra áp suất lốp", CPVN_INTENT_OPEN_APP, "tpms", "kiem tra ap suat lop");
    check_parse("kiểm tra tpms", CPVN_INTENT_OPEN_APP, "tpms", "kiem tra tpms");
    check_parse("mở cảm biến lốp", CPVN_INTENT_OPEN_APP, "tpms", "open cam bien lop");
    check_parse("mở lốp xe", CPVN_INTENT_OPEN_APP, "tpms", "open lop xe");
    check_parse("mở bánh xe", CPVN_INTENT_OPEN_APP, "tpms", "open banh xe");
    check_parse("mở cài đặt", CPVN_INTENT_OPEN_APP, "settings", "open cai dat");
    check_parse("mở settings", CPVN_INTENT_OPEN_APP, "settings", "open settings");
    check_parse("xem thời tiết", CPVN_INTENT_OPEN_APP, "weather", "xem thoi tiet");
    check_parse("mở thời tiết", CPVN_INTENT_OPEN_APP, "weather", "open thoi tiet");
    check_parse("xem lịch", CPVN_INTENT_OPEN_APP, "calendar", "xem lich");
    check_parse("mở lịch", CPVN_INTENT_OPEN_APP, "calendar", "open lich");
    check_parse("mở CarBridge", CPVN_INTENT_OPEN_APP, "carbridge", "open carbridge");
    check_parse("chuyển qua portal", CPVN_INTENT_OPEN_APP, "carbridge", "open portal");

    /* Disambiguation: app name WITH query must NOT become OPEN_APP */
    check_parse("mở YouTube Music Tuấn Hưng", CPVN_INTENT_PLAY_YTMUSIC, "Tuấn Hưng", "disambig ytm + song");
    check_parse("mở YouTube tin tức", CPVN_INTENT_PLAY_YOUTUBE, "tin tức", "disambig yt + video");
    check_parse("mở Google Maps tới Hồ Gươm", CPVN_INTENT_NAVIGATE, "Hồ Gươm", "disambig gmaps + dest");
    check_parse("mở bản đồ đến Sân bay Nội Bài", CPVN_INTENT_NAVIGATE, "Sân bay Nội Bài", "disambig ban do + dest");
}

static void test_v040_go_home(void) {
    check_parse("về màn hình chính", CPVN_INTENT_GO_HOME, "", "home ve man hinh chinh");
    check_parse("ve man hinh chinh", CPVN_INTENT_GO_HOME, "", "home unaccented");
    check_parse("màn hình chính", CPVN_INTENT_GO_HOME, "", "home man hinh chinh");
    check_parse("về trang chủ", CPVN_INTENT_GO_HOME, "", "home ve trang chu");
    check_parse("trang chủ", CPVN_INTENT_GO_HOME, "", "home trang chu");
    check_parse("ra màn hình chính", CPVN_INTENT_GO_HOME, "", "home ra man hinh chinh");
    check_parse("quay về màn hình chính", CPVN_INTENT_GO_HOME, "", "home quay ve man hinh chinh");
    check_parse("về dashboard", CPVN_INTENT_GO_HOME, "", "home ve dashboard");
    check_parse("mở dashboard", CPVN_INTENT_GO_HOME, "", "home mo dashboard");
    check_parse("về home", CPVN_INTENT_GO_HOME, "", "home ve home");
    check_parse("thoát ứng dụng", CPVN_INTENT_GO_HOME, "", "home thoat ung dung");
    check_parse("đóng ứng dụng", CPVN_INTENT_GO_HOME, "", "home dong ung dung");
    check_parse("về giao diện chính", CPVN_INTENT_GO_HOME, "", "home ve giao dien chinh");
}

static void test_v040_volume_intents(void) {
    /* VOLUME_UP */
    check_parse("tăng âm lượng", CPVN_INTENT_VOLUME_UP, "", "vol up tang am luong");
    check_parse("tăng âm lượng lên", CPVN_INTENT_VOLUME_UP, "", "vol up tang am luong len");
    check_parse("âm lượng to lên", CPVN_INTENT_VOLUME_UP, "", "vol up am luong to len");
    check_parse("to lên", CPVN_INTENT_VOLUME_UP, "", "vol up to len");
    check_parse("to lên chút đi", CPVN_INTENT_VOLUME_UP, "", "vol up to len chut di");
    check_parse("to hơn", CPVN_INTENT_VOLUME_UP, "", "vol up to hon");
    check_parse("lớn lên", CPVN_INTENT_VOLUME_UP, "", "vol up lon len");
    check_parse("lớn hơn", CPVN_INTENT_VOLUME_UP, "", "vol up lon hon");
    check_parse("tăng tiếng", CPVN_INTENT_VOLUME_UP, "", "vol up tang tieng");
    check_parse("nhạc to lên", CPVN_INTENT_VOLUME_UP, "", "vol up nhac to len");
    check_parse("vặn to lên", CPVN_INTENT_VOLUME_UP, "", "vol up van to len");
    check_parse("mở to lên", CPVN_INTENT_VOLUME_UP, "", "vol up mo to len");
    check_parse("tăng volume", CPVN_INTENT_VOLUME_UP, "", "vol up tang volume");
    check_parse("tăng âm thanh", CPVN_INTENT_VOLUME_UP, "", "vol up tang am thanh");
    check_parse("to tiếng lên", CPVN_INTENT_VOLUME_UP, "", "vol up to tieng len");

    /* VOLUME_DOWN */
    check_parse("giảm âm lượng", CPVN_INTENT_VOLUME_DOWN, "", "vol down giam am luong");
    check_parse("giảm âm lượng xuống", CPVN_INTENT_VOLUME_DOWN, "", "vol down giam am luong xuong");
    check_parse("hạ âm lượng", CPVN_INTENT_VOLUME_DOWN, "", "vol down ha am luong");
    check_parse("âm lượng nhỏ xuống", CPVN_INTENT_VOLUME_DOWN, "", "vol down am luong nho xuong");
    check_parse("âm lượng nhỏ lại", CPVN_INTENT_VOLUME_DOWN, "", "vol down am luong nho lai");
    check_parse("nhỏ xuống giúp anh", CPVN_INTENT_VOLUME_DOWN, "", "vol down nho xuong giup anh");
    check_parse("nhỏ đi", CPVN_INTENT_VOLUME_DOWN, "", "vol down nho di");
    check_parse("nhỏ lại", CPVN_INTENT_VOLUME_DOWN, "", "vol down nho lai");
    check_parse("nhỏ hơn", CPVN_INTENT_VOLUME_DOWN, "", "vol down nho hon");
    check_parse("bé lại", CPVN_INTENT_VOLUME_DOWN, "", "vol down be lai");
    check_parse("bé đi", CPVN_INTENT_VOLUME_DOWN, "", "vol down be di");
    check_parse("giảm tiếng", CPVN_INTENT_VOLUME_DOWN, "", "vol down giam tieng");
    check_parse("nhạc nhỏ lại", CPVN_INTENT_VOLUME_DOWN, "", "vol down nhac nho lai");
    check_parse("nhạc nhỏ xuống", CPVN_INTENT_VOLUME_DOWN, "", "vol down nhac nho xuong");
    check_parse("vặn nhỏ xuống", CPVN_INTENT_VOLUME_DOWN, "", "vol down van nho xuong");
    check_parse("giảm volume", CPVN_INTENT_VOLUME_DOWN, "", "vol down giam volume");
    check_parse("giảm âm thanh", CPVN_INTENT_VOLUME_DOWN, "", "vol down giam am thanh");
    check_parse("hạ tiếng", CPVN_INTENT_VOLUME_DOWN, "", "vol down ha tieng");

    /* VOLUME_MUTE */
    check_parse("tắt tiếng", CPVN_INTENT_VOLUME_MUTE, "", "vol mute tat tieng");
    check_parse("tắt âm thanh", CPVN_INTENT_VOLUME_MUTE, "", "vol mute tat am thanh");
    check_parse("tắt âm lượng", CPVN_INTENT_VOLUME_MUTE, "", "vol mute tat am luong");
    check_parse("tắt âm", CPVN_INTENT_VOLUME_MUTE, "", "vol mute tat am");
    check_parse("im tiếng", CPVN_INTENT_VOLUME_MUTE, "", "vol mute im tieng");
    check_parse("mute", CPVN_INTENT_VOLUME_MUTE, "", "vol mute english");
    check_parse("khóa tiếng", CPVN_INTENT_VOLUME_MUTE, "", "vol mute khoa tieng");

    /* VOLUME_UNMUTE */
    check_parse("bật tiếng", CPVN_INTENT_VOLUME_UNMUTE, "", "vol unmute bat tieng");
    check_parse("bật âm thanh", CPVN_INTENT_VOLUME_UNMUTE, "", "vol unmute bat am thanh");
    check_parse("bật âm lượng", CPVN_INTENT_VOLUME_UNMUTE, "", "vol unmute bat am luong");
    check_parse("mở tiếng", CPVN_INTENT_VOLUME_UNMUTE, "", "vol unmute mo tieng");
    check_parse("mở âm thanh", CPVN_INTENT_VOLUME_UNMUTE, "", "vol unmute mo am thanh");
    check_parse("bỏ tắt tiếng", CPVN_INTENT_VOLUME_UNMUTE, "", "vol unmute bo tat tieng");
    check_parse("unmute", CPVN_INTENT_VOLUME_UNMUTE, "", "vol unmute english");

    /* VOLUME_SET */
    check_parse("âm lượng 50 phần trăm", CPVN_INTENT_VOLUME_SET, "50", "vol set 50 phan tram");
    check_parse("âm lượng 50%", CPVN_INTENT_VOLUME_SET, "50", "vol set 50%");
    check_parse("âm lượng năm mươi phần trăm", CPVN_INTENT_VOLUME_SET, "50", "vol set spoken 50");
    check_parse("đặt âm lượng ba mươi lăm", CPVN_INTENT_VOLUME_SET, "35", "vol set spoken 35");
    check_parse("chỉnh âm lượng tám mươi", CPVN_INTENT_VOLUME_SET, "80", "vol set spoken 80");
    check_parse("để âm lượng 60", CPVN_INTENT_VOLUME_SET, "60", "vol set 60");
    check_parse("mở âm lượng 75%", CPVN_INTENT_VOLUME_SET, "75", "vol set mo am luong 75%");
    check_parse("tăng âm lượng lên 80", CPVN_INTENT_VOLUME_SET, "80", "vol set tang len 80");
    check_parse("giảm âm lượng xuống 20", CPVN_INTENT_VOLUME_SET, "20", "vol set giam xuong 20");
    check_parse("hạ âm lượng xuống 15", CPVN_INTENT_VOLUME_SET, "15", "vol set ha xuong 15");
    check_parse("volume 40", CPVN_INTENT_VOLUME_SET, "40", "vol set volume 40");
    check_parse("âm lượng mức 70", CPVN_INTENT_VOLUME_SET, "70", "vol set muc 70");
    check_parse("âm lượng tối đa", CPVN_INTENT_VOLUME_SET, "100", "vol set toi da");
    check_parse("âm lượng max", CPVN_INTENT_VOLUME_SET, "100", "vol set max");
    check_parse("âm lượng hết cỡ", CPVN_INTENT_VOLUME_SET, "100", "vol set het co");
    check_parse("âm lượng tối thiểu", CPVN_INTENT_VOLUME_SET, "10", "vol set toi thieu");
    check_parse("âm lượng min", CPVN_INTENT_VOLUME_SET, "10", "vol set min");
    check_parse("âm lượng một nửa", CPVN_INTENT_VOLUME_SET, "50", "vol set mot nua");
    check_parse("âm lượng giữa", CPVN_INTENT_VOLUME_SET, "50", "vol set giua");
    check_parse("âm lượng 150", CPVN_INTENT_VOLUME_SET, "100", "vol set clamp high 100");
    check_parse("âm lượng 0", CPVN_INTENT_VOLUME_SET, "0", "vol set 0");
}

static void test_v040_time_and_date(void) {
    check_parse("mấy giờ rồi em ơi", CPVN_INTENT_QUERY_TIME, "", "time may gio roi em oi");
    check_parse("may gio roi", CPVN_INTENT_QUERY_TIME, "", "time unaccented");
    check_parse("bây giờ là mấy giờ", CPVN_INTENT_QUERY_TIME, "", "time bay gio la may gio");
    check_parse("bây giờ mấy giờ", CPVN_INTENT_QUERY_TIME, "", "time bay gio may gio");
    check_parse("giờ là mấy giờ", CPVN_INTENT_QUERY_TIME, "", "time gio la may gio");
    check_parse("hiện tại mấy giờ", CPVN_INTENT_QUERY_TIME, "", "time hien tai may gio");
    check_parse("xem giờ", CPVN_INTENT_QUERY_TIME, "", "time xem gio");
    check_parse("mấy giờ", CPVN_INTENT_QUERY_TIME, "", "time bare may gio");

    check_parse("hôm nay thứ mấy", CPVN_INTENT_QUERY_DATE, "", "date hom nay thu may");
    check_parse("hôm nay là thứ mấy", CPVN_INTENT_QUERY_DATE, "", "date hom nay la thu may");
    check_parse("hôm nay ngày mấy", CPVN_INTENT_QUERY_DATE, "", "date hom nay ngay may");
    check_parse("hôm nay là ngày mấy", CPVN_INTENT_QUERY_DATE, "", "date hom nay la ngay may");
    check_parse("hôm nay ngày bao nhiêu", CPVN_INTENT_QUERY_DATE, "", "date hom nay ngay bao nhieu");
    check_parse("hôm nay là ngày bao nhiêu", CPVN_INTENT_QUERY_DATE, "", "date hom nay la ngay bao nhieu");
    check_parse("ngày hôm nay", CPVN_INTENT_QUERY_DATE, "", "date ngay hom nay");
    check_parse("xem ngày", CPVN_INTENT_QUERY_DATE, "", "date xem ngay");
    check_parse("xem lịch hôm nay", CPVN_INTENT_QUERY_DATE, "", "date xem lich hom nay");
}

static void test_v040_media_and_nav_stop_expanded(void) {
    /* NAV_STOP */
    check_parse("hủy lộ trình", CPVN_INTENT_NAV_STOP, "", "navstop huy lo trinh");
    check_parse("dừng lộ trình", CPVN_INTENT_NAV_STOP, "", "navstop dung lo trinh");
    check_parse("thoát dẫn đường", CPVN_INTENT_NAV_STOP, "", "navstop thoat dan duong");
    check_parse("thoát chỉ đường", CPVN_INTENT_NAV_STOP, "", "navstop thoat chi duong");
    check_parse("thôi không đi nữa", CPVN_INTENT_NAV_STOP, "", "navstop thoi khong di nua");
    check_parse("không đi nữa", CPVN_INTENT_NAV_STOP, "", "navstop khong di nua");
    check_parse("tắt bản đồ", CPVN_INTENT_NAV_STOP, "", "navstop tat ban do");
    check_parse("đóng bản đồ", CPVN_INTENT_NAV_STOP, "", "navstop dong ban do");
    check_parse("tắt định vị", CPVN_INTENT_NAV_STOP, "", "navstop tat dinh vi");
    check_parse("dừng định vị", CPVN_INTENT_NAV_STOP, "", "navstop dung dinh vi");
    check_parse("hủy đường đi", CPVN_INTENT_NAV_STOP, "", "navstop huy duong di");

    /* MEDIA_PAUSE */
    check_parse("ngừng nhạc", CPVN_INTENT_MEDIA_PAUSE, "", "pause ngung nhac");
    check_parse("ngừng phát", CPVN_INTENT_MEDIA_PAUSE, "", "pause ngung phat");
    check_parse("dừng phát", CPVN_INTENT_MEDIA_PAUSE, "", "pause dung phat");
    check_parse("dừng lại", CPVN_INTENT_MEDIA_PAUSE, "", "pause dung lai");
    check_parse("pause", CPVN_INTENT_MEDIA_PAUSE, "", "pause english");
    check_parse("stop nhạc", CPVN_INTENT_MEDIA_PAUSE, "", "pause stop nhac");

    /* MEDIA_PLAY */
    check_parse("tiếp tục nhạc", CPVN_INTENT_MEDIA_PLAY, "", "play tiep tuc nhac");
    check_parse("mở lại nhạc", CPVN_INTENT_MEDIA_PLAY, "", "play mo lai nhac");
    check_parse("chơi tiếp", CPVN_INTENT_MEDIA_PLAY, "", "play choi tiep");
    check_parse("nghe tiếp", CPVN_INTENT_MEDIA_PLAY, "", "play nghe tiep");
    check_parse("play", CPVN_INTENT_MEDIA_PLAY, "", "play english");
    check_parse("resume", CPVN_INTENT_MEDIA_PLAY, "", "play resume");

    /* MEDIA_NEXT */
    check_parse("đổi bài", CPVN_INTENT_MEDIA_NEXT, "", "next doi bai");
    check_parse("bài khác", CPVN_INTENT_MEDIA_NEXT, "", "next bai khac");
    check_parse("bài sau", CPVN_INTENT_MEDIA_NEXT, "", "next bai sau");
    check_parse("bài kế tiếp", CPVN_INTENT_MEDIA_NEXT, "", "next bai ke tiep");
    check_parse("bỏ qua", CPVN_INTENT_MEDIA_NEXT, "", "next bo qua");
    check_parse("bỏ qua bài này", CPVN_INTENT_MEDIA_NEXT, "", "next bo qua bai nay");
    check_parse("qua bài khác", CPVN_INTENT_MEDIA_NEXT, "", "next qua bai khac");
    check_parse("nhảy bài", CPVN_INTENT_MEDIA_NEXT, "", "next nhay bai");
    check_parse("next", CPVN_INTENT_MEDIA_NEXT, "", "next english");
    check_parse("skip", CPVN_INTENT_MEDIA_NEXT, "", "next skip");
    check_parse("next bài", CPVN_INTENT_MEDIA_NEXT, "", "next bai");
    check_parse("skip bài", CPVN_INTENT_MEDIA_NEXT, "", "next skip bai");

    /* MEDIA_PREV */
    check_parse("lùi lại", CPVN_INTENT_MEDIA_PREV, "", "prev lui lai");
    check_parse("bài vừa rồi", CPVN_INTENT_MEDIA_PREV, "", "prev bai vua roi");
    check_parse("bài cũ", CPVN_INTENT_MEDIA_PREV, "", "prev bai cu");
    check_parse("nghe lại bài trước", CPVN_INTENT_MEDIA_PREV, "", "prev nghe lai bai truoc");
    check_parse("nghe lại bài vừa rồi", CPVN_INTENT_MEDIA_PREV, "", "prev nghe lai bai vua roi");
    check_parse("nghe lại", CPVN_INTENT_MEDIA_PREV, "", "prev nghe lai");
    check_parse("phát lại bài trước", CPVN_INTENT_MEDIA_PREV, "", "prev phat lai bai truoc");
    check_parse("phát lại từ đầu", CPVN_INTENT_MEDIA_PREV, "", "prev phat lai tu dau");
    check_parse("previous", CPVN_INTENT_MEDIA_PREV, "", "prev english");
    check_parse("back bài", CPVN_INTENT_MEDIA_PREV, "", "prev back bai");
}

static void test_v040_negative_phone_calls(void) {
    /* Phone call intents are STRICTLY EXCLUDED (no CALL intent, no tel://) */
    check_parse("gọi cho vợ", CPVN_INTENT_UNKNOWN, "", "neg call vo");
    check_parse("gọi 0912345678", CPVN_INTENT_UNKNOWN, "", "neg call synthetic phone");
    check_parse("goi dien cho me", CPVN_INTENT_UNKNOWN, "", "neg call dien me");
    check_parse("gọi điện thoại cho anh", CPVN_INTENT_UNKNOWN, "", "neg call dien thoai");
    check_parse("gọi số 0900000001", CPVN_INTENT_UNKNOWN, "", "neg call number");
    check_parse("em ơi gọi cho bố giúp anh", CPVN_INTENT_UNKNOWN, "", "neg wrapped call");
    check_parse("call 0123456789", CPVN_INTENT_UNKNOWN, "", "neg english call");
    check_parse("gọi taxi", CPVN_INTENT_UNKNOWN, "", "neg call taxi");
    check_parse("nhắn tin cho bạn", CPVN_INTENT_UNKNOWN, "", "neg sms");
    check_parse("gửi tin nhắn", CPVN_INTENT_UNKNOWN, "", "neg send message");
}

static void test_v041_ytm_ipc(void) {
    uint64_t hi = 0;
    uint64_t lo = 0;
    char vid[CPVN_YTM_VIDEO_ID_LEN + 1];
    uint16_t seq = 0;
    uint8_t flags = 0;
    uint8_t status = 0;
    uint8_t method = 0;
    uint32_t detail = 0;

    /* Notify key constants */
    ASSERT_STR_EQ(CPVN_NOTIFY_YTM_OPENURL, "com.hoan.carplayvnvoice.ytm_openurl", "notify openurl key");
    ASSERT_STR_EQ(CPVN_NOTIFY_YTM_VID_HI, "com.hoan.carplayvnvoice.ytm_vid_hi", "notify vid_hi key");
    ASSERT_STR_EQ(CPVN_NOTIFY_YTM_VID_LO, "com.hoan.carplayvnvoice.ytm_vid_lo", "notify vid_lo key");
    ASSERT_STR_EQ(CPVN_NOTIFY_YTM_OPENURL_ACK, "com.hoan.carplayvnvoice.ytm_openurl.ack", "notify ack key");
    ASSERT_INT_EQ((int)CPVN_YTM_DEFAULT_FLAGS, 0x0D, "default flags 0x0D");

    /* Valid roundtrips with edge seq and flags */
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXcQ", 1u, 0x0Du, &hi, &lo), 0, "pack seq=1");
    ASSERT_INT_EQ((int)(hi >> 48), 1, "hi seq bits");
    ASSERT_INT_EQ((int)(lo >> 48), 1, "lo seq bits");
    ASSERT_INT_EQ((int)((lo >> 40) & 0xFFu), 0x0D, "lo flags bits");
    ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo, vid, sizeof(vid), &seq, &flags), 0, "unpack seq=1");
    ASSERT_STR_EQ(vid, "dQw4w9WgXcQ", "roundtrip vid seq=1");
    ASSERT_INT_EQ((int)seq, 1, "roundtrip seq=1");
    ASSERT_INT_EQ((int)flags, 0x0D, "roundtrip flags=0x0D");

    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("Ab_-0129Zz9", 65535u, 0xFFu, &hi, &lo), 0, "pack seq=65535 flags=0xFF");
    ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo, vid, sizeof(vid), &seq, &flags), 0, "unpack seq=65535");
    ASSERT_STR_EQ(vid, "Ab_-0129Zz9", "roundtrip vid mixed chars");
    ASSERT_INT_EQ((int)seq, 65535, "roundtrip seq=65535");
    ASSERT_INT_EQ((int)flags, 0xFF, "roundtrip flags=0xFF");

    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("01234567890", 256u, 0x00u, &hi, &lo), 0, "pack seq=256 flags=0");
    ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo, vid, sizeof(vid), NULL, NULL), 0, "unpack optional NULLs");
    ASSERT_STR_EQ(vid, "01234567890", "roundtrip digits vid");

    /* Cover every allowed character class [A-Za-z0-9_-] */
    {
        const char *alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-";
        size_t pos = 0;
        size_t alpha_len = strlen(alphabet);
        while (pos < alpha_len) {
            char chunk[12];
            size_t j;
            for (j = 0; j < 11u; j++) {
                chunk[j] = alphabet[(pos + j) % alpha_len];
            }
            chunk[11] = '\0';
            uint16_t s = (uint16_t)(100u + pos);
            uint8_t f = (uint8_t)(pos & 0x0Fu);
            ASSERT_INT_EQ(cpvn_pack_ytm_ipc(chunk, s, f, &hi, &lo), 0, "alphabet pack");
            ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo, vid, sizeof(vid), &seq, &flags), 0, "alphabet unpack");
            ASSERT_STR_EQ(vid, chunk, "alphabet roundtrip");
            ASSERT_INT_EQ((int)seq, (int)s, "alphabet seq");
            ASSERT_INT_EQ((int)flags, (int)f, "alphabet flags");
            pos += 11u;
        }
    }

    /* Invalid lengths & NULL pointers */
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc(NULL, 1u, 0x0Du, &hi, &lo), -1, "pack NULL vid");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXcQ", 1u, 0x0Du, NULL, &lo), -1, "pack NULL hi");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXcQ", 1u, 0x0Du, &hi, NULL), -1, "pack NULL lo");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("", 1u, 0x0Du, &hi, &lo), -1, "pack empty vid");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXc", 1u, 0x0Du, &hi, &lo), -1, "pack 10-char vid");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXcQQ", 1u, 0x0Du, &hi, &lo), -1, "pack 12-char vid");

    /* Invalid characters in vid */
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXc ", 1u, 0x0Du, &hi, &lo), -1, "pack space");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXc!", 1u, 0x0Du, &hi, &lo), -1, "pack bang");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9/gXcQ", 1u, 0x0Du, &hi, &lo), -1, "pack slash");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w+WgXcQ", 1u, 0x0Du, &hi, &lo), -1, "pack plus");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXc=", 1u, 0x0Du, &hi, &lo), -1, "pack equals");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXc?", 1u, 0x0Du, &hi, &lo), -1, "pack question");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc(".Qw4w9WgXcQ", 1u, 0x0Du, &hi, &lo), -1, "pack dot");
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgX\xC3\xA9", 1u, 0x0Du, &hi, &lo), -1, "pack non-ascii");

    /* seq == 0 rejection */
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXcQ", 0u, 0x0Du, &hi, &lo), -1, "pack seq=0");

    /* Torn-read protection & corrupted unpack inputs */
    ASSERT_INT_EQ(cpvn_pack_ytm_ipc("dQw4w9WgXcQ", 42u, 0x0Du, &hi, &lo), 0, "pack baseline seq=42");
    {
        uint64_t hi2 = 0, lo2 = 0;
        ASSERT_INT_EQ(cpvn_pack_ytm_ipc("AbCdEfGhIjK", 43u, 0x05u, &hi2, &lo2), 0, "pack seq=43");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo2, vid, sizeof(vid), &seq, &flags), -1, "torn read hi42/lo43");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi2, lo, vid, sizeof(vid), &seq, &flags), -1, "torn read hi43/lo42");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi & 0x0000FFFFFFFFFFFFULL, lo, vid, sizeof(vid), &seq, &flags), -1, "unpack hi seq=0");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo & 0x0000FFFFFFFFFFFFULL, vid, sizeof(vid), &seq, &flags), -1, "unpack lo seq=0");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi & 0x0000FFFFFFFFFFFFULL, lo & 0x0000FFFFFFFFFFFFULL, vid, sizeof(vid), &seq, &flags), -1, "unpack both seq=0");
        /* Inject invalid byte into hi and lo */
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi ^ 0xFFULL, lo, vid, sizeof(vid), &seq, &flags), -1, "unpack bad char in hi");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo ^ 0xFFULL, vid, sizeof(vid), &seq, &flags), -1, "unpack bad char in lo");
        /* Tiny buffer / NULL output */
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo, NULL, sizeof(vid), &seq, &flags), -1, "unpack NULL buf");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo, vid, 11u, &seq, &flags), -1, "unpack cap=11");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo, vid, 0u, &seq, &flags), -1, "unpack cap=0");
    }

    /* ACK pack/unpack roundtrips */
    {
        uint64_t ack = cpvn_pack_ytm_ack(12345u, CPVN_YTM_STATUS_OK, CPVN_YTM_METHOD_APPLINK_VND, 0xDEADBEEFu);
        ASSERT_INT_EQ(cpvn_unpack_ytm_ack(ack, &seq, &status, &method, &detail), 0, "unpack valid ack");
        ASSERT_INT_EQ((int)seq, 12345, "ack seq");
        ASSERT_INT_EQ((int)status, (int)CPVN_YTM_STATUS_OK, "ack status");
        ASSERT_INT_EQ((int)method, (int)CPVN_YTM_METHOD_APPLINK_VND, "ack method");
        ASSERT_TRUE(detail == 0xDEADBEEFu, "ack detail 32-bit");

        ack = cpvn_pack_ytm_ack(65535u, CPVN_YTM_STATUS_ERR, CPVN_YTM_METHOD_PLAY_MEDIA_ID, CPVN_YTM_DETAIL_EXCEPTION | CPVN_YTM_DETAIL_NO_DELEGATE);
        ASSERT_INT_EQ(cpvn_unpack_ytm_ack(ack, &seq, &status, &method, &detail), 0, "unpack ack max seq");
        ASSERT_INT_EQ((int)seq, 65535, "ack max seq");
        ASSERT_INT_EQ((int)status, (int)CPVN_YTM_STATUS_ERR, "ack err status");
        ASSERT_INT_EQ((int)method, (int)CPVN_YTM_METHOD_PLAY_MEDIA_ID, "ack method play_media_id");
        ASSERT_TRUE(detail == (CPVN_YTM_DETAIL_EXCEPTION | CPVN_YTM_DETAIL_NO_DELEGATE), "ack detail flags");

        ASSERT_INT_EQ(cpvn_unpack_ytm_ack(ack, NULL, NULL, NULL, NULL), 0, "unpack ack optional NULLs");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ack(cpvn_pack_ytm_ack(0u, 1u, 1u, 0u), &seq, &status, &method, &detail), -1, "unpack ack seq=0");
    }
}

static void test_v042_genre_mix_and_multi_video_ids(void) {
    /* Positive genre/mood/collection/mix queries */
    static const char *const kGenrePos[] = {
        "nhạc remix",
        "nhac remix",
        "nhạc bolero",
        "nhạc trữ tình",
        "nhac tru tinh",
        "nhạc trẻ",
        "nhạc trịnh",
        "nhac trinh",
        "nhạc không lời",
        "nhạc tiền chiến",
        "nhạc phòng trà",
        "nhạc việt",
        "liên khúc bolero",
        "lien khuc nhac vang",
        "tuyển tập nhạc trẻ",
        "nonstop 2025",
        "sơn tùng liên khúc",
        "lofi",
        "acoustic",
        "bolero",
        "khong loi",
        "nhac hay",
        "dj remix",
        "edm",
        "hip hop",
        "bossa nova",
        "trịnh"
    };
    /* Negative specific song/artist queries */
    static const char *const kGenreNeg[] = {
        "",
        "nơi này có anh",
        "noi nay co anh",
        "sơn tùng",
        "lạc trôi",
        "em gái mưa",
        "hồng nhan",
        "cắt đôi nỗi sầu",
        "bông hoa đẹp nhất",
        "đom đóm",
        "mỹ tâm"
    };
    size_t i;

    ASSERT_INT_EQ(cpvn_is_genre_mix_query(NULL), 0, "genre mix NULL");
    for (i = 0; i < sizeof(kGenrePos) / sizeof(kGenrePos[0]); ++i) {
        ASSERT_INT_EQ(cpvn_is_genre_mix_query(kGenrePos[i]), 1, kGenrePos[i]);
    }
    for (i = 0; i < sizeof(kGenreNeg) / sizeof(kGenreNeg[0]); ++i) {
        ASSERT_INT_EQ(cpvn_is_genre_mix_query(kGenreNeg[i]), 0, kGenreNeg[i]);
    }

    /* Multi videoId extraction, deduplication, whitespace tolerance, bounds */
    {
        const char *json =
            "{\"items\":["
            "{\"videoId\":\"AAAAAAAAAAA\"},"
            "{\"videoId\" : \"BBBBBBBBBBB\"},"
            "{\"videoId\":\"AAAAAAAAAAA\"},"
            "{\"videoId\":\"short\"},"
            "{\"videoId\":\"bad!char123\"},"
            "{\"videoId\":\"CCCCCCCCCCC\"},"
            "{\"videoId\":\"DDDDDDDDDDD\"}"
            "]}";
        char ids[4][CPVN_VIDEO_ID_LEN + 1];
        char first[CPVN_VIDEO_ID_LEN + 1];
        int n;

        ASSERT_INT_EQ(cpvn_extract_video_ids(NULL, ids, 4), -1, "extract_ids NULL json");
        ASSERT_INT_EQ(cpvn_extract_video_ids(json, NULL, 4), -1, "extract_ids NULL out");
        ASSERT_INT_EQ(cpvn_extract_video_ids(json, ids, 0), -1, "extract_ids max_ids=0");
        ASSERT_INT_EQ(cpvn_extract_video_ids("{\"none\":1}", ids, 4), 0, "extract_ids zero match");

        n = cpvn_extract_video_ids(json, ids, 3);
        ASSERT_INT_EQ(n, 3, "extract_ids cap=3 dedup");
        ASSERT_STR_EQ(ids[0], "AAAAAAAAAAA", "extract_ids[0]");
        ASSERT_STR_EQ(ids[1], "BBBBBBBBBBB", "extract_ids[1]");
        ASSERT_STR_EQ(ids[2], "CCCCCCCCCCC", "extract_ids[2]");

        n = cpvn_extract_video_ids(json, ids, 4);
        ASSERT_INT_EQ(n, 4, "extract_ids cap=4 all distinct");
        ASSERT_STR_EQ(ids[3], "DDDDDDDDDDD", "extract_ids[3]");

        ASSERT_INT_EQ(cpvn_extract_first_video_id(json, first, sizeof(first)), 0, "first id ok");
        ASSERT_STR_EQ(first, "AAAAAAAAAAA", "first id matches ids[0]");
    }

    /* v0.4.2 IPC flags: prefer youtubemusic:// (0x0F) */
    {
        uint64_t hi = 0, lo = 0;
        char vid[CPVN_YTM_VIDEO_ID_LEN + 1];
        uint16_t seq = 0;
        uint8_t flags = 0;
        uint8_t status = 0, method = 0;
        uint32_t detail = 0;
        uint8_t v042_flags = (uint8_t)(CPVN_YTM_DEFAULT_FLAGS | CPVN_YTM_FLAG_PREFER_YTM_SCHEME);
        ASSERT_INT_EQ((int)v042_flags, 0x0F, "v042 prefer_ytm flags 0x0F");
        ASSERT_INT_EQ(cpvn_pack_ytm_ipc("npFLaV5u3nk", 77u, v042_flags, &hi, &lo), 0, "pack v042 flags");
        ASSERT_INT_EQ(cpvn_unpack_ytm_ipc(hi, lo, vid, sizeof(vid), &seq, &flags), 0, "unpack v042 flags");
        ASSERT_STR_EQ(vid, "npFLaV5u3nk", "v042 vid roundtrip");
        ASSERT_INT_EQ((int)flags, 0x0F, "v042 flags roundtrip");
        ASSERT_TRUE((flags & CPVN_YTM_FLAG_PREFER_YTM_SCHEME) != 0, "prefer ytm flag set");

        ASSERT_INT_EQ(cpvn_unpack_ytm_ack(
                          cpvn_pack_ytm_ack(77u, CPVN_YTM_STATUS_OK, CPVN_YTM_METHOD_APPLINK_YTM, CPVN_YTM_DETAIL_DELEGATE_OK),
                          &seq, &status, &method, &detail),
                      0,
                      "v042 applink_ytm ack unpack");
        ASSERT_INT_EQ((int)method, (int)CPVN_YTM_METHOD_APPLINK_YTM, "v042 ack method applink_ytm");
    }
}

static void test_v051_natural_music_phrases(void) {
    /* Natural Vietnamese music requests must parse to PLAY_YTMUSIC with clean queries */
    check_parse("bật nhạc remix", CPVN_INTENT_PLAY_YTMUSIC, "nhạc remix", "v051 bat nhac remix");
    check_parse("mở nhạc remix", CPVN_INTENT_PLAY_YTMUSIC, "nhạc remix", "v051 mo nhac remix");
    check_parse("phát nhạc trữ tình", CPVN_INTENT_PLAY_YTMUSIC, "nhạc trữ tình", "v051 phat nhac tru tinh");
    check_parse("nghe nhạc bolero", CPVN_INTENT_PLAY_YTMUSIC, "nhạc bolero", "v051 nghe nhac bolero");
    check_parse("đổi sang nhạc bolero", CPVN_INTENT_PLAY_YTMUSIC, "nhạc bolero", "v051 doi sang nhac bolero");
    check_parse("chuyển sang nhạc trẻ", CPVN_INTENT_PLAY_YTMUSIC, "nhạc trẻ", "v051 chuyen sang nhac tre");
    check_parse("chuyển qua nhạc trữ tình", CPVN_INTENT_PLAY_YTMUSIC, "nhạc trữ tình", "v051 chuyen qua nhac tru tinh");
    check_parse("đổi qua nhạc remix", CPVN_INTENT_PLAY_YTMUSIC, "nhạc remix", "v051 doi qua nhac remix");
    check_parse("chuyển nhạc remix", CPVN_INTENT_PLAY_YTMUSIC, "nhạc remix", "v051 chuyen nhac remix");
    check_parse("đổi nhạc trữ tình", CPVN_INTENT_PLAY_YTMUSIC, "nhạc trữ tình", "v051 doi nhac tru tinh");
    check_parse("bật bài Cắt đôi nỗi sầu", CPVN_INTENT_PLAY_YTMUSIC, "Cắt đôi nỗi sầu", "v051 bat bai song");
    check_parse("chuyển sang bài Cắt đôi nỗi sầu", CPVN_INTENT_PLAY_YTMUSIC, "Cắt đôi nỗi sầu", "v051 chuyen sang bai song");
    check_parse("đổi sang bài Nơi này có anh", CPVN_INTENT_PLAY_YTMUSIC, "Nơi này có anh", "v051 doi sang bai song");
    check_parse("chơi nhạc remix", CPVN_INTENT_PLAY_YTMUSIC, "nhạc remix", "v051 choi nhac remix");
    check_parse("chơi bài Cắt đôi nỗi sầu", CPVN_INTENT_PLAY_YTMUSIC, "Cắt đôi nỗi sầu", "v051 choi bai song");
    check_parse("kiếm nhạc remix", CPVN_INTENT_PLAY_YTMUSIC, "nhạc remix", "v051 kiem nhac remix");
    check_parse("sang nhạc remix", CPVN_INTENT_PLAY_YTMUSIC, "nhạc remix", "v051 sang nhac remix");
    check_parse("qua nhạc remix", CPVN_INTENT_PLAY_YTMUSIC, "nhạc remix", "v051 qua nhac remix");

    /* Bare playback resume phrases must stay MEDIA_PLAY */
    check_parse("bật nhạc", CPVN_INTENT_MEDIA_PLAY, "", "v051 bare bat nhac");
    check_parse("mở nhạc", CPVN_INTENT_MEDIA_PLAY, "", "v051 bare mo nhac");
    check_parse("phát nhạc", CPVN_INTENT_MEDIA_PLAY, "", "v051 bare phat nhac");
    check_parse("nghe nhạc", CPVN_INTENT_MEDIA_PLAY, "", "v051 bare nghe nhac");
    check_parse("bật nhạc đi", CPVN_INTENT_MEDIA_PLAY, "", "v051 bare bat nhac di");
    check_parse("mở nhạc đi", CPVN_INTENT_MEDIA_PLAY, "", "v051 bare mo nhac di");
    check_parse("phát nhạc đi", CPVN_INTENT_MEDIA_PLAY, "", "v051 bare phat nhac di");
    check_parse("bật nhạc lên", CPVN_INTENT_MEDIA_PLAY, "", "v051 bat nhac len");
    check_parse("mở nhạc lên", CPVN_INTENT_MEDIA_PLAY, "", "v051 mo nhac len");
    check_parse("phát nhạc lên", CPVN_INTENT_MEDIA_PLAY, "", "v051 phat nhac len");
    check_parse("tiếp tục phát", CPVN_INTENT_MEDIA_PLAY, "", "v051 tiep tuc phat");

    /* Next-track phrases */
    check_parse("đổi bài khác", CPVN_INTENT_MEDIA_NEXT, "", "v051 doi bai khac");
    check_parse("chuyển bài khác", CPVN_INTENT_MEDIA_NEXT, "", "v051 chuyen bai khac");
    check_parse("chuyển sang bài khác", CPVN_INTENT_MEDIA_NEXT, "", "v051 chuyen sang bai khac");
    check_parse("đổi sang bài khác", CPVN_INTENT_MEDIA_NEXT, "", "v051 doi sang bai khac");

    /* Genre-mix classification sanity check */
    ASSERT_INT_EQ(cpvn_is_genre_mix_query("nhạc remix"), 1, "v051 remix genre mix");
    ASSERT_INT_EQ(cpvn_is_genre_mix_query("nhạc trữ tình"), 1, "v051 tru tinh genre mix");
    ASSERT_INT_EQ(cpvn_is_genre_mix_query("nhạc bolero"), 1, "v051 bolero genre mix");
    ASSERT_INT_EQ(cpvn_is_genre_mix_query("nhạc trẻ"), 1, "v051 nhac tre genre mix");
    ASSERT_INT_EQ(cpvn_is_genre_mix_query("Cắt đôi nỗi sầu"), 0, "v051 specific song not genre mix");
}

static void test_v052_ytm_ack_detail_guards(void) {
    uint16_t seq = 0;
    uint8_t status = 0;
    uint8_t method = 0;
    uint32_t detail = 0;

    /* Live trap detail=0x2c: BACKGROUND(0x04) | DELEGATE_OK(0x08) | NOWPLAYING(0x20), missing CARPLAY_CTRL(0x40) */
    ASSERT_INT_EQ(cpvn_unpack_ytm_ack(
                      cpvn_pack_ytm_ack(25102u, CPVN_YTM_STATUS_OK, CPVN_YTM_METHOD_PLAIN_YTM, 0x2cu),
                      &seq, &status, &method, &detail),
                  0,
                  "v052 unpack 0x2c");
    ASSERT_INT_EQ((int)(detail & CPVN_YTM_DETAIL_CARPLAY_CTRL_PRESENT), 0, "v052 0x2c missing 0x40 triggers wake");

    /* Healthy live detail=0x6c: BACKGROUND(0x04) | DELEGATE_OK(0x08) | NOWPLAYING(0x20) | CARPLAY_CTRL(0x40) */
    ASSERT_INT_EQ(cpvn_unpack_ytm_ack(
                      cpvn_pack_ytm_ack(25102u, CPVN_YTM_STATUS_OK, CPVN_YTM_METHOD_PLAIN_YTM, 0x6cu),
                      &seq, &status, &method, &detail),
                  0,
                  "v052 unpack 0x6c");
    ASSERT_TRUE((detail & CPVN_YTM_DETAIL_CARPLAY_CTRL_PRESENT) != 0u, "v052 0x6c has 0x40 no wake");

    /* Live wake duplicate ACK detail=0xe9: 0x69 | DUPLICATE_SEQ(0x80) still preserves 0x40 */
    ASSERT_INT_EQ(cpvn_unpack_ytm_ack(
                      cpvn_pack_ytm_ack(8054u, CPVN_YTM_STATUS_OK, CPVN_YTM_METHOD_PLAIN_YTM, 0xe9u),
                      &seq, &status, &method, &detail),
                  0,
                  "v052 unpack 0xe9");
    ASSERT_INT_EQ((int)seq, 8054, "v052 0xe9 seq");
    ASSERT_TRUE((detail & CPVN_YTM_DETAIL_DUPLICATE_SEQ) != 0u, "v052 0xe9 dup bit set");
    ASSERT_TRUE((detail & CPVN_YTM_DETAIL_CARPLAY_CTRL_PRESENT) != 0u, "v052 0xe9 preserves 0x40");

    /* Cold-start active ACK detail=0x49: ACTIVE(0x01) | DELEGATE_OK(0x08) | CARPLAY_CTRL(0x40) */
    ASSERT_INT_EQ(cpvn_unpack_ytm_ack(
                      cpvn_pack_ytm_ack(3209u, CPVN_YTM_STATUS_OK, CPVN_YTM_METHOD_PLAIN_YTM, 0x49u),
                      &seq, &status, &method, &detail),
                  0,
                  "v052 unpack 0x49");
    ASSERT_TRUE((detail & CPVN_YTM_DETAIL_CARPLAY_CTRL_PRESENT) != 0u, "v052 0x49 has 0x40");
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
    test_vn_spoken_numbers();
    test_v040_intent_names();
    test_v040_wrappers_and_politeness();
    test_v040_music_smart_nlu();
    test_v040_flexible_nav_and_poi();
    test_v040_spoken_numbers_extended();
    test_v040_open_app_and_disambiguation();
    test_v040_go_home();
    test_v040_volume_intents();
    test_v040_time_and_date();
    test_v040_media_and_nav_stop_expanded();
    test_v040_negative_phone_calls();
    test_v041_ytm_ipc();
    test_v042_genre_mix_and_multi_video_ids();
    test_v051_natural_music_phrases();
    test_v052_ytm_ack_detail_guards();

    if (g_tests_failed > 0) {
        fprintf(stderr, "FAILED: %d/%d assertions failed\n", g_tests_failed, g_tests_run);
        return 1;
    }
    printf("PASS: %d/%d assertions passed\n", g_tests_run, g_tests_run);
    return 0;
}
