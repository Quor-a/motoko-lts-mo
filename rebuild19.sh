#!/bin/bash
# 双架构重建 + 冒烟
set -x
cd /root/motoko-lts
bash mkrootfs.sh 2>&1 | tail -3
echo "X86_TOOLS $(ls rootfs/usr/bin | wc -l)"
echo XB1_EXIT
bash xbuild-aarch64.sh > /tmp/xb19.log 2>&1
echo "XB_RC=$?"
bash mkrootfs-aarch64.sh > /tmp/mk64b.log 2>&1
echo "MK64_RC=$?"
echo "A64_TOOLS $(ls rootfs-aarch64/opt/motoko/bin | wc -l)"
echo XB_EXIT
