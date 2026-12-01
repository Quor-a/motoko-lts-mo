# login —— motoko 登录（r13 瘦身：认证逻辑抽 lib/auth.mo 共享库）
import "io.mo";
import "str.mo";
import "auth.mo";

var LG_BUF: [1024] byte = 0;
var LG_PW: [128] byte = 0;
var LG_CALC: [128] byte = 0;
var LG_TRIES: i64 = 0;
var LG_N: i64 = 0;
var LG_C: i64 = 0;
var LG_CHAR: i64 = 0;
var LG_URAND: [8] byte = 0;
var LG_ARG: i64 = 0;

fn lg_read_line(fd: i64, buf: i64, maxn: i64) -> i64 {
    LG_N = 0;
    LG_C = 0;
    while LG_N < maxn - 1 {
        LG_C = syscall(0, fd, &LG_URAND, 1, 0, 0, 0);
        if LG_C <= 0 { break; }
        LG_CHAR = load8(&LG_URAND);
        if LG_CHAR == 10 { break; }
        if LG_CHAR == 13 { break; }
        store8(buf + LG_N, LG_CHAR);
        LG_N = LG_N + 1;
    }
    store8(buf + LG_N, 0);
    return LG_N;
}

fn main() -> i64 {
    heap_init();
    LG_TRIES = 0;
    while LG_TRIES < 3 {
        if argc() >= 2 {
            LG_ARG = argv(1);
            strcpy(&LG_BUF, LG_ARG);
        } else {
            print("motoko login: ");
            LG_N = lg_read_line(0, &LG_BUF, 128);
            print_nl();
        }
        if LG_N == 0 { LG_TRIES = LG_TRIES + 1; continue; }
        if au_passwd_lookup(&LG_BUF) != 0 { print("login: no such user\n"); LG_TRIES = LG_TRIES + 1; continue; }
        print("password: ");
        LG_N = lg_read_line(0, &LG_PW, 128);
        print_nl();
        if au_verify(&LG_BUF, &LG_PW) != 0 {
            print("login: incorrect password\n");
            LG_TRIES = LG_TRIES + 1;
            continue;
        }
        print("login: welcome, ");
        print(&LG_BUF);
        print_nl();
        syscall(106, AU_GID, 0, 0, 0, 0, 0);
        syscall(105, AU_UID, 0, 0, 0, 0, 0);
        syscall(80, &AU_HOME, 0, 0, 0, 0, 0);
        LG_ARG = &AU_SHELL;
        syscall(59, LG_ARG, 0, 0, 0, 0, 0);
        print("login: exec shell failed\n");
        return 1;
    }
    print("login: too many failures\n");
    return 1;
}
