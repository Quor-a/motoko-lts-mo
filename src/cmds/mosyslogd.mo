# mosyslogd —— motoko LTS 日志守护（墨语言原生，RFC3164 over UDP 514）
#
# 监听 UDP 514（0.0.0.0），接收 <PRI>MESSAGE 报文：
#   /var/log/messages  全量（含 UTC 时间戳、来源 IP、PRI）
#   /var/log/errors    PRI<=4（ emerg/alert/crit/err ）单独归档
#
# 配套 logger 命令发送报文；服务日志（svcctl 重定向）直接落盘 /var/log/svc/。
# 已知限制（如实标注）：无 unix domain socket /dev/log、无按 facility 分文件、
# 无轮转（rotation），这三项留待后续板块扩展。
import "io.mo";
import "str.mo";
import "fs.mo";

var MS_BUF: [2048] byte = 0;
var MS_MSG: [2048] byte = 0;
var MS_LINE: [4096] byte = 0;
var MS_SA: [16] byte = 0;         # bind sockaddr_in
var MS_RS: [16] byte = 0;         # recvfrom 源地址
var MS_RL: [8] byte = 0;          # 源地址长度
var MS_TV: [16] byte = 0;
var MS_OUT: [512] byte = 0;
var MS_IP: [24] byte = 0;
var MS_A: i64 = 0;
var MS_B: i64 = 0;
var MS_C: i64 = 0;
var MS_P: i64 = 0;
var MS_RC: i64 = 0;
var MS_FD: i64 = 0;
var MS_PRI: i64 = 0;
var MS_N: i64 = 0;
var MS_SEC: i64 = 0;

# sockaddr_in: family=2(2B), port BE(2B), ip(4B), pad(8B)
fn ms_set_sa(sa: i64, port: i64, ip_be: i64) -> i64 {
    store8(sa, 2);
    store8(sa + 1, 0);
    store8(sa + 2, port / 256);
    store8(sa + 3, port % 256);
    store8(sa + 4, (ip_be / 16777216) % 256);
    store8(sa + 5, (ip_be / 65536) % 256);
    store8(sa + 6, (ip_be / 256) % 256);
    store8(sa + 7, ip_be % 256);
    store8(sa + 8, 0);
    store8(sa + 9, 0);
    store8(sa + 10, 0);
    store8(sa + 11, 0);
    store8(sa + 12, 0);
    store8(sa + 13, 0);
    store8(sa + 14, 0);
    store8(sa + 15, 0);
    return 0;
}

# unix ts → "YYYY-MM-DD HH:MM:SS"（UTC，儒略日历法，与 date 同源）
fn ms_fmt_ts(t: i64, out: i64) -> i64 {
    MS_A = t / 86400;
    MS_B = t - MS_A * 86400;
    MS_C = MS_B / 3600;
    MS_P = (MS_B - MS_C * 3600) / 60;
    MS_N = MS_B - MS_C * 3600 - MS_P * 60;
    MS_A = MS_A + 134774;         # 1601 锚
    MS_B = 1601;
    while MS_A >= 146097 { MS_A = MS_A - 146097; MS_B = MS_B + 400; }
    while MS_A >= 36524 { MS_A = MS_A - 36524; MS_B = MS_B + 100; }
    while MS_A >= 1461 { MS_A = MS_A - 1461; MS_B = MS_B + 4; }
    while MS_A >= 365 {
        MS_RC = 0;
        if MS_B % 4 == 0 {
            if MS_B % 100 != 0 { MS_RC = 1; } else {
                if MS_B % 400 == 0 { MS_RC = 1; }
            }
        }
        if MS_RC == 1 {
            if MS_A < 366 { break; }
        }
        MS_A = MS_A - 365;
        MS_B = MS_B + 1;
    }
    MS_RC = 0;
    if MS_B % 4 == 0 {
        if MS_B % 100 != 0 { MS_RC = 1; } else {
            if MS_B % 400 == 0 { MS_RC = 1; }
        }
    }
    MS_C = 0;                     # 月（0 起）
    MS_P = MS_A;                  # 年内天
    MS_N = 28;
    if MS_RC == 1 { MS_N = 29; }
    while 1 {
        MS_RC = 31;
        if MS_C == 3 { MS_RC = 30; }
        if MS_C == 5 { MS_RC = 30; }
        if MS_C == 8 { MS_RC = 30; }
        if MS_C == 10 { MS_RC = 30; }
        if MS_C == 1 { MS_RC = MS_N; }
        if MS_P < MS_RC { break; }
        MS_P = MS_P - MS_RC;
        MS_C = MS_C + 1;
    }
    # out = "YYYY-MM-DD HH:MM:SS"（19 字节）
    MS_A = MS_B;                  # 年
    ms_num2(out, MS_A / 100);
    ms_num2(out + 2, MS_A % 100);
    store8(out + 4, 45);
    ms_num2(out + 5, MS_C + 1);
    store8(out + 7, 45);
    ms_num2(out + 8, MS_P + 1);
    store8(out + 10, 32);
    ms_num2(out + 11, MS_C);      # 占位，下面覆盖为时
    return ms_fmt_hms(out, t);
}

# 用不了嵌套调用，时:分:秒独立写
fn ms_fmt_hms(out: i64, t: i64) -> i64 {
    MS_B = t % 86400;
    MS_C = MS_B / 3600;
    MS_P = (MS_B - MS_C * 3600) / 60;
    MS_N = MS_B - MS_C * 3600 - MS_P * 60;
    ms_num2(out + 11, MS_C);
    store8(out + 13, 58);
    ms_num2(out + 14, MS_P);
    store8(out + 16, 58);
    ms_num2(out + 17, MS_N);
    store8(out + 19, 0);
    return 0;
}

fn ms_num2(out: i64, v: i64) -> i64 {
    store8(out, 48 + (v / 10) % 10);
    store8(out + 1, 48 + v % 10);
    return 0;
}

# 来源 IP（网络序 4 字节）→ "a.b.c.d"
fn ms_ip_str(sa: i64) -> i64 {
    strcpy(&MS_IP, "");
    ms_u8(store8(&MS_A, 0));      # 占位防嵌套
    return 0;
}

fn ms_u8(v: i64) -> i64 {
    MS_A = v;
    return 0;
}

fn ms_append_ip(sa: i64, out: i64) -> i64 {
    MS_A = load8(sa + 4);
    ms_num_out(out, MS_A);
    strcat(out, ".");
    MS_A = load8(sa + 5);
    strcat(out, ms_itoa3(MS_A));
    strcat(out, ".");
    MS_A = load8(sa + 6);
    strcat(out, ms_itoa3(MS_A));
    strcat(out, ".");
    MS_A = load8(sa + 7);
    strcat(out, ms_itoa3(MS_A));
    return 0;
}

var MS_IB: [8] byte = 0;
fn ms_itoa3(v: i64) -> i64 {
    strcpy(&MS_IB, "");
    MS_B = 0;
    if v == 0 { store8(&MS_IB, 48); store8(&MS_IB + 1, 0); return &MS_IB; }
    while v > 0 {
        MS_C = strlen(&MS_IB);
        ms_shift(v % 10);
        v = v / 10;
    }
    return &MS_IB;
}

# 前插数字（个位起）
fn ms_shift(d: i64) -> i64 {
    MS_C = strlen(&MS_IB);
    strcpy(&MS_OUT, &MS_IB);      # 借 OUT 缓冲
    store8(&MS_IB, 48 + d);
    strcpy(&MS_IB + 1, &MS_OUT);
    return 0;
}

fn ms_num_out(out: i64, v: i64) -> i64 {
    ms_itoa3(v);
    strcat(out, &MS_IB);
    return 0;
}

fn main() -> i64 {
    heap_init();
    syscall(83, "/var/log", 493, 0, 0, 0, 0);
    # UDP socket
    MS_FD = syscall(41, 2, 2, 0, 0, 0, 0);            # AF_INET, SOCK_DGRAM
    if MS_FD < 0 {
        eprint("mosyslogd: socket failed");
        eprint_nl();
        return 1;
    }
    ms_set_sa(&MS_SA, 514, 0);                        # 0.0.0.0:514
    MS_RC = syscall(49, MS_FD, &MS_SA, 16, 0, 0, 0);  # bind
    if MS_RC < 0 {
        eprint("mosyslogd: bind 514 failed");
        eprint_nl();
        return 1;
    }
    eprint("mosyslogd: listening udp/514 -> /var/log/messages");
    eprint_nl();
    store64(&MS_RL, 16);
    while 1 {
        MS_N = syscall(45, MS_FD, &MS_MSG, 2000, 0, &MS_RS, &MS_RL);  # recvfrom
        if MS_N <= 0 {
            syscall(35, &MS_TV, 0, 0, 0, 0, 0);       # nanosleep 0?→忙等兜底
            continue;
        }
        store8(&MS_MSG + MS_N, 0);
        # 解析 <PRI>
        MS_PRI = 13;
        strcpy(&MS_BUF, &MS_MSG);
        if load8(&MS_BUF) == 60 {
            MS_A = 1;
            MS_PRI = 0;
            while (load8(&MS_BUF + MS_A) != 62) && (MS_A < 8) {
                MS_PRI = MS_PRI * 10 + (load8(&MS_BUF + MS_A) - 48);
                MS_A = MS_A + 1;
            }
            if load8(&MS_BUF + MS_A) == 62 {
                strcpy(&MS_BUF, &MS_BUF + MS_A + 1);
            }
        }
        # 时间戳
        syscall(96, &MS_TV, 0, 0, 0, 0, 0);
        MS_SEC = load64(&MS_TV);
        ms_fmt_ts(MS_SEC, &MS_OUT);

        # 行：时间 host-IP PRI msg\n
        strcpy(&MS_LINE, &MS_OUT);
        strcat(&MS_LINE, " ");
        ms_append_ip(&MS_RS, &MS_LINE);
        strcat(&MS_LINE, " <");
        ms_itoa3(MS_PRI);
        strcat(&MS_LINE, &MS_IB);
        strcat(&MS_LINE, "> ");
        strcat(&MS_LINE, &MS_BUF);
        strcat(&MS_LINE, "\n");
        # 追加 messages
        MS_RC = syscall(2, "/var/log/messages", 1089, 438, 0, 0, 0);
        if MS_RC >= 0 {
            syscall(1, MS_RC, &MS_LINE, strlen(&MS_LINE), 0, 0, 0);
            syscall(3, MS_RC, 0, 0, 0, 0, 0);
        }
        # err 级（PRI<=4）另归档
        if MS_PRI <= 4 {
            MS_RC = syscall(2, "/var/log/errors", 1089, 438, 0, 0, 0);
            if MS_RC >= 0 {
                syscall(1, MS_RC, &MS_LINE, strlen(&MS_LINE), 0, 0, 0);
                syscall(3, MS_RC, 0, 0, 0, 0, 0);
            }
        }
    }
    return 0;
}
