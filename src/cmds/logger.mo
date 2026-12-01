# logger —— syslog UDP 客户端（RFC3164 over 127.0.0.1:514）
# 用法: logger [-p PRI] "消息"
#   PRI 缺省 13（user.info）；<PRI> 前缀由本命令拼装
import "io.mo";
import "str.mo";

var LG_BUF: [2048] byte = 0;
var LG_A: i64 = 0;
var LG_B: i64 = 0;
var LG_C: i64 = 0;
var LG_D: i64 = 0;
var LG_NB: [16] byte = 0;
var LG_SA: [16] byte = 0;
var LG_FD: i64 = 0;
var LG_RC: i64 = 0;
var LG_PRI: i64 = 13;

fn main() -> i64 {
    heap_init();
    if argc() < 2 {
        eprint("usage: logger [-p PRI] message");
        eprint_nl();
        return 1;
    }
    LG_A = 1;
    if streq(argv(1), "-p") == 1 {
        if argc() < 3 {
            eprint("logger: -p needs PRI");
            eprint_nl();
            return 1;
        }
        LG_PRI = parse_base(argv(2), 10);
        LG_A = 3;
        if argc() < 4 {
            eprint("usage: logger [-p PRI] message");
            eprint_nl();
            return 1;
        }
    }
    LG_FD = syscall(41, 2, 2, 0, 0, 0, 0);
    if LG_FD < 0 {
        eprint("logger: socket failed");
        eprint_nl();
        return 1;
    }
    store8(&LG_SA, 2);
    store8(&LG_SA + 1, 0);
    store8(&LG_SA + 2, 2);            # 514 = 0x0202 BE
    store8(&LG_SA + 3, 2);
    store8(&LG_SA + 4, 127);
    store8(&LG_SA + 5, 0);
    store8(&LG_SA + 6, 0);
    store8(&LG_SA + 7, 1);
    store8(&LG_SA + 8, 0);
    store8(&LG_SA + 9, 0);
    store8(&LG_SA + 10, 0);
    store8(&LG_SA + 11, 0);
    store8(&LG_SA + 12, 0);
    store8(&LG_SA + 13, 0);
    store8(&LG_SA + 14, 0);
    store8(&LG_SA + 15, 0);
    strcpy(&LG_BUF, "<");
    lg_num(LG_PRI);
    strcat(&LG_BUF, &LG_NB);
    strcat(&LG_BUF, ">");
    strcat(&LG_BUF, argv(LG_A));
    LG_RC = syscall(44, LG_FD, &LG_BUF, strlen(&LG_BUF), 0, &LG_SA, 16);  # sendto
    if LG_RC < 0 {
        eprint("logger: send failed");
        eprint_nl();
        return 1;
    }
    syscall(3, LG_FD, 0, 0, 0, 0, 0);
    return 0;
}

fn lg_num(v: i64) -> i64 {
    strcpy(&LG_NB, "");
    LG_B = 0;
    if v == 0 { store8(&LG_NB, 48); store8(&LG_NB + 1, 0); return 0; }
    LG_C = 0;
    LG_D = 0;
    LG_C = v;
    while LG_C > 0 {
        LG_D = LG_D + 1;
        LG_C = LG_C / 10;
    }
    LG_B = LG_D;              # 位数
    LG_C = LG_D;
    LG_D = v;
    while LG_C > 0 {
        LG_C = LG_C - 1;
        store8(&LG_NB + LG_C, 48 + LG_D % 10);
        LG_D = LG_D / 10;
    }
    store8(&LG_NB + LG_B, 0);
    return 0;
}

