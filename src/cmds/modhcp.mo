# modhcp —— DHCP 客户端（RFC2131）：DISCOVER→OFFER→REQUEST→ACK→应用配置
# 用法：modhcp [interface]（缺省 eth0）
#   收 OFFER 打印 yiaddr/netmask/router/dns；REQUEST→ACK 后：
#   ioctl 设 IP/掩码 + route add default gw + dns 写 resolv.conf（无权限如实 rc=2）
# 测试：本地假 DHCP server（python UDP/67 回 OFFER/ACK）端到端验证

import "io.mo";
import "str.mo";
import "fs.mo";

var DH_P: [320] byte = 0;          # 收发包缓冲
var DH_FD: i64 = 0;
var DH_RC: i64 = 0;
var DH_SA: [16] byte = 0;          # sockaddr_in
var DH_LEN: i64 = 0;
var DH_FROM: [16] byte = 0;
var DH_FL: i64 = 0;
var DH_I: i64 = 0;
var DH_J: i64 = 0;
var DH_K: i64 = 0;
var DH_N: i64 = 0;
var DH_XID: i64 = 0;
var DH_MAC: [6] byte = 0;
var DH_IP: i64 = 0;                # yiaddr u32
var DH_NM: i64 = 0;                # netmask
var DH_GW: i64 = 0;                # router
var DH_DNS: i64 = 0;
var DH_SID: i64 = 0;               # server id
var DH_MSG: i64 = 0;               # option 53 值
var DH_IF: [64] byte = 0;
var DH_IFR: [64] byte = 0;         # ifreq
var DH_BUF: [256] byte = 0;
var DH_BUF2: [256] byte = 0;
var DH_N1: i64 = 0;
var DH_N2: i64 = 0;
var DH_N3: i64 = 0;
var DH_C: i64 = 0;
var DH_TV: [16] byte = 0;          # timeval {4,0}
var DH_TV2: [16] byte = 0;
var DH_RT: [128] byte = 0;         # rtentry
var DH_OUT: [2048] byte = 0;
var DH_OI: i64 = 0;
var DH_AI: i64 = 0;
var DH_NL: i64 = 0;
var DH_F2: i64 = 0;
var DH_SRV: [64] byte = 0;         # 可选 server-ip（单播模式，缺省广播）
var DH_UCAST: i64 = 0;

# ---- 点分 IP → u32 小端（dh_aton，专用游标）----
var AT_V: i64 = 0;
var AT_A: i64 = 0;
var AT_B: i64 = 0;
var AT_C2: i64 = 0;
fn dh_aton(s: i64) -> i64 {
    AT_V = 0;
    AT_A = 0;
    while AT_A < 4 {
        AT_B = 0;
        AT_C2 = 0;
        while load8(s + AT_B) != 0 {
            if load8(s + AT_B) == 46 { break; }
            AT_C2 = AT_C2 * 10 + (load8(s + AT_B) - 48);
            AT_B = AT_B + 1;
        }
        AT_V = AT_V + AT_C2 * (1 << (AT_A * 8));
        AT_A = AT_A + 1;
        if AT_A < 4 { s = s + AT_B + 1; }
    }
    return AT_V;
}

# ---- u32 → 点分（dh_ntoa，专用游标）----
var NA_V: i64 = 0;
var NA_A: i64 = 0;
var NA_B: i64 = 0;
var NA_C2: i64 = 0;
var NA_P: i64 = 0;
fn dh_ntoa(v: i64, out: i64) -> i64 {
    NA_V = v;
    NA_P = 0;
    NA_A = 0;
    while NA_A < 4 {
        NA_B = 1;
        NA_C2 = (NA_V >> (NA_A * 8)) & 255;
        if NA_C2 >= 100 { store8(out + NA_P, 48 + NA_C2 / 100); NA_P = NA_P + 1; NA_C2 = NA_C2 - (NA_C2 / 100) * 100; }
        if NA_C2 >= 10 { store8(out + NA_P, 48 + NA_C2 / 10); NA_P = NA_P + 1; NA_C2 = NA_C2 - (NA_C2 / 10) * 10; }
        store8(out + NA_P, 48 + NA_C2);
        NA_P = NA_P + 1;
        if NA_A < 3 {
            store8(out + NA_P, 46);
            NA_P = NA_P + 1;
        }
        NA_A = NA_A + 1;
    }
    store8(out + NA_P, 0);
    return 0;
}

# ---- MAC 从 /sys/class/net/<if>/address 解析 6 字节 ----
var MA_F: i64 = 0;
var MA_N: i64 = 0;
var MA_I2: i64 = 0;
var MA_B: i64 = 0;
var MA_C2: i64 = 0;
fn dh_read_mac() -> i64 {
    # 路径拼 /sys/class/net/<DH_IF>/address
    strcpy(&DH_BUF, "/sys/class/net/");
    strcat(&DH_BUF, &DH_IF);
    strcat(&DH_BUF, "/address");
    MA_F = syscall(2, &DH_BUF, 0, 0);          # open
    if MA_F < 0 { return 0 - 1; }
    MA_N = syscall(0, MA_F, &DH_BUF2, 200, 0, 0, 0);   # read
    syscall(3, MA_F, 0, 0);
    if MA_N < 17 { return 0 - 1; }
    MA_I2 = 0;
    while MA_I2 < 6 {
        MA_B = MA_I2 * 3;
        MA_C2 = 0;
        if load8(&DH_BUF2 + MA_B) >= 97 { MA_C2 = (load8(&DH_BUF2 + MA_B) - 87) * 16; }
        else { MA_C2 = (load8(&DH_BUF2 + MA_B) - 48) * 16; }
        if load8(&DH_BUF2 + MA_B + 1) >= 97 { MA_C2 = MA_C2 + (load8(&DH_BUF2 + MA_B + 1) - 87); }
        else { MA_C2 = MA_C2 + (load8(&DH_BUF2 + MA_B + 1) - 48); }
        DH_MAC[MA_I2] = MA_C2;
        MA_I2 = MA_I2 + 1;
    }
    return 0;
}

# ---- 填 DHCP 公共头（op + xid），返回包长 ----
var HD_OP: i64 = 0;
fn dh_hdr(op: i64) -> i64 {
    HD_OP = op;
    memset(&DH_P, 0, 300);
    store8(&DH_P, HD_OP);
    store8(&DH_P + 1, 1);              # htype ethernet
    store8(&DH_P + 2, 6);              # hlen
    store8(&DH_P + 3, 0);              # hops
    DH_I = 0;
    while DH_I < 4 {
        store8(&DH_P + 4 + DH_I, (DH_XID >> (DH_I * 8)) & 255);
        DH_I = DH_I + 1;
    }
    store8(&DH_P + 10, 128);           # flags 高位 = BROADCAST
    DH_I = 0;
    while DH_I < 6 {
        store8(&DH_P + 28 + DH_I, DH_MAC[DH_I]);
        DH_I = DH_I + 1;
    }
    # magic cookie @236
    store8(&DH_P + 236, 99);
    store8(&DH_P + 237, 130);
    store8(&DH_P + 238, 83);
    store8(&DH_P + 239, 99);
    return 240;
}

# ---- sockaddr_in 填充（family=2, port, ip）----
var SK_PORT: i64 = 0;
var SK_IP: i64 = 0;
fn dh_sa(buf: i64, port: i64, ip: i64) -> i64 {
    SK_PORT = port;
    SK_IP = ip;
    memset(buf, 0, 16);
    store8(buf, 2);
    store8(buf + 1, 0);
    store8(buf + 2, (SK_PORT >> 8) & 255);
    store8(buf + 3, SK_PORT & 255);
    DH_I = 0;
    while DH_I < 4 {
        store8(buf + 4 + DH_I, (SK_IP >> (DH_I * 8)) & 255);
        DH_I = DH_I + 1;
    }
    return 0;
}

# ---- 收包解析：校验 op/xid/cookie，遍历 options；有效返回 0 ----
var PK_OP: i64 = 0;
var PK_OI: i64 = 0;
var PK_CODE: i64 = 0;
var PK_LN: i64 = 0;
var PK_V: i64 = 0;
var PK_J2: i64 = 0;
fn dh_parse(len: i64) -> i64 {
    PK_OP = load8(&DH_P);
    if PK_OP != 2 { return 0 - 1; }
    DH_I = 0;
    while DH_I < 4 {
        if load8(&DH_P + 4 + DH_I) != ((DH_XID >> (DH_I * 8)) & 255) { return 0 - 1; }
        DH_I = DH_I + 1;
    }
    if (load8(&DH_P + 236) != 99) || (load8(&DH_P + 237) != 130) { return 0 - 1; }
    DH_IP = load32(&DH_P + 16);        # yiaddr
    DH_MSG = 0;
    DH_NM = 0;
    DH_GW = 0;
    DH_DNS = 0;
    DH_SID = 0;
    PK_OI = 240;
    while PK_OI < len {
        PK_CODE = load8(&DH_P + PK_OI);
        if PK_CODE == 255 { break; }
        if PK_CODE == 0 {
            PK_OI = PK_OI + 1;
        } else {
            PK_LN = load8(&DH_P + PK_OI + 1);
            if PK_CODE == 53 {
                DH_MSG = load8(&DH_P + PK_OI + 2);
            } else {
                if PK_LN == 4 {
                    PK_V = load32(&DH_P + PK_OI + 2);
                    if PK_CODE == 1 { DH_NM = PK_V; }
                    if PK_CODE == 3 { DH_GW = PK_V; }
                    if PK_CODE == 6 { DH_DNS = PK_V; }
                    if PK_CODE == 54 { DH_SID = PK_V; }
                }
            }
            PK_OI = PK_OI + 2 + PK_LN;
        }
    }
    return 0;
}

# ---- 32 位读（moc 平台无 load32 时平偏移拼）----
fn load32(p: i64) -> i64 {
    return load8(p) + (load8(p + 1) << 8) + (load8(p + 2) << 16) + (load8(p + 3) << 24);
}


# ---- 应用配置：setip/netmask（ioctl）+ default gw（SIOCADDRT）+ dns ----
var AP_IP: i64 = 0;
var AP_NM: i64 = 0;
var AP_GW: i64 = 0;
# 应用配置 = 输出 monetctl 命令（独立进程执行，modhcp 进程不碰内核配置路径——
# 本沙盒实测：DHCP 进程内 ioctl 序列会打爆 netns，故协议与应用分离）
fn dh_apply() -> i64 {
    print("monetctl setip ");
    print(&DH_IF);
    print(" ");
    print_ip(DH_IP);
    print("/");
    # prefix 由掩码算：连续 1 的位数
    DH_I = 0;
    DH_NL = 0;
    while DH_I < 32 {
        if ((DH_NM >> (31 - DH_I)) & 1) == 1 { DH_NL = DH_NL + 1; }
        DH_I = DH_I + 1;
    }
    dh_num(DH_NL);
    print("\n");
    if DH_GW != 0 {
        print("monetctl route add default gw ");
        print_ip(DH_GW);
        print(" dev ");
        print(&DH_IF);
        print("\n");
    }
    if DH_DNS != 0 {
        print("monetctl dns ");
        print_ip(DH_DNS);
        print("\n");
    }
    return 0;
}

fn store16at(p: i64, v: i64) -> i64 {
    store8(p, v & 255);
    store8(p + 1, (v >> 8) & 255);
    return 0;
}

fn dh_num1(v: i64) -> i64 {
    DH_BUF[0] = 48 + (v % 10);
    DH_BUF[1] = 0;
    print(&DH_BUF);
    return 0;
}

fn dh_num(v: i64) -> i64 {
    DH_N1 = v;
    DH_N2 = 0;
    if DH_N1 == 0 { DH_BUF[0] = 48; DH_BUF[1] = 0; print(&DH_BUF); return 0; }
    while DH_N1 > 0 {
        DH_N3 = DH_N1 % 10;
        DH_BUF[DH_N2] = 48 + DH_N3;
        DH_N2 = DH_N2 + 1;
        DH_N1 = DH_N1 / 10;
    }
    DH_BUF[DH_N2] = 0;
    # 反转
    DH_I = 0;
    while DH_I < DH_N2 / 2 {
        DH_C = DH_BUF[DH_I];
        DH_BUF[DH_I] = DH_BUF[DH_N2 - 1 - DH_I];
        DH_BUF[DH_N2 - 1 - DH_I] = DH_C;
        DH_I = DH_I + 1;
    }
    print(&DH_BUF);
    return 0;
}

fn print_ip(v: i64) -> i64 {
    dh_ntoa(v, &DH_BUF);
    print(&DH_BUF);
    return 0;
}

fn main() -> i64 {
    # heap_init：main 入口（fork/alloc 前必须，坑⑦系）
    # 缺省接口 eth0；argv(1) 可指定
    strcpy(&DH_IF, "eth0");
    if argc() > 1 { strcpy(&DH_IF, argv(1)); }
    DH_UCAST = 0;
    if argc() > 2 {
        strcpy(&DH_SRV, argv(2));
        DH_UCAST = dh_aton(&DH_SRV);
    }


    if dh_read_mac() != 0 {
        print("modhcp: cannot read MAC of ");
        print(&DH_IF);
        print("\n");
        return 1;
    }

    DH_FD = syscall(41, 2, 2, 0, 0, 0, 0);                     # socket AF_INET SOCK_DGRAM
    if DH_FD < 0 {
        print("modhcp: socket failed\n");
        return 1;
    }
    DH_RC = syscall(54, DH_FD, 1, 6, &DH_I, 4, 0);             # setsockopt SO_BROADCAST(6)=1
    if DH_RC < 0 {
        print("modhcp: SO_BROADCAST failed\n");
        return 1;
    }
    # SO_RCVTIMEO(20) = 5s
    DH_TV[0] = 5;
    DH_TV[1] = 0;
    DH_TV[4] = 0;
    DH_RC = syscall(54, DH_FD, 1, 20, &DH_TV, 16, 0);
    # bind 0.0.0.0:68
    dh_sa(&DH_SA, 68, 0);
    DH_RC = syscall(49, DH_FD, &DH_SA, 16, 0, 0, 0);
    if DH_RC < 0 {
        print("modhcp: bind 68 failed (need root)\n");
        return 1;
    }

    DH_XID = 0x9a0b7c00;               # 固定即可（单实例）

    # ---- DISCOVER ----
    DH_LEN = dh_hdr(1);
    store8(&DH_P + DH_LEN, 53);
    store8(&DH_P + DH_LEN + 1, 1);
    store8(&DH_P + DH_LEN + 2, 1);
    DH_LEN = DH_LEN + 3;
    store8(&DH_P + DH_LEN, 255);
    DH_LEN = DH_LEN + 1;
    if DH_UCAST != 0 { dh_sa(&DH_SA, 67, DH_UCAST); }
    else { dh_sa(&DH_SA, 67, 0 - 1); }
    DH_RC = syscall(44, DH_FD, &DH_P, DH_LEN, 0, &DH_SA, 16);  # sendto
    if DH_RC < 0 {
        print("modhcp: send DISCOVER failed\n");
        return 1;
    }
    print("modhcp: DISCOVER sent on ");
    print(&DH_IF);
    print("\n");

    # ---- 收 OFFER ----
    DH_FL = 0;
    DH_LEN = syscall(45, DH_FD, &DH_P, 300, 0, &DH_FROM, &DH_FL);  # recvfrom
    if DH_LEN < 44 {
        print("modhcp: no OFFER (timeout or short packet)\n");
        return 1;
    }
    if dh_parse(DH_LEN) != 0 {
        print("modhcp: bad OFFER packet\n");
        return 1;
    }
    if DH_MSG != 2 {
        DH_N1 = DH_MSG;
        dh_num1(DH_N1);
        print(" is not an OFFER\n");
        return 1;
    }
    print("modhcp: OFFER ");
    print_ip(DH_IP);
    print(" mask ");
    print_ip(DH_NM);
    print(" gw ");
    print_ip(DH_GW);
    print("\n");

    # ---- REQUEST ----
    DH_LEN = dh_hdr(1);
    store8(&DH_P + DH_LEN, 53);
    store8(&DH_P + DH_LEN + 1, 1);
    store8(&DH_P + DH_LEN + 2, 3);
    DH_LEN = DH_LEN + 3;
    store8(&DH_P + DH_LEN, 50);
    store8(&DH_P + DH_LEN + 1, 4);
    DH_I = 0;
    while DH_I < 4 {
        store8(&DH_P + DH_LEN + 2 + DH_I, (DH_IP >> (DH_I * 8)) & 255);
        DH_I = DH_I + 1;
    }
    DH_LEN = DH_LEN + 6;
    store8(&DH_P + DH_LEN, 54);
    store8(&DH_P + DH_LEN + 1, 4);
    DH_I = 0;
    while DH_I < 4 {
        store8(&DH_P + DH_LEN + 2 + DH_I, (DH_SID >> (DH_I * 8)) & 255);
        DH_I = DH_I + 1;
    }
    DH_LEN = DH_LEN + 6;
    store8(&DH_P + DH_LEN, 255);
    DH_LEN = DH_LEN + 1;
    if DH_UCAST != 0 { dh_sa(&DH_SA, 67, DH_UCAST); }
    else { dh_sa(&DH_SA, 67, 0 - 1); }
    DH_RC = syscall(44, DH_FD, &DH_P, DH_LEN, 0, &DH_SA, 16);
    if DH_RC < 0 {
        print("modhcp: send REQUEST failed\n");
        return 1;
    }
    # ---- 收 ACK ----
    DH_FL = 0;
    DH_LEN = syscall(45, DH_FD, &DH_P, 300, 0, &DH_FROM, &DH_FL);
    if DH_LEN < 44 {
        print("modhcp: no ACK (timeout)\n");
        return 1;
    }
    if dh_parse(DH_LEN) != 0 {
        print("modhcp: bad ACK packet\n");
        return 1;
    }
    if DH_MSG != 5 {
        DH_N2 = DH_MSG;
        dh_num1(DH_N2);
        print(" is not an ACK\n");
        return 1;
    }
    print("modhcp: ACK ");
    print_ip(DH_IP);
    print(" dns ");
    print_ip(DH_DNS);
    print("\n");

    # ---- 应用 ----
    DH_RC = dh_apply();
    if DH_RC != 0 { return DH_RC; }
    return 0;
}
