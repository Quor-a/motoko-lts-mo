# motoko LTS coreutil: sha256sum / md5sum — 纯墨哈希（合并实现，mode 区分）
fn strlen(p: i64) -> i64 {
    let n: i64 = 0;
    while load8(p + n) != 0 { n = n + 1; }
    return n;
}
fn emit(s: i64) -> i64 { syscall(1, 1, s, strlen(s), 0, 0, 0); return 0; }
var EEB0: [2] byte = 0;
fn EER(s: i64) -> i64 { syscall(1, 2, s, strlen(s)); return 0; }
fn EEC(c: i64) -> i64 { EEB0[0] = c; syscall(1, 2, EEB0, 1); return 0; }
fn emitc(c: i64) -> i64 { let b: [2] byte; store8(&b, c); store8(&b + 1, 0); syscall(1, 1, &b, 1, 0, 0, 0); return 0; }
fn streq(a: i64, b: i64) -> i64 {
    let i: i64 = 0;
    while i < 100000 {
        let ca: i64 = load8(a + i);
        let cb: i64 = load8(b + i);
        if ca != cb { return 0; }
        if ca == 0 { return 1; }
        i = i + 1;
    }
    return 0;
}
fn rol(x: i64, n: i64) -> i64 {
    let m: i64 = 32;
    let nn: i64 = n;
    return ((x << nn) + (x >> (m - nn))) - (((x << nn) + (x >> (m - nn))) / 4294967296) * 4294967296;
}
fn w32(x: i64) -> i64 { return x - (x / 4294967296) * 4294967296; }
fn sha256(buf: i64, len: i64, out: i64) -> i64 {
    # out: 32 字节
    # —— 用硬编码数组更可靠：直接写 K 值
    let K: [64] i64;
    K[0]=1116352408; K[1]=1899447441; K[2]=3049323471; K[3]=3921009573; K[4]=961987163; K[5]=1508970993; K[6]=2453635748; K[7]=2870763221;
    K[8]=3624381080; K[9]=310598401; K[10]=607225278; K[11]=1426881987; K[12]=1925078388; K[13]=2162078206; K[14]=2614888103; K[15]=3248222580;
    K[16]=3835390401; K[17]=4022224774; K[18]=264347078; K[19]=604807628; K[20]=770255983; K[21]=1249150122; K[22]=1555081692; K[23]=1996064986;
    K[24]=2554220882; K[25]=2821834349; K[26]=2952996808; K[27]=3210313671; K[28]=3336571891; K[29]=3584528711; K[30]=113926993; K[31]=338241895;
    K[32]=666307205; K[33]=773529912; K[34]=1294757372; K[35]=1396182291; K[36]=1695183700; K[37]=1986661051; K[38]=2177026350; K[39]=2456956037;
    K[40]=2730485921; K[41]=2820302411; K[42]=3259730800; K[43]=3345764771; K[44]=3516065817; K[45]=3600352804; K[46]=4094571909; K[47]=275423344;
    K[48]=430227734; K[49]=506948616; K[50]=659060556; K[51]=883997877; K[52]=958139571; K[53]=1322822218; K[54]=1537002063; K[55]=1747873779;
    K[56]=1955562222; K[57]=2024104815; K[58]=2227730452; K[59]=2361852424; K[60]=2428436474; K[61]=2756734187; K[62]=3204031479; K[63]=3329325298;
    let hh: [8] i64;
    hh[0]=1779033703; hh[1]=3144134277; hh[2]=1013904242; hh[3]=2773480762;
    hh[4]=1359893119; hh[5]=2600822924; hh[6]=528734635; hh[7]=1541459225;
    # 填充
    let total: i64 = len;
    let padded: i64 = total + 1;
    while padded % 64 != 56 { padded = padded + 1; }
    padded = padded + 8;
    let mbuf: [1048704] byte;
    let i: i64 = 0;
    while i < total { store8(&mbuf + i, load8(buf + i)); i = i + 1; }
    store8(&mbuf + total, 128);
    let j: i64 = total + 1;
    while j < padded { store8(&mbuf + j, 0); j = j + 1; }
    # 长度大端 64 位
    let bl: i64 = total * 8;
    let q: i64 = 0;
    while q < 8 {
        store8(&mbuf + padded - 1 - q, (bl >> (q * 8)) - ((bl >> (q * 8)) / 256) * 256);
        q = q + 1;
    }
    # 逐 64 字节块
    let blk: i64 = 0;
    while blk < padded {
        let w: [64] i64;
        let t: i64 = 0;
        while t < 16 {
            w[t] = load8(&mbuf + blk + t * 4) * 16777216 + load8(&mbuf + blk + t * 4 + 1) * 65536 + load8(&mbuf + blk + t * 4 + 2) * 256 + load8(&mbuf + blk + t * 4 + 3);
            t = t + 1;
        }
        while t < 64 {
            let s0a: i64 = rol(w[t - 15], 25);   # ROTR7
            let s0b: i64 = rol(w[t - 15], 14);   # ROTR18
            let s0: i64 = s0a ^ s0b ^ (w[t - 15] >> 3);
            let s1a: i64 = rol(w[t - 2], 15);   # ROTR17
            let s1b: i64 = rol(w[t - 2], 13);   # ROTR19
            let s1: i64 = s1a ^ s1b ^ (w[t - 2] >> 10);
            w[t] = w32(w[t - 16] + s0 + w[t - 7] + s1);
            t = t + 1;
        }
        let a: i64 = hh[0];
        let b: i64 = hh[1];
        let c: i64 = hh[2];
        let d: i64 = hh[3];
        let e: i64 = hh[4];
        let f: i64 = hh[5];
        let g: i64 = hh[6];
        let h: i64 = hh[7];
        t = 0;
        while t < 64 {
            let S1a: i64 = rol(e, 26);   # ROTR6
            let S1b: i64 = rol(e, 21);   # ROTR11
            let S1c: i64 = rol(e, 7);    # ROTR25
            let S1: i64 = S1a ^ S1b ^ S1c;
            let ch: i64 = (e & f) ^ ((w32(0 - 1 - e)) & g);
            let t1: i64 = w32(w32(w32(w32(h + S1) + ch) + K[t]) + w[t]);
            let S0a: i64 = rol(a, 30);   # ROTR2
            let S0b: i64 = rol(a, 19);   # ROTR13
            let S0c: i64 = rol(a, 10);   # ROTR22
            let S0: i64 = S0a ^ S0b ^ S0c;
            let mj: i64 = (a & b) ^ (a & c) ^ (b & c);
            let t2: i64 = w32(S0 + mj);
            h = g; g = f; f = e; e = w32(d + t1);
            d = c; c = b; b = a; a = w32(t1 + t2);
            t = t + 1;
        }
        hh[0] = w32(hh[0] + a); hh[1] = w32(hh[1] + b); hh[2] = w32(hh[2] + c); hh[3] = w32(hh[3] + d);
        hh[4] = w32(hh[4] + e); hh[5] = w32(hh[5] + f); hh[6] = w32(hh[6] + g); hh[7] = w32(hh[7] + h);
        blk = blk + 64;
    }
    i = 0;
    while i < 8 {
        let v: i64 = hh[i];
        store8(out + i * 4 + 0, (v >> 24) - ((v >> 24) / 256) * 256);
        store8(out + i * 4 + 1, (v >> 16) - ((v >> 16) / 256) * 256);
        store8(out + i * 4 + 2, (v >> 8) - ((v >> 8) / 256) * 256);
        store8(out + i * 4 + 3, v - (v / 256) * 256);
        i = i + 1;
    }
    return 0;
}
# MD5
fn md5rol(x: i64, n: i64) -> i64 {
    let v: i64 = ((x << n) + (x >> (32 - n)));
    return v - (v / 4294967296) * 4294967296;
}
fn md5(buf: i64, len: i64, out: i64) -> i64 {
    # out: 16 字节（小端序列）
    let S: [64] i64;
    S[0]=7;S[1]=12;S[2]=17;S[3]=22;S[4]=7;S[5]=12;S[6]=17;S[7]=22;S[8]=7;S[9]=12;S[10]=17;S[11]=22;S[12]=7;S[13]=12;S[14]=17;S[15]=22;
    S[16]=5;S[17]=9;S[18]=14;S[19]=20;S[20]=5;S[21]=9;S[22]=14;S[23]=20;S[24]=5;S[25]=9;S[26]=14;S[27]=20;S[28]=5;S[29]=9;S[30]=14;S[31]=20;
    S[32]=4;S[33]=11;S[34]=16;S[35]=23;S[36]=4;S[37]=11;S[38]=16;S[39]=23;S[40]=4;S[41]=11;S[42]=16;S[43]=23;S[44]=4;S[45]=11;S[46]=16;S[47]=23;
    S[48]=6;S[49]=10;S[50]=15;S[51]=21;S[52]=6;S[53]=10;S[54]=15;S[55]=21;S[56]=6;S[57]=10;S[58]=15;S[59]=21;S[60]=6;S[61]=10;S[62]=15;S[63]=21;
    let K: [64] i64;
    K[0]=3614090360;K[1]=3905402710;K[2]=606105819;K[3]=3250441966;K[4]=4118548399;K[5]=1200080426;K[6]=2821735955;K[7]=4249261313;
    K[8]=1770035416;K[9]=2336552879;K[10]=4294925233;K[11]=2304563134;K[12]=1804603682;K[13]=4254626195;K[14]=2792965006;K[15]=1236535329;
    K[16]=4129170786;K[17]=3225465664;K[18]=643717713;K[19]=3921069994;K[20]=3593408605;K[21]=38016083;K[22]=3634488961;K[23]=3889429448;
    K[24]=568446438;K[25]=3275163606;K[26]=4107603335;K[27]=1163531501;K[28]=2850285829;K[29]=4243563512;K[30]=1735328473;K[31]=2368359562;
    K[32]=4294588738;K[33]=2272392833;K[34]=1839030562;K[35]=4259657740;K[36]=2763975236;K[37]=1272893353;K[38]=4139469664;K[39]=3200236656;
    K[40]=681279174;K[41]=3936430074;K[42]=3572445317;K[43]=76029189;K[44]=3654602809;K[45]=3873151461;K[46]=530742520;K[47]=3299628645;
    K[48]=4096336452;K[49]=1126891415;K[50]=2878612391;K[51]=4237533241;K[52]=1700485571;K[53]=2399980690;K[54]=4293915773;K[55]=2240044497;
    K[56]=1873313359;K[57]=4264355552;K[58]=2734768916;K[59]=1309151649;K[60]=4149444226;K[61]=3174756917;K[62]=718787259;K[63]=3951481745;
    let h0: i64 = 1732584193;    # 0x67452301
    let h1: i64 = 4023233417;    # 0xefcdab89 (as unsigned via two's complement below)
    let h2: i64 = 2562383102;    # 0x98badcfe
    let h3: i64 = 271733878;     # 0x10325476
    # 修正：0xefcdab89 = 4023233417 ✓ 0x98badcfe = 2562383102 ✓
    let padded: i64 = len + 1;
    while padded % 64 != 56 { padded = padded + 1; }
    padded = padded + 8;
    let mbuf: [1048704] byte;
    let i: i64 = 0;
    while i < len { store8(&mbuf + i, load8(buf + i)); i = i + 1; }
    store8(&mbuf + len, 128);
    let j: i64 = len + 1;
    while j < padded { store8(&mbuf + j, 0); j = j + 1; }
    let bl: i64 = len * 8;
    let q: i64 = 0;
    while q < 8 {
        # 长度在块尾 8 字节（小端）：mbuf + padded - 8 + q
        store8(&mbuf + padded - 8 + q, (bl >> (q * 8)) - ((bl >> (q * 8)) / 256) * 256);
        q = q + 1;
    }
    let blk: i64 = 0;
    while blk < padded {
        let M: [16] i64;
        let t: i64 = 0;
        while t < 16 {
            M[t] = load8(&mbuf + blk + t * 4) + load8(&mbuf + blk + t * 4 + 1) * 256 + load8(&mbuf + blk + t * 4 + 2) * 65536 + load8(&mbuf + blk + t * 4 + 3) * 16777216;
            t = t + 1;
        }
        let A: i64 = h0;
        let B: i64 = h1;
        let C: i64 = h2;
        let D: i64 = h3;
        t = 0;
        while t < 64 {
            let F: i64 = 0;
            let g: i64 = 0;
            if t < 16 { F = (B & C) | ((0 - 1 - B) & D); g = t; }
            else { if t < 32 { F = (D & B) | ((0 - 1 - D) & C); g = (5 * t + 1) - ((5 * t + 1) / 16) * 16; }
            else { if t < 48 { F = B ^ C ^ D; g = (3 * t + 5) - ((3 * t + 5) / 16) * 16; }
            else { F = (C ^ (B | (0 - 1 - D))) & 4294967295; g = (7 * t) - ((7 * t) / 16) * 16; } } }
            F = F + A + K[t] + M[g];
            F = F - (F / 4294967296) * 4294967296;
            A = D;
            D = C;
            C = B;
            let r: i64 = md5rol(F, S[t]);
            B = B + r;
            B = B - (B / 4294967296) * 4294967296;
            t = t + 1;
        }
        h0 = h0 + A; h1 = h1 + B; h2 = h2 + C; h3 = h3 + D;
        h0 = h0 - (h0 / 4294967296) * 4294967296;
        h1 = h1 - (h1 / 4294967296) * 4294967296;
        h2 = h2 - (h2 / 4294967296) * 4294967296;
        h3 = h3 - (h3 / 4294967296) * 4294967296;
        blk = blk + 64;
    }
    # 摘要十六进制 = 每个字的小端字节序（MD5 规范）
    i = 0;
    while i < 4 {
        let v: i64 = h0;
        if i == 1 { v = h1; }
        if i == 2 { v = h2; }
        if i == 3 { v = h3; }
        store8(out + i * 4 + 0, v - (v / 256) * 256);
        store8(out + i * 4 + 1, (v >> 8) - ((v >> 8) / 256) * 256);
        store8(out + i * 4 + 2, (v >> 16) - ((v >> 16) / 256) * 256);
        store8(out + i * 4 + 3, (v >> 24) - ((v >> 24) / 256) * 256);
        i = i + 1;
    }
    return 0;
}
fn printhex(buf: i64, n: i64) -> i64 {
    let digits: i64 = "0123456789abcdef";
    let i: i64 = 0;
    while i < n {
        let b: i64 = load8(buf + i);
        emitc(load8(digits + (b / 16)));
        emitc(load8(digits + (b - (b / 16) * 16)));
        i = i + 1;
    }
    return 0;
}
fn dbg(v: i64) -> i64 {
    let digits: i64 = "0123456789abcdef";
    let sh: i64 = 28;
    while sh >= 0 {
        let d: i64 = (v >> sh) - ((v >> sh) / 16) * 16;
        if d < 0 { d = d + 16; }
        emitc(load8(digits + d));
        sh = sh - 4;
    }
    emitc(32);
    return 0;
}
fn main() -> i64 {
    # argv(0) 程序名判断 sha256sum 还是 md5sum
    let selfname: i64 = argv(0);
    let md5mode: i64 = 0;
    let sn: i64 = strlen(selfname);
    let p: i64 = sn - 6;
    while p > 0 {
        if load8(selfname + p - 1) == 47 { break; }
        p = p - 1;
    }
    if load8(selfname + p) == 109 { md5mode = 1; }   # 'm'd5sum
    if argc() < 2 { EER("usage: <hash>sum FILE\n"); return 1; }
    let fd: i64 = syscall(2, argv(1), 0, 0, 0, 0, 0);
    if fd < 0 { EER("cannot open\n"); return 1; }
    let buf: [1048576] byte;
    let total: i64 = 0;
    while 1 == 1 {
        let k: i64 = syscall(0, fd, &buf + total, 65536, 0, 0, 0);
        if k <= 0 { break; }
        total = total + k;
    }
    syscall(3, fd, 0, 0, 0, 0, 0);
    let out: [32] byte;
    if md5mode == 1 {
        md5(&buf, total, &out);
        printhex(&out, 16);
    } else {
        sha256(&buf, total, &out);
        printhex(&out, 32);
    }
    emit("  ");
    emit(argv(1));
    emitc(10);
    return 0;
}
