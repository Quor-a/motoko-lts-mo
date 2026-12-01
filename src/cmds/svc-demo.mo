# svc-demo —— svcctl 测试用服务进程
# 用法: svc-demo <name> [quick]
#   常驻模式：打印启动行后每秒一跳（写 stdout=日志）
#   quick   ：打印后立即退出（测 respawn）
import "io.mo";
import "str.mo";

var SD_TS: [16] byte = 0;
var SD_BUF: [512] byte = 0;

fn sd_ts() -> i64 {
    store64(&SD_TS, 1);
    store64(&SD_TS + 8, 0);
    return 0;
}

fn main() -> i64 {
    sd_ts();
    if argc() < 2 { eprint("usage: svc-demo <name> [quick]"); eprint_nl(); return 1; }
    strcpy(&SD_BUF, "svc-demo ");
    strcat(&SD_BUF, argv(1));
    strcat(&SD_BUF, " started");
    print(&SD_BUF);
    print_nl();
    if (argc() >= 3) && (streq(argv(2), "quick") == 1) { return 0; }
    while 1 {
        syscall(35, &SD_TS, 0, 0, 0, 0, 0);
        strcpy(&SD_BUF, "svc-demo ");
        strcat(&SD_BUF, argv(1));
        strcat(&SD_BUF, " tick");
        print(&SD_BUF);
        print_nl();
    }
    return 0;
}
