# motoko LTS net.mo —— 纯墨网络库（HTTP/1.1 GET + DNS A 解析，无 libc/TLS）
# 依赖：无（自包含）。被 httpget / mpkg import。
# 如实限制：仅 HTTP 明文（TLS 未实现）；响应仅支持 Content-Length；不跟随重定向。
# ---------------------------------------------------------------- brk 堆
var NET_HEAP: i64 = 0;
fn net_heapinit() -> i64 {
    let cur: i64 = syscall(12, 0, 0, 0, 0, 0, 0);
    syscall(12, cur + 67108864, 0, 0, 0, 0, 0);   # 64MB
    NET_HEAP = cur;
    return 0;
}
# 布局：@0 dns pkt 512 / @512 dns rsp 1024 / @1536 req 4096 / @8192 recv buf 32MB / @33554432 resolv buf / @33556480 srv 64
# ---------------------------------------------------------------- 基础
fn net_strlen(p: i64) -> i64 { let n: i64 = 0; while load8(p + n) != 0 { n = n + 1; } return n; }
fn net_scpy(d: i64, s: i64) -> i64 {
    let n: i64 = net_strlen(s);
    let i: i64 = 0;
    while i < n { store8(d + i, load8(s + i)); i = i + 1; }
    store8(d + n, 0);
    return 0;
}
fn net_scat(d: i64, s: i64) -> i64 { net_scpy(d + net_strlen(d), s); return 0; }
fn net_scpy_n(d: i64, s: i64, n: i64) -> i64 {
    let i: i64 = 0;
    while i < n { store8(d + i, load8(s + i)); i = i + 1; }
    store8(d + n, 0);
    return 0;
}
fn net_seql(s: i64, k: i64, n: i64) -> i64 {
    let i: i64 = 0;
    while i < n {
        if load8(s + i) != load8(k + i) { return 0; }
        i = i + 1;
    }
    return 1;
}
fn net_emit(s: i64) -> i64 { syscall(1, 1, s, net_strlen(s), 0, 0, 0); return 0; }
fn net_emiterr(s: i64) -> i64 { syscall(1, 2, s, net_strlen(s), 0, 0, 0); return 0; }
fn net_emitn(v: i64) -> i64 {
    if v < 0 { syscall(1, 2, "-", 1, 0, 0, 0); }
    let d: [24] byte;
    let i: i64 = 24;
    let n: i64 = v;
    if n < 0 { n = 0 - n; }
    if n == 0 { i = i - 1; store8(&d + i, 48); }
    while n > 0 { i = i - 1; store8(&d + i, 48 + n - (n / 10) * 10); n = n / 10; }
    syscall(1, 2, &d + i, 24 - i, 0, 0, 0);
    return 0;
}
# ---------------------------------------------------------------- sockaddr
var NET_SA: [16] byte;
fn net_mk_sa(ip_be: i64, port: i64) -> i64 {
    store8(&NET_SA, 2);
    store8(&NET_SA + 1, 0);
    store8(&NET_SA + 2, port / 256);
    store8(&NET_SA + 3, port - (port / 256) * 256);
    store8(&NET_SA + 4, ip_be / 16777216);
    store8(&NET_SA + 5, (ip_be / 65536) - (ip_be / 16777216) * 256);
    store8(&NET_SA + 6, (ip_be / 256) - (ip_be / 65536) * 256);
    store8(&NET_SA + 7, ip_be - (ip_be / 256) * 256);
    let q: i64 = 8;
    while q < 16 { store8(&NET_SA + q, 0); q = q + 1; }
    return 0;
}
fn net_ip_from_str(s: i64) -> i64 {
    let o: [4] i64;
    let num: i64 = 0;
    let cnt: i64 = 0;
    let i: i64 = 0;
    while i <= net_strlen(s) {
        let c: i64 = load8(s + i);
        if c == 46 || c == 0 {
            if num > 255 { return 0 - 1; }
            if cnt > 3 { return 0 - 1; }
            store64(&o + cnt * 8, num);
            cnt = cnt + 1;
            num = 0;
            if c == 0 { break; }
        } else {
            if c < 48 || c > 57 { return 0 - 1; }
            num = num * 10 + (c - 48);
        }
        i = i + 1;
    }
    if cnt != 4 { return 0 - 1; }
    return load64(&o) * 16777216 + load64(&o + 8) * 65536 + load64(&o + 16) * 256 + load64(&o + 24);
}
# ---------------------------------------------------------------- DNS（UDP, nameserver → /etc/resolv.conf）
fn net_read_resolv(out_ip: i64) -> i64 {
    let fd: i64 = syscall(2, "/etc/resolv.conf", 0, 0, 0, 0, 0);
    if fd < 0 { return 0 - 1; }
    let buf: i64 = NET_HEAP + 33554432;
    let n: i64 = syscall(0, fd, buf, 1024, 0, 0, 0);
    syscall(3, fd, 0, 0, 0, 0, 0);
    if n <= 0 { return 0 - 1; }
    store8(buf + n, 0);
    # 行首 "nameserver "（10 字符 + 空格 @10，IP 从 @11）
    let i: i64 = 0;
    while i + 11 < n {
        if load8(buf + i) == 110 {
            if i == 0 || load8(buf + i - 1) == 10 {
                if load8(buf + i + 1) == 97 {
                    if load8(buf + i + 2) == 109 {
                        if load8(buf + i + 9) == 114 {
                            if load8(buf + i + 10) == 32 {
                                let s2: i64 = i + 11;
                                let e: i64 = s2;
                                while e < n {
                                    let c: i64 = load8(buf + e);
                                    if c == 10 || c == 32 { break; }
                                    e = e + 1;
                                }
                                net_scpy_n(out_ip, buf + s2, e - s2);
                                return 0;
                            }
                        }
                    }
                }
            }
        }
        i = i + 1;
    }
    return 0 - 1;
}
# 返回首个 A 记录（u32 BE）；失败 -1
fn net_dns_resolve(name: i64, server_ip: i64) -> i64 {
    let pkt: i64 = NET_HEAP;
    let rsp: i64 = NET_HEAP + 512;
    store8(pkt, 18); store8(pkt + 1, 52);           # id 0x1234
    store8(pkt + 2, 1); store8(pkt + 3, 0);         # RD
    store8(pkt + 4, 0); store8(pkt + 5, 1);         # QDCOUNT=1
    let p: i64 = 12;
    let i: i64 = 0;
    let lab: i64 = 0;
    while i <= net_strlen(name) {
        let c: i64 = load8(name + i);
        if c == 46 || c == 0 {
            store8(pkt + p, lab);
            p = p + 1;
            let q: i64 = 0;
            while q < lab { store8(pkt + p + q, load8(name + i - lab + q)); q = q + 1; }
            p = p + lab;
            lab = 0;
            if c == 0 { break; }
        } else {
            lab = lab + 1;
        }
        i = i + 1;
    }
    store8(pkt + p, 0); p = p + 1;
    store8(pkt + p, 0); store8(pkt + p + 1, 1); p = p + 2;   # QTYPE=A
    store8(pkt + p, 0); store8(pkt + p + 1, 1); p = p + 2;   # QCLASS=IN
    let fd: i64 = syscall(41, 2, 2, 0, 0, 0, 0);   # UDP
    if fd < 0 { return 0 - 1; }
    net_mk_sa(server_ip, 53);
    if syscall(44, fd, pkt, p, 0, &NET_SA, 16) < 0 { syscall(3, fd, 0, 0, 0, 0, 0); return 0 - 1; }
    let rn: i64 = syscall(45, fd, rsp, 1024, 0, 0, 0);
    syscall(3, fd, 0, 0, 0, 0, 0);
    if rn < 12 { return 0 - 1; }
    let rc: i64 = load8(rsp + 3);
    if rc < 0 { rc = rc + 256; }
    let rcn: i64 = rc - (rc / 16) * 16;
    if rcn != 0 { return 0 - 1; }
    let an: i64 = load8(rsp + 6) * 256 + load8(rsp + 7);
    if an == 0 { return 0 - 1; }
    # 跳过 question
    let q: i64 = 12;
    while load8(rsp + q) != 0 {
        if load8(rsp + q) < 0 { q = q + 1; break; }   # 压缩指针（负字节 ≥0xC0）
        q = q + load8(rsp + q) + 1;
    }
    q = q + 5;
    let k: i64 = 0;
    while k < an {
        let nb: i64 = load8(rsp + q);
        if nb < 0 { nb = nb + 256; }
        if nb >= 64 { q = q + 2; }
        else {
            while load8(rsp + q) != 0 { q = q + load8(rsp + q) + 1; }
            q = q + 1;
        }
        let t1: i64 = load8(rsp + q);
        if t1 < 0 { t1 = t1 + 256; }
        let t2: i64 = load8(rsp + q + 1);
        if t2 < 0 { t2 = t2 + 256; }
        let typ: i64 = t1 * 256 + t2;
        let r1: i64 = load8(rsp + q + 8);
        if r1 < 0 { r1 = r1 + 256; }
        let r2: i64 = load8(rsp + q + 9);
        if r2 < 0 { r2 = r2 + 256; }
        let rdlen: i64 = r1 * 256 + r2;
        if typ == 1 && rdlen == 4 {
            let a1: i64 = load8(rsp + q + 10);
            if a1 < 0 { a1 = a1 + 256; }
            let a2: i64 = load8(rsp + q + 11);
            if a2 < 0 { a2 = a2 + 256; }
            let a3: i64 = load8(rsp + q + 12);
            if a3 < 0 { a3 = a3 + 256; }
            let a4: i64 = load8(rsp + q + 13);
            if a4 < 0 { a4 = a4 + 256; }
            return a1 * 16777216 + a2 * 65536 + a3 * 256 + a4;
        }
        q = q + 10 + rdlen;
        k = k + 1;
    }
    return 0 - 1;
}
# ---------------------------------------------------------------- HTTP GET
# 成功返回 body 字节数；NET_CODE 带出状态码
var NET_CODE: i64 = 0;
fn net_http_get(host: i64, port: i64, path: i64, hosthdr: i64, out: i64) -> i64 {
    let ip: i64 = net_ip_from_str(host);
    if ip < 0 {
        let srv: i64 = NET_HEAP + 33556480;
        if net_read_resolv(srv) != 0 { net_scpy(srv, "8.8.8.8"); }
        ip = net_dns_resolve(host, net_ip_from_str(srv));
        if ip < 0 { net_emiterr("net: dns resolve failed\n"); return 0 - 1; }
    }
    let fd: i64 = syscall(41, 2, 1, 0, 0, 0, 0);   # TCP
    if fd < 0 { net_emiterr("net: socket failed\n"); return 0 - 1; }
    net_mk_sa(ip, port);
    if syscall(42, fd, &NET_SA, 16, 0, 0, 0) < 0 {
        net_emiterr("net: connect failed\n");
        syscall(3, fd, 0, 0, 0, 0, 0);
        return 0 - 1;
    }
    let req: i64 = NET_HEAP + 1536;
    net_scpy(req, "GET ");
    net_scat(req, path);
    net_scat(req, " HTTP/1.1\r\nHost: ");
    net_scat(req, hosthdr);
    net_scat(req, "\r\nUser-Agent: mpkg/1.0 (motoko-lts)\r\nAccept: */*\r\nConnection: close\r\n\r\n");
    let rl: i64 = net_strlen(req);
    if syscall(44, fd, req, rl, 0, 0, 0) < 0 {
        net_emiterr("net: send failed\n");
        syscall(3, fd, 0, 0, 0, 0, 0);
        return 0 - 1;
    }
    let buf: i64 = NET_HEAP + 8192;
    let got: i64 = 0;
    while 1 == 1 {
        let k: i64 = syscall(45, fd, buf + got, 65536, 0, 0, 0);
        if k <= 0 { break; }
        got = got + k;
        if got > 33554432 - 131072 { break; }
    }
    syscall(3, fd, 0, 0, 0, 0, 0);
    if got == 0 { net_emiterr("net: empty response\n"); return 0 - 1; }
    # 头/体分割
    let hdr_end: i64 = 0 - 1;
    let i: i64 = 0;
    while i + 3 < got {
        if load8(buf + i) == 13 {
            if load8(buf + i + 1) == 10 {
                if load8(buf + i + 2) == 13 {
                    if load8(buf + i + 3) == 10 { hdr_end = i + 4; break; }
                }
            }
        }
        i = i + 1;
    }
    if hdr_end < 0 { net_emiterr("net: bad response header\n"); return 0 - 1; }
    # 状态码
    let code: i64 = 0;
    let p: i64 = 9;
    while p < 13 {
        let c: i64 = load8(buf + p);
        if c < 48 || c > 57 { break; }
        code = code * 10 + (c - 48);
        p = p + 1;
    }
    NET_CODE = code;
    # Content-Length
    let clen: i64 = 0 - 1;
    p = 0;
    while p < hdr_end {
        let c0: i64 = load8(buf + p);
        if c0 == 67 || c0 == 99 {
            if load8(buf + p + 1) == 111 {
                if net_seql(buf + p, "Content-Length: ", 16) == 1 {
                    clen = 0;
                    let q: i64 = p + 16;
                    while q < hdr_end {
                        let c: i64 = load8(buf + q);
                        if c < 48 || c > 57 { break; }
                        clen = clen * 10 + (c - 48);
                        q = q + 1;
                    }
                    break;
                }
            }
        }
        p = p + 1;
    }
    let body: i64 = got - hdr_end;
    if clen >= 0 {
        if body > clen { body = clen; }
    }
    if code != 200 {
        net_emiterr("net: HTTP ");
        net_emitn(code);
        net_emiterr(" (not 200)\n");
        return 0 - 1;
    }
    let ofd: i64 = syscall(2, out, 577, 420, 0, 0, 0);
    if ofd < 0 { net_emiterr("net: cannot write output\n"); return 0 - 1; }
    syscall(1, ofd, buf + hdr_end, body, 0, 0, 0);
    syscall(3, ofd, 0, 0, 0, 0, 0);
    return body;
}
# ---------------------------------------------------------------- URL 解析
var NET_HOST: [256] byte;
var NET_PATH: [512] byte;
var NET_HOSTHDR: [256] byte;
var NET_PORT: i64 = 80;
# 成功 0；失败 -1
fn net_parse_url(u: i64) -> i64 {
    if load8(u) != 104 { return 0 - 1; }
    if net_seql(u, "http://", 7) != 1 { return 0 - 1; }
    let rest: i64 = u + 7;
    let i: i64 = 0;
    let colon: i64 = 0 - 1;
    let slash: i64 = 0 - 1;
    while i < net_strlen(rest) {
        let c: i64 = load8(rest + i);
        if c == 58 && colon < 0 { colon = i; }
        if c == 47 && slash < 0 { slash = i; break; }
        i = i + 1;
    }
    if slash < 0 { return 0 - 1; }
    if colon < 0 || colon > slash {
        net_scpy_n(&NET_HOST, rest, slash);
        NET_PORT = 80;
    } else {
        net_scpy_n(&NET_HOST, rest, colon);
        NET_PORT = 0;
        let q: i64 = colon + 1;
        while q < slash {
            let c: i64 = load8(rest + q);
            if c < 48 || c > 57 { return 0 - 1; }
            NET_PORT = NET_PORT * 10 + (c - 48);
            q = q + 1;
        }
    }
    net_scpy(&NET_PATH, rest + slash);
    net_scpy(&NET_HOSTHDR, &NET_HOST);
    if NET_PORT != 80 {
        net_scat(&NET_HOSTHDR, ":");
        # 手写十进制端口
        let d: [8] byte;
        let n: i64 = NET_PORT;
        let k: i64 = 8;
        while n > 0 {
            k = k - 1;
            store8(&d + k, 48 + n - (n / 10) * 10);
            n = n / 10;
        }
        while k < 8 { store8(&NET_HOSTHDR + net_strlen(&NET_HOSTHDR), load8(&d + k)); k = k + 1; }
    }
    return 0;
}
# 一步到位：解析 URL + 下载到 out。成功返回 body 字节数。
fn net_fetch(u: i64, out: i64) -> i64 {
    if net_parse_url(u) < 0 {
        net_emiterr("net: bad URL (need http://host[:port]/path)\n");
        return 0 - 1;
    }
    return net_http_get(&NET_HOST, NET_PORT, &NET_PATH, &NET_HOSTHDR, out);
}
