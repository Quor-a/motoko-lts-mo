# montp —— SNTP 时间同步客户端（墨语言原生，RFC 4330）
# 用法: montp [server]        缺省 pool.ntp.org 的 IP 由 /etc/ntpd.conf 或 120.25.115.20(阿里 NTP)
# 流程: UDP/123 发 48 字节 SNTP 请求 → 收响应取 transmit timestamp(@40) →
#       unix = ntp - 2208988800 → settimeofday(164) 设置系统时间
# 无 settimeofday 权限（非 root/容器）时如实打印偏移并 rc=2
import "io.mo";
import "str.mo";
import "fs.mo";

var NT_SA: [16] byte = 0;
var NT_PKT: [48] byte = 0;
var NT_TV: [16] byte = 0;
var NT_OUT: [128] byte = 0;
var NT_A: i64 = 0;
var NT_B: i64 = 0;
var NT_C: i64 = 0;
var NT_FD: i64 = 0;
var NT_RC: i64 = 0;
var NT_N: i64 = 0;
var NT_T: i64 = 0;
var NT_SEC: i64 = 0;
var NT_DIFF: i64 = 0;
var NT_HOST: [64] byte = 0;
var NT_P: i64 = 0;

# unix ts → "YYYY-MM-DD HH:MM:SS"
fn nt_num2(out: i64, v: i64) -> i64 {
    store8(out, 48 + (v / 10) % 10);
    store8(out + 1, 48 + v % 10);
    return 0;
}

fn nt_fmt(t: i64, out: i64) -> i64 {
    NT_A = t / 86400;
    NT_B = t - NT_A * 86400;
    NT_C = NT_B / 3600;
    NT_A = NT_A + 134774;
    NT_B = 1601;
    while NT_A >= 146097 { NT_A = NT_A - 146097; NT_B = NT_B + 400; }
    while NT_A >= 36524 { NT_A = NT_A - 36524; NT_B = NT_B + 100; }
    while NT_A >= 1461 { NT_A = NT_A - 1461; NT_B = NT_B + 4; }
    while NT_A >= 365 {
        NT_RC = 0;
        if NT_B % 4 == 0 {
            if NT_B % 100 != 0 { NT_RC = 1; } else {
                if NT_B % 400 == 0 { NT_RC = 1; }
            }
        }
        if NT_RC == 1 {
            if NT_A < 366 { break; }
        }
        NT_A = NT_A - 365;
        NT_B = NT_B + 1;
    }
    NT_RC = 0;
    if NT_B % 4 == 0 {
        if NT_B % 100 != 0 { NT_RC = 1; } else {
            if NT_B % 400 == 0 { NT_RC = 1; }
        }
    }
    NT_C = 0;
    NT_P = NT_A;
    NT_N = 28;
    if NT_RC == 1 { NT_N = 29; }
    while 1 {
        NT_RC = 31;
        if NT_C == 3 { NT_RC = 30; }
        if NT_C == 5 { NT_RC = 30; }
        if NT_C == 8 { NT_RC = 30; }
        if NT_C == 10 { NT_RC = 30; }
        if NT_C == 1 { NT_RC = NT_N; }
        if NT_P < NT_RC { break; }
        NT_P = NT_P - NT_RC;
        NT_C = NT_C + 1;
    }
    NT_A = NT_B;
    nt_num2(out, NT_A / 100);
    nt_num2(out + 2, NT_A % 100);
    store8(out + 4, 45);
    nt_num2(out + 5, NT_C + 1);
    store8(out + 7, 45);
    nt_num2(out + 8, NT_P + 1);
    store8(out + 10, 32);
    NT_B = t % 86400;
    NT_C = NT_B / 3600;
    NT_P = (NT_B - NT_C * 3600) / 60;
    NT_N = NT_B - NT_C * 3600 - NT_P * 60;
    nt_num2(out + 11, NT_C);
    store8(out + 13, 58);
    nt_num2(out + 14, NT_P);
    store8(out + 16, 58);
    nt_num2(out + 17, NT_N);
    store8(out + 19, 0);
    return 0;
}

fn main() -> i64 {
    heap_init();
    # 服务器：argv(1) 视作点分 IP（DNS 解析已有 httpget 的 DNS 栈，此处先支持 IP 直填，
    # 缺省阿里公共 NTP）
    strcpy(&NT_HOST, "120.25.115.20");
    if argc() >= 2 {
        strcpy(&NT_HOST, argv(1));
    }
    # 解析点分 IP → 大端 32 位
    NT_A = 0;
    NT_B = 0;
    NT_C = 0;
    NT_P = &NT_HOST;
    NT_N = 0;
    while NT_N < 64 {
        NT_RC = load8(NT_P + NT_N);
        if NT_RC == 0 { break; }
        if NT_RC == 46 {                          # '.'
            NT_A = NT_A * 256 + NT_B;
            NT_B = 0;
        } else {
            NT_B = NT_B * 10 + (NT_RC - 48);
        }
        NT_N = NT_N + 1;
    }
    NT_A = NT_A * 256 + NT_B;
    if NT_A == 0 {
        eprint("montp: bad server ip");
        eprint_nl();
        return 1;
    }
    NT_FD = syscall(41, 2, 2, 0, 0, 0, 0);        # AF_INET SOCK_DGRAM
    if NT_FD < 0 {
        eprint("montp: socket failed");
        eprint_nl();
        return 1;
    }
    # sockaddr: family=2, port=123 BE(0x007b), ip
    store8(&NT_SA, 2);
    store8(&NT_SA + 1, 0);
    store8(&NT_SA + 2, 0);
    store8(&NT_SA + 3, 123);
    store8(&NT_SA + 4, (NT_A / 16777216) % 256);
    store8(&NT_SA + 5, (NT_A / 65536) % 256);
    store8(&NT_SA + 6, (NT_A / 256) % 256);
    store8(&NT_SA + 7, NT_A % 256);
    NT_P = &NT_SA + 8;
    while NT_P < &NT_SA + 16 {
        store8(NT_P, 0);
        NT_P = NT_P + 1;
    }
    # SNTP 请求：LI=0 VN=4 Mode=3(client) → 首字节 0x23； Transmit Timestamp 全 0
    store8(&NT_PKT, 35);
    NT_P = 1;
    while NT_P < 48 {
        store8(&NT_PKT + NT_P, 0);
        NT_P = NT_P + 1;
    }
    NT_RC = syscall(44, NT_FD, &NT_PKT, 48, 0, &NT_SA, 16);   # sendto
    if NT_RC < 0 {
        eprint("montp: send failed");
        eprint_nl();
        return 1;
    }
    NT_N = syscall(45, NT_FD, &NT_PKT, 48, 0, &NT_SA, &NT_TV);  # recvfrom（复用 NT_TV 当长度）
    if NT_N < 48 {
        eprint("montp: short reply");
        eprint_nl();
        return 1;
    }
    syscall(3, NT_FD, 0, 0, 0, 0, 0);
    # transmit timestamp 秒 @40（大端）
    NT_T = 0;
    NT_P = 40;
    while NT_P < 44 {
        NT_T = NT_T * 256 + load8(&NT_PKT + NT_P);
        NT_P = NT_P + 1;
    }
    NT_SEC = NT_T - 2208988800;
    if NT_SEC < 1600000000 {
        eprint("montp: implausible server time");
        eprint_nl();
        return 1;
    }
    # 本机时间
    syscall(96, &NT_TV, 0, 0, 0, 0, 0);
    NT_DIFF = NT_SEC - load64(&NT_TV);
    # 尝试 settimeofday(164)
    store64(&NT_TV, NT_SEC);
    store64(&NT_TV + 8, 0);
    NT_RC = syscall(164, &NT_TV, 0, 0, 0, 0, 0);
    strcpy(&NT_OUT, "");
    nt_fmt(NT_SEC, &NT_OUT);
    if NT_RC == 0 {
        print("montp: time set to ");
        print(&NT_OUT);
        print(" (");
        print(&NT_HOST);
        print(")");
        print_nl();
        return 0;
    }
    eprint("montp: settimeofday failed (need root) offset=");
    eprint(&NT_OUT);
    eprint_nl();
    return 2;
}

