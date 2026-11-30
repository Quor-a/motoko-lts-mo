cd /root/motoko-lts
bash xbuild-aarch64.sh > /tmp/xb18.log 2>&1; echo XB_EXIT=$? >> /tmp/xb18.log
bash mkrootfs-aarch64.sh > /tmp/mk64.log 2>&1; echo MK_EXIT=$? >> /tmp/mk64.log
tail -2 /tmp/xb18.log /tmp/mk64.log
