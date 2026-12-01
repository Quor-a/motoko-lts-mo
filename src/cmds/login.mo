# login —— motoko 用户登录（/etc/passwd + /etc/shadow 认证）
# shadow 格式（motoko 简化）：user:salthex:hashhex
#   hashhex = sha256_hex( salt_raw_bytes || password )，salthex 为盐的 hex 表示
# passwd 格式：user:uid:gid:home:shell
# 实测限制：无 tty（termios）回显关闭——密码行显式提示且如实标注
import "io.mo";
import "str.mo";
import "fs.mo";
import "sha256.mo";

var LG_BUF: [1024] byte = 0;
var LG_BUF2: [1024] byte = 0;
var LG_LINE: [4096] byte = 0;
var LG_NAME: [64] byte = 0;
var LG_SALT: [64] byte = 0;      # 盐 hex 字符串
var LG_HASH: [128] byte = 0;     # shadow 里的期望 hash
var LG_PW: [128] byte = 0;
var LG_CALC: [128] byte = 0;     # 计算出的 hash
var LG_FD: i64 = 0;
var LG_N: i64 = 0;
var LG_I: i64 = 0;
var LG_J: i64 = 0;
var LG_K: i64 = 0;
var LG_C: i64 = 0;
var LG_P: i64 = 0;
var LG_UID: i64 = 0;
var LG_GID: i64 = 0;
var LG_SHELL: [128] byte = 0;
var LG_HOME: [128] byte = 0;
var LG_TRIES: i64 = 0;
var LG_HEX: [16] byte = 0;       # "0123456789abcdef"
var LG_URAND: [8] byte = 0;
var LG_CH: i64 = 0;
var LG_CH2: i64 = 0;
var LG_MATCH: i64 = 0;
var LG_CHAR: i64 = 0;
var LG_B: i64 = 0;
var LG_TOK: [4] i64 = 0;
var LG_N2: i64 = 0;

fn lg_read_line(fd: i64, buf: i64, maxn: i64) -> i64 {
    LG_N = 0;
    LG_C = 0;
    while LG_N < maxn - 1 {
        LG_C = syscall(0, fd, &LG_URAND, 1, 0, 0, 0);
        if LG_C <= 0 { break; }
        LG_CHAR = load8(&LG_URAND);       # 字符在缓冲里
        if LG_CHAR == 10 { break; }
        if LG_CHAR == 13 { break; }
        store8(buf + LG_N, LG_CHAR);
        LG_N = LG_N + 1;
    }
    store8(buf + LG_N, 0);
    return LG_N;
}

fn lg_hex1(v: i64, buf: i64) -> i64 {
    # v 为字节值，写两位 hex 到 buf
    LG_B = (v / 16) % 16;
    if LG_B < 10 { store8(buf, 48 + LG_B); } else { store8(buf, 87 + LG_B); }
    LG_B = v % 16;
    if LG_B < 10 { store8(buf + 1, 48 + LG_B); } else { store8(buf + 1, 87 + LG_B); }
    return 0;
}

# 从 shadow 行池里找 user 的 salt/hash（LG_LINE 为整行）
fn lg_parse_shadow(name: i64) -> i64 {
    # 行: user:salthex:hashhex
    strcpy(&LG_NAME, "");
    LG_J = 0;
    while 1 == 1 {
        LG_CH = load8(&LG_LINE + LG_J);
        if LG_CH == 58 { break; }
        if LG_CH == 0 { break; }
        store8(&LG_NAME + LG_J, LG_CH);
        LG_J = LG_J + 1;
    }
    store8(&LG_NAME + LG_J, 0);
    if streq(&LG_NAME, name) != 1 { return 0 - 1; }
    # salt
    LG_J = LG_J + 1;
    LG_K = 0;
    while 1 == 1 {
        LG_CH = load8(&LG_LINE + LG_J);
        if LG_CH == 58 { break; }
        if LG_CH == 0 { break; }
        store8(&LG_SALT + LG_K, LG_CH);
        LG_K = LG_K + 1;
        LG_J = LG_J + 1;
    }
    store8(&LG_SALT + LG_K, 0);
    # hash
    LG_J = LG_J + 1;
    LG_K = 0;
    while 1 == 1 {
        LG_CH = load8(&LG_LINE + LG_J);
        if LG_CH == 0 { break; }
        store8(&LG_HASH + LG_K, LG_CH);
        LG_K = LG_K + 1;
        LG_J = LG_J + 1;
    }
    store8(&LG_HASH + LG_K, 0);
    return 0;
}

fn lg_lookup_shadow(name: i64) -> i64 {
    LG_FD = syscall(2, "/etc/shadow", 0, 0, 0, 0, 0);
    if LG_FD < 0 { return 0 - 1; }
    LG_MATCH = 0 - 1;
    while 1 == 1 {
        LG_N = 0;
        # 逐字节读一行
        while 1 == 1 {
            LG_C = syscall(0, LG_FD, &LG_URAND, 1, 0, 0, 0);
            if LG_C <= 0 { break; }
            LG_CHAR = load8(&LG_URAND);
            if LG_CHAR == 10 { break; }
            if LG_N < 4090 { store8(&LG_LINE + LG_N, LG_CHAR); LG_N = LG_N + 1; }
        }
        store8(&LG_LINE + LG_N, 0);
        if (LG_N == 0) && (LG_C <= 0) { break; }
        if lg_parse_shadow(name) == 0 { LG_MATCH = 0; break; }
        if LG_C <= 0 { break; }
    }
    syscall(3, LG_FD, 0, 0, 0, 0, 0);
    return LG_MATCH;
}

# 从 /etc/passwd 拿 uid/gid/home/shell
fn lg_lookup_passwd(name: i64) -> i64 {
    LG_FD = syscall(2, "/etc/passwd", 0, 0, 0, 0, 0);
    if LG_FD < 0 { return 0 - 1; }
    LG_MATCH = 0 - 1;
    while 1 == 1 {
        LG_N = 0;
        while 1 == 1 {
            LG_C = syscall(0, LG_FD, &LG_URAND, 1, 0, 0, 0);
            if LG_C <= 0 { break; }
            LG_CHAR = load8(&LG_URAND);
            if LG_CHAR == 10 { break; }
            if LG_N < 4090 { store8(&LG_LINE + LG_N, LG_CHAR); LG_N = LG_N + 1; }
        }
        store8(&LG_LINE + LG_N, 0);
        if (LG_N == 0) && (LG_C <= 0) { break; }
        # user:uid:gid:home:shell
        LG_J = 0;
        while 1 == 1 {
            LG_CH = load8(&LG_LINE + LG_J);
            if LG_CH == 58 { break; }
            if LG_CH == 0 { break; }
            LG_J = LG_J + 1;
        }
        store8(&LG_NAME, 0);
        LG_K = 0;
        while LG_K < LG_J { store8(&LG_NAME + LG_K, load8(&LG_LINE + LG_K)); LG_K = LG_K + 1; }
        store8(&LG_NAME + LG_K, 0);
        if streq(&LG_NAME, name) == 1 {
            LG_J = LG_J + 1;
            LG_UID = 0;
            while load8(&LG_LINE + LG_J) != 58 { LG_UID = LG_UID * 10 + (load8(&LG_LINE + LG_J) - 48); LG_J = LG_J + 1; }
            LG_J = LG_J + 1;
            LG_GID = 0;
            while load8(&LG_LINE + LG_J) != 58 { LG_GID = LG_GID * 10 + (load8(&LG_LINE + LG_J) - 48); LG_J = LG_J + 1; }
            LG_J = LG_J + 1;
            LG_K = 0;
            while 1 == 1 { LG_CH2 = load8(&LG_LINE + LG_J); if LG_CH2 == 58 { break; } if LG_CH2 == 0 { break; } store8(&LG_HOME + LG_K, LG_CH2); LG_K = LG_K + 1; LG_J = LG_J + 1; }
            store8(&LG_HOME + LG_K, 0);
            if load8(&LG_LINE + LG_J) == 58 {
                LG_J = LG_J + 1;
                LG_K = 0;
                while load8(&LG_LINE + LG_J) != 0 { store8(&LG_SHELL + LG_K, load8(&LG_LINE + LG_J)); LG_K = LG_K + 1; LG_J = LG_J + 1; }
            }
            store8(&LG_SHELL + LG_K, 0);
            LG_MATCH = 0;
            break;
        }
        if LG_C <= 0 { break; }
    }
    syscall(3, LG_FD, 0, 0, 0, 0, 0);
    return LG_MATCH;
}

fn main() -> i64 {
    heap_init();
    strcpy(&LG_HEX, "0123456789abcdef");
    if argc() >= 2 && load8(argv(1)) == 45 {
        eprint("usage: login [user]  (motoko shadow auth: sha256(salt+pw))");
        eprint_nl();
        return 1;
    }
    LG_TRIES = 0;
    while LG_TRIES < 3 {
        print("motoko login: ");
        if argc() >= 2 { strcpy(&LG_BUF, argv(1)); LG_N = strlen(&LG_BUF); }
        else { LG_N = lg_read_line(0, &LG_BUF, 128); }
        print_nl();
        if LG_N == 0 { LG_TRIES = LG_TRIES + 1; continue; }
        if lg_lookup_passwd(&LG_BUF) != 0 { print("login: no such user\\n"); LG_TRIES = LG_TRIES + 1; continue; }
        if lg_lookup_shadow(&LG_BUF) != 0 { print("login: no shadow entry\\n"); LG_TRIES = LG_TRIES + 1; continue; }
        print("password: ");
        LG_N = lg_read_line(0, &LG_PW, 128);
        print_nl();
        # 盐：shadow 里的 salthex 转 8 字节原始盐
        LG_I = 0;
        while LG_I < 8 {
            LG_C = load8(&LG_SALT + LG_I * 2);
            LG_B = load8(&LG_SALT + LG_I * 2 + 1);
            if LG_C >= 97 { LG_C = LG_C - 87; } else { LG_C = LG_C - 48; }
            if LG_B >= 97 { LG_B = LG_B - 87; } else { LG_B = LG_B - 48; }
            store8(&LG_URAND + LG_I, LG_C * 16 + LG_B);
            LG_I = LG_I + 1;
        }
        # hash 输入 = 盐 8 字节 + 密码
        LG_I = 0;
        while LG_I < 8 { store8(&LG_BUF2 + LG_I, load8(&LG_URAND + LG_I)); LG_I = LG_I + 1; }
        LG_I = 0;
        while LG_I < LG_N { store8(&LG_BUF2 + 8 + LG_I, load8(&LG_PW + LG_I)); LG_I = LG_I + 1; }
        LG_N2 = 8 + LG_N;
        sha256_hex(&LG_BUF2, LG_N2, &LG_CALC);
        if streq(&LG_CALC, &LG_HASH) == 1 {
            print("login: welcome, ");
            print(&LG_BUF);
            print_nl();
            # setgid/setuid 到用户
            syscall(106, LG_GID, 0, 0, 0, 0, 0);
            syscall(105, LG_UID, 0, 0, 0, 0, 0);
            # chdir home
            syscall(80, &LG_HOME, 0, 0, 0, 0, 0);
            # exec shell
            if load8(&LG_SHELL) == 0 { strcpy(&LG_SHELL, "/bin/mosh"); }
            LG_TOK[0] = &LG_SHELL;
            store64(&LG_TOK + 8, 0);
            let sh: i64 = &LG_SHELL;
            let av: i64 = &LG_TOK;
            let env0: i64 = 0;
            syscall(59, sh, av, env0, 0, 0, 0);
            print("login: exec shell failed\\n");
            return 1;
        }
        print("login: incorrect password\\n");
        LG_TRIES = LG_TRIES + 1;
    }
    print("login: too many failures\\n");
    return 1;
}
