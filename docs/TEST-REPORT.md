# 测试记录：RP09 1.0.36 + Linux 6.6.47 xt_TPROXY

发布日期：2026-12-25（Asia/Shanghai）。本文记录的是**一台**小米 BE7200 Pro（型号代码 RP09，固件 1.0.36，内核 6.6.47）上的验证。没有做别的型号或固件测试。

## 环境

- 路由器：小米 BE7200 Pro，RP09，固件 1.0.36，aarch64，Linux 6.6.47。
- 用户态：iptables v1.6.2。
- 工具链：Arm GNU Toolchain 13.3.Rel1，aarch64-none-elf-gcc 13.3.1 20240614。
- 代理：Wiro-OpenClash（Wiro-Xiaomi-Router 的 OpenClash）与 ShellCrash。两者都未改程序本身；只在各自的库路径中提供这两个 xtables 扩展 / XTABLES_LIBDIR。
- 方法：SSH 只读检查 + 在内存中加载模块、临时添加测试规则。测试结束后删除规则并 rmmod；之后才写入 /data 并验证重启。

## 1. 首次尝试（错误 sizeof 的模块）→ HLOS Panic

先按主线 6.6.47 配置（只加六个 TPROXY 相关选项）编译了 6 个 .ko，并以最小的 raw-syscall TPROXY listener 测试 IPv4 TCP。

- 6 个模块 insmod 成功；/proc/modules 可见；xt_TPROXY、xt_socket 的引用计数与预期一致。
- 把两个 libxt_*.so 放到临时 XTABLES_LIBDIR 后，iptables 能找到 TPROXY target 和 socket match，规则能加入。
- 加入一条只匹配单个 LAN 客户端到 198.51.100.77:39451 的 mangle PREROUTING TPROXY 规则，并建立本地路由后，Mac 发起第一次 TCP connect，随后路由器掉线并重启。
- 重启后读数：uptime 归零；dmesg 有

  ```text
  ipq_debug: reset_reason : HLOS Panic[0x6]
  ```

  /sys/kernel/debug/reset_reason 返回 0x00000006。系统项 /proc/sys/kernel/panic=3、panic_on_oops=1、panic_print=0。
- 没有 pstore；没有 /proc/last_kmsg；crash 与 crash_syslog 两个 MTD 分区读出来全是 0xFF。所以**没有拿到调用栈**，无法指出具体崩在哪个函数。时间上它与第一次让流量进入 TPROXY 路径紧挨着，因此判断是 ABI 不匹配导致的本次内核 panic；不是 insmod 被拒绝（insmod 是成功的）。
- 该次测试没有做任何持久化；重启后规则、模块、/tmp 文件都消失，路由恢复正常运行。

## 2. 确定 sk_buff 的差异

- /sys/kernel/slab/skbuff_head_cache/object_size 显示 232。
- 反汇编设备 vmlinux：skb_init 中 kmem_cache_create_usercopy 的第 3 个参数是 0xe8（232）；skb_release_data 的汇编偏移显示 head=200、end=192；kfree_skb_reason 显示 users=220。
- 同版本主线配置在本地编出的 structcheck 显示 sizeof(sk_buff)=224，head=192、end=188、users=212；设备上的 tail/end/head/data/truesize/users/extensions 从 188 起整体比本地的对应成员多 4 字节（本地分别是 184…）。
- 排除线索：CONFIG_RANDSTRUCT_NONE=y、GCC_PLUGINS 未开、没有随机化；两份配置的 SKB 相关显式选项（NET_CLS_ACT、NET_XGRESS 等）一致；QCA 的两个 skbuff.h 补丁单独应用后 sizeof 仍是 224；其它抽查 nf_conn=248、nf_conntrack_expect=208 两边一致。
- 结论：在 include/linux/skbuff.h 的 mac_header 后补一个 4 字节字段 __vendor_skb_field（名字为占位，只知道偏移；不是小米真实字段名）。加上 QCA 的两个位域补丁后 structcheck 报告 sizeof=232、tail=188、end=192、head=200、data=208、truesize=216、users=220、extensions=224，与 vmlinux 对齐。

## 3. 修复后的功能测试（IPv4 TCP）

用修复头重新编出本包的 6 个 .ko，重新上传到路由器的 /tmp，按顺序 insmod。

- 测试 listener 是独立的手写 raw-syscall 静态程序（不发包到外面，仅绑定 0.0.0.0:39451 并设置 IP_TRANSPARENT）。它在路由器上监听，另一端运行在 LAN 客户端上。
- 测试目的地址 198.51.100.77:39451 属于 TEST-NET-2，不是实际外网目标。
- 规则：mangle 自定义链里的一个 TPROXY target（--on-port 39451 --tproxy-mark 0x1234/0x1234），在 PREROUTING 最前面跳入；另一个 ip rule（优先级低于 main 表）把带 mark 的路由送到 local 路由表。
- 第一次用时 ip rule 的优先级 42122 排在 main 表（32766）之后，结果仍走了 WAN 的默认路由，connect 超时。删除后改成优先级 4212（在 main 之前），同时把 local 路由表接好，ip route get 显示 local dev lo，随即成功。**教训：fwmark 的 ip rule 优先级必须比 main lookup 的规则更靠前。** 这不影响数据包：没有发生 panic，uptime/boot_id 连续。
- 成功结果：客户端 connect 立即完成，发送 hello-tproxy，收到 TPROXY_TEST_OK\n，listener 侧同步记录收到数据并回复。此过程 uptime 连续、boot_id 未变，无新 dmesg 异常。
- 测试完后：删掉 mangle 跳转与测试链、ip rule、测试路由，rmmod 六个模块；规则与模块列表恢复原状。保留了无关的 TIME_WAIT 短时记录。
- 此测试只证明 IPv4 TCP 的 TPROXY 路径通。没有用此 listener 做 UDP 或 IPv6 验证。

## 4. OpenClash TPROXY 测试

- 当时 OpenClash 原先是 TUN 模式。在保持模块已加载的前提下（模块已在 /tmp，XTABLES_LIBDIR 的网页/桌面设置不需改），将 openclash.config.en_mode 从 fake-ip-tun 改为 fake-ip，并让它按 TPROXY 方式启动后，OpenClash 自己建立了 mangle 的 openclash 链与 ip rule。
- 检查到了从 LAN UDP 到 198.18.0.0/16 的 TPROXY 到 7895 的规则与兜底 TPROXY；PREROUTING 的 openclash 跳转；ip rule fwmark 0x162 → lookup 354；table 354 的 local default dev lo。没有 utun，符合 fake-ip 非 TUN。
- 报文计数从 0 开始增长（看到 83 packets / 5439 bytes），xt_TPROXY 的引用计数 2。用户同时反馈联网成功、无报错。稳定期间 dmesg 无异常，boot_id/uptime 连续。
- 更早的日志里一些“UDP match Proxy”是 DNS 到 7874 的记录，不能单独证明 TPROXY；这里把有 TPROXY target 计数器增长作为证据。

## 5. ShellCrash TPROXY 测试

- 用户停掉 OpenClash 后启动 ShellCrash 的 TProxy 模式，ShellCrash 自己创建 shellcrash_mark 链（多条 TCP/UDP TPROXY --on-port 7893 --tproxy-mark 0x1ed4/0xffffffff）和 ip rule：32765 fwmark 0x1ed4 lookup 100 → table 100 local default dev lo。
- 实测：mangle 规则里单个客户端的 TCP 计数器从 800 pkts 涨到 1338 pkts（约 1048K），之后继续增长；xt_TPROXY 引用计数 10，六个模块仍在。
- 首次在 ShellCrash 下读规则时，不带 XTABLES_LIBDIR 的 iptables -S 会提示 Can't find library for target TPROXY，-L 会把 target 显示为 unknown data。给 ShellCrash 的 command.env 加 export XTABLES_LIBDIR 后能读出 --on-port 7893 等参数，这不影响运行中已建立的规则。
- 用户反馈上网正常。UDP 规则存在但当时计数器为 0（不能算 UDP 通过 TPROXY 的验证）。boot_id 未变，未 panic。

## 6. 持久化与重启验证

已安装到 /data/rp09_tproxy（本包的解包位置）。持久化的内容是：

- kmods/ 的 6 个 .ko、xtables/ 的两个扩展（另链接系统 /usr/lib/iptables 原有扩展到同目录，形成 XTABLES_LIBDIR 可用目录）。
- load_kmods.sh + /etc/config/firewall 的 UCI include（rp09_tproxy，type=script），放在 firewall 区段最前；此 include 只调用加载脚本，不创建或迁移过滤/NAT/TPROXY 规则。
- 给 ShellCrash 的 command.env 追加 export XTABLES_LIBDIR=/data/rp09_tproxy/xtables。
- 给 Wiro OpenClash 的 iptables-host16 目录拷贝 libxt_TPROXY.so / libxt_socket.so。
- 本次验证（2026-12-25 02:16 左右，Asia/Shanghai）：用户重启路由器后 boot_id 与之前不同；/data/rp09_tproxy/load.log 多了一行
  OK loaded all 6 (boot_id=..., date)
  且这行对应新的 boot_id。重启后 /proc/modules 中六个模块均出现（xt_TPROXY/xt_socket refs 0，nf_* 各 1）。在启动任何代理之前，ip rule 只有 0/32766/32767，没有 TPROXY 规则被错误保留。
- 用户随后启动 OpenClash 的 TPROXY 模式，联网正常；再停掉换 ShellCrash（上面第 5 节的 1338 pkts 是这次重启之后测的），仍然成功。
- 重新从 /data 的模块做了一次卸载→按序 insmod 检查：rmmod 全部成功后，再执行 load_kmods.sh 六个全部回来；第二次执行脚本不额外写 load.log（幂等）。
- 重启后 md5/sha256 校验、UCI 路径和 ShellCrash 的 environment 追加都仍在。

## 未验证 / 不要外推

- **UDP 的真实 TPROXY 数据路径**：规则能加、能显示，但本次所有 UDP TPROXY 计数器都观察为 0（代理服务可能处理了 DNS 等其它路径）；不能据此说 UDP TPROXY 已验证。
- **IPv6**：模块有 nf_socket_ipv6/nf_tproxy_ipv6 且加载无误，但没有做 IPv6 流量验证。
- **xt_socket**：模块加载正常（xt_socket refs 0），但未测试透明 socket（-m socket --transparent）功能。
- 没有长时间稳定性、压力、并发、吞吐/CPU 测试；只在一个客户端上看到了成功流量。
- 没有测试其它固件、其它型号或升级/降级后的设备。不要将本包用于别处。此包没有 MODVERSIONS CRC，无法阻止 ABI 不匹配的模块加载。
- panic 的具体函数/调用栈未取得；证实的是“错误 sizeof 版本 + TPROXY 流量触发 HLOS Panic，修正后同样操作不再发生”。

## 可复查的包内证据

- 每文件 SHA-256：包根 SHA256SUMS；可运行：cd rp09_tproxy && sha256sum -c SHA256SUMS。
- 构建来源与哈希：source/README.md。
- 配置和补丁：source/config.build、source/config.device、source/skbuff.h.patch、source/structcheck.c。
- 模块 ABI：六个 .ko 的 vermagic 为 6.6.47 SMP preempt mod_unload aarch64；license=GPL（可用 modinfo / strings 验证）。
