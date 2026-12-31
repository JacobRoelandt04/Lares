// SPDX-License-Identifier: GPL-2.0-only (the kernel takes only GPL-compatible programs; the rest of ltopd is Apache-2.0)
//
// ltop's part inside the kernel (loaded by src/bpf.rs):
//   scan, nodes    one look at every process, run by ltopd itself with one system call when a list is due; nothing runs between them
//   *_send, *_recv the bytes each process hands to / takes from TCP and UDP sockets, attached only while the network columns are shown
#include <linux/types.h>
#include <linux/ptrace.h>
#include <linux/bpf.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_tracing.h>
#include <bpf/bpf_core_read.h>
#include <bpf/bpf_endian.h>

// ---- the network ----------------------------------------------------------------------------------------------------------------------
// Keyed by the process (tgid). kretprobes on the socket layer's send and receive (their return value is the byte count), so the
// attribution is the calling process's (an io_uring worker's tgid is its owner's). QUIC is UDP and counts; raw and packet sockets do not.
struct counts {
    __u64 rx;
    __u64 tx;
};

struct {
    __uint(type, BPF_MAP_TYPE_LRU_HASH);
    __uint(max_entries, 16384);
    __type(key, __u32);
    __type(value, struct counts);
} bytes SEC(".maps");

static __always_inline void add(long ret, int tx)
{
    // tcp_*/udp_*msg return signed 32-bit `int` (zero-extended in rax on x86_64), so -EAGAIN would otherwise read as +4 GiB.
    int n = (int)ret;
    if (n <= 0)
        return;
    __u32 tgid = bpf_get_current_pid_tgid() >> 32;
    struct counts *c = bpf_map_lookup_elem(&bytes, &tgid);
    if (!c) {
        struct counts z = {};
        bpf_map_update_elem(&bytes, &tgid, &z, BPF_NOEXIST);
        c = bpf_map_lookup_elem(&bytes, &tgid);
        if (!c)
            return;
    }
    if (tx)
        __sync_fetch_and_add(&c->tx, (__u64)n);
    else
        __sync_fetch_and_add(&c->rx, (__u64)n);
}

SEC("kretprobe/tcp_sendmsg") int BPF_KRETPROBE(tcp_send, long ret) { add(ret, 1); return 0; }
SEC("kretprobe/tcp_recvmsg") int BPF_KRETPROBE(tcp_recv, long ret) { add(ret, 0); return 0; }
SEC("kretprobe/udp_sendmsg") int BPF_KRETPROBE(udp_send, long ret) { add(ret, 1); return 0; }
SEC("kretprobe/udp_recvmsg") int BPF_KRETPROBE(udp_recv, long ret) { add(ret, 0); return 0; }
SEC("kretprobe/udpv6_sendmsg") int BPF_KRETPROBE(udp6_send, long ret) { add(ret, 1); return 0; }
SEC("kretprobe/udpv6_recvmsg") int BPF_KRETPROBE(udp6_recv, long ret) { add(ret, 0); return 0; }

// ---- the processes --------------------------------------------------------------------------------------------------------------------
// The members this reads of the kernel's own types: the loader finds where the running kernel keeps each (CO-RE), and refuses the program
// where one is not there.
#pragma clang attribute push(__attribute__((preserve_access_index)), apply_to = record)
struct sched_entity {
    __u64 sum_exec_runtime;
};
struct task_io_accounting {
    __u64 read_bytes;
    __u64 write_bytes;
};
struct percpu_counter {
    __s64 count;
};
struct mm_struct {
    struct percpu_counter rss_stat[4];
};
struct signal_struct {
    int nr_threads;
    unsigned long long sum_sched_runtime;
    struct task_io_accounting ioac;
};
struct inode {
    __u32 i_rdev;
};
struct file {
    struct inode *f_inode;
};
struct fdtable {
    unsigned int max_fds;
    struct file **fd;
    unsigned long *open_fds;
};
struct files_struct {
    struct fdtable *fdt;
};
typedef struct {
    __u32 val;
} kuid_t;
struct cred {
    kuid_t uid;
};
struct task_struct {
    unsigned int __state;
    unsigned int flags;
    int static_prio;
    struct sched_entity se;
    struct mm_struct *mm;
    int exit_state;
    int pid;
    int tgid;
    struct task_struct *real_parent;
    __u64 start_boottime;
    const struct cred *real_cred;
    char comm[16];
    struct files_struct *files;
    struct signal_struct *signal;
    struct task_io_accounting ioac;
};

struct in6_addr {
    union {
        __u8 u6_addr8[16];
        __u32 u6_addr32[4];
    } in6_u;
};
struct sock_common {
    __u32 skc_daddr;
    __u16 skc_dport;
    __u16 skc_num;
    unsigned short skc_family;
    struct in6_addr skc_v6_daddr;
};
struct net_device {
    unsigned int flags;
    int ifindex;
};
struct dst_entry {
    struct net_device *dev;
};
struct sock {
    struct sock_common __sk_common;
    int sk_rx_dst_ifindex;
    struct dst_entry *sk_dst_cache;
};
struct sk_buff {
    struct net_device *dev;
    struct sock *sk;
    unsigned int len;
    int skb_iif;
    __u16 protocol;
    __u16 transport_header;
    __u16 network_header;
    __u16 mac_header;
    unsigned char *head;
};
#pragma clang attribute pop

// ---- traffic exclusion (for aerial; attached only while rules can match; ltop's own counts are untouched) -----------------------------
#define EXCL_MAX_RULES 64
#define EXCL_F_HAS_PID  1u
#define EXCL_F_HAS_DEST 2u
#define EXCL_F_DEST_LAN 4u
#define EXCL_F_DEST_V6  8u
#define EXCL_F_HAS_PORT 16u

struct excl_cfg {
    __u64 any_pid_mask;
    __u64 pid_only_mask;
    __u32 rule_count;
    __u32 lo_ifindex;
};

struct excl_rule {
    __u32 flags;
    __u16 port_lo;
    __u16 port_hi;
    __u32 ip4;
    __u32 ip4_mask;
    __u32 ip6[4];
    __u32 ip6_mask[4];
};

struct {
    __uint(type, BPF_MAP_TYPE_ARRAY);
    __uint(max_entries, 1);
    __type(key, __u32);
    __type(value, struct excl_cfg);
} excl_cfg SEC(".maps");

struct {
    __uint(type, BPF_MAP_TYPE_ARRAY);
    __uint(max_entries, EXCL_MAX_RULES);
    __type(key, __u32);
    __type(value, struct excl_rule);
} excl_rules SEC(".maps");

struct {
    __uint(type, BPF_MAP_TYPE_HASH);
    __uint(max_entries, 4096);
    __type(key, __u32);
    __type(value, __u64);
} excl_pids SEC(".maps");

struct {
    __uint(type, BPF_MAP_TYPE_LRU_HASH);
    __uint(max_entries, 32768);
    __type(key, __u64);
    __type(value, __u32);
} sock_pid SEC(".maps");

struct {
    __uint(type, BPF_MAP_TYPE_LRU_HASH);
    __uint(max_entries, 256);
    __type(key, __u32);
    __type(value, struct counts);
} excl_bytes SEC(".maps");

static __always_inline void record_sock(struct sock *sk)
{
    if (!sk)
        return;
    __u32 tgid = bpf_get_current_pid_tgid() >> 32;
    if (!tgid)
        return;
    __u64 key = (__u64)sk;
    __u32 *cur = bpf_map_lookup_elem(&sock_pid, &key);
    if (!cur || *cur != tgid)
        bpf_map_update_elem(&sock_pid, &key, &tgid, BPF_ANY);
}

static __always_inline void excl_add(__u32 ifindex, __u64 n, int tx)
{
    if (!ifindex || !n)
        return;
    struct counts *c = bpf_map_lookup_elem(&excl_bytes, &ifindex);
    if (!c) {
        struct counts z = {};
        bpf_map_update_elem(&excl_bytes, &ifindex, &z, BPF_NOEXIST);
        c = bpf_map_lookup_elem(&excl_bytes, &ifindex);
        if (!c)
            return;
    }
    if (tx)
        __sync_fetch_and_add(&c->tx, n);
    else
        __sync_fetch_and_add(&c->rx, n);
}

static __always_inline int is_lan4(__u32 ip_be)
{
    __u32 h = bpf_ntohl(ip_be);
    return ((h & 0xff000000u) == 0x0a000000u) ||   // 10.0.0.0/8
           ((h & 0xfff00000u) == 0xac100000u) ||   // 172.16.0.0/12
           ((h & 0xffff0000u) == 0xc0a80000u) ||   // 192.168.0.0/16
           ((h & 0xffff0000u) == 0xa9fe0000u) ||   // 169.254.0.0/16
           ((h & 0xf0000000u) == 0xe0000000u);     // 224.0.0.0/4 multicast
}

static __always_inline int is_lan6(const __u32 w[4])
{
    __u32 h0 = bpf_ntohl(w[0]);
    return ((h0 & 0xfe000000u) == 0xfc000000u) ||   // fc00::/7 ULA
           ((h0 & 0xffc00000u) == 0xfe800000u) ||   // fe80::/10 link-local
           ((h0 & 0xff000000u) == 0xff000000u);     // ff00::/8 multicast
}

struct excl_pkt {
    __u32 is_v6;
    __u32 ip4;
    __u32 ip6[4];
    __u16 lport;
    __u16 rport;
};

static __noinline int excl_match(__u64 cand, __u32 n, struct excl_pkt *p)
{
    if (n > EXCL_MAX_RULES)
        n = EXCL_MAX_RULES;
    int lan = p->is_v6 ? is_lan6(p->ip6) : is_lan4(p->ip4);
    for (__u32 i = 0; i < EXCL_MAX_RULES; i++) {
        if (i >= n)
            break;
        if (!(cand & (1ULL << i)))
            continue;
        __u32 k = i;
        struct excl_rule *r = bpf_map_lookup_elem(&excl_rules, &k);
        if (!r)
            continue;
        if (r->flags & EXCL_F_HAS_DEST) {
            if (r->flags & EXCL_F_DEST_LAN) {
                if (!lan)
                    continue;
            } else if (r->flags & EXCL_F_DEST_V6) {
                if (!p->is_v6)
                    continue;
                if ((p->ip6[0] & r->ip6_mask[0]) != r->ip6[0] ||
                    (p->ip6[1] & r->ip6_mask[1]) != r->ip6[1] ||
                    (p->ip6[2] & r->ip6_mask[2]) != r->ip6[2] ||
                    (p->ip6[3] & r->ip6_mask[3]) != r->ip6[3])
                    continue;
            } else {
                if (p->is_v6 || (p->ip4 & r->ip4_mask) != r->ip4)
                    continue;
            }
        }
        if (r->flags & EXCL_F_HAS_PORT) {
            int ok_l = p->lport >= r->port_lo && p->lport <= r->port_hi;
            int ok_r = p->rport >= r->port_lo && p->rport <= r->port_hi;
            if (!ok_l && !ok_r)
                continue;
        }
        return 1;
    }
    return 0;
}

SEC("kprobe/tcp_sendmsg")
int BPF_KPROBE(excl_tcp_send, struct sock *sk) { record_sock(sk); return 0; }
SEC("kprobe/udp_sendmsg")
int BPF_KPROBE(excl_udp_send, struct sock *sk) { record_sock(sk); return 0; }
SEC("kprobe/udpv6_sendmsg")
int BPF_KPROBE(excl_udp6_send, struct sock *sk) { record_sock(sk); return 0; }

SEC("kprobe/__dev_queue_xmit")
int BPF_KPROBE(excl_tx, struct sk_buff *skb)
{
    if (!skb)
        return 0;
    __u32 z = 0;
    struct excl_cfg *cfg = bpf_map_lookup_elem(&excl_cfg, &z);
    if (!cfg || cfg->rule_count == 0)
        return 0;
    struct sock *sk = BPF_CORE_READ(skb, sk);
    __u64 cand = cfg->any_pid_mask;
    if (sk) {
        __u64 skey = (__u64)sk;
        __u32 *tgid = bpf_map_lookup_elem(&sock_pid, &skey);
        if (tgid) {
            __u64 *pm = bpf_map_lookup_elem(&excl_pids, tgid);
            if (pm)
                cand |= *pm;
        }
    }
    if (!cand)
        return 0;
    struct net_device *dev = BPF_CORE_READ(skb, dev);
    if (!dev)
        return 0;
    unsigned int flags = BPF_CORE_READ(dev, flags);
    if (flags & 0x8u) // IFF_LOOPBACK
        return 0;
    int ifi = BPF_CORE_READ(dev, ifindex);
    if (ifi <= 0 || (__u32)ifi == cfg->lo_ifindex)
        return 0;
    __u32 len = BPF_CORE_READ(skb, len);
    if (!len)
        return 0;
    if (cand & cfg->pid_only_mask) {
        excl_add((__u32)ifi, len, 1);
        return 0;
    }
    __u16 proto = bpf_ntohs(BPF_CORE_READ(skb, protocol));
    if (proto != 0x0800u && proto != 0x86ddu)
        return 0;
    unsigned char *head = BPF_CORE_READ(skb, head);
    __u16 nh = BPF_CORE_READ(skb, network_header);
    __u16 th = BPF_CORE_READ(skb, transport_header);
    if (!head || nh == 0xffffu)
        return 0;
    struct excl_pkt pkt = {};
    __u8 l4 = 0;
    __u16 l4_off = 0;
    if (proto == 0x0800u) {
        __u8 h[20];
        if (bpf_probe_read_kernel(h, sizeof(h), head + nh))
            return 0;
        __u8 ihl = (h[0] & 0x0fu) * 4u;
        if (ihl < 20u)
            return 0;
        l4 = h[9];
        __builtin_memcpy(&pkt.ip4, &h[16], 4);
        l4_off = (th != 0xffffu && th > nh) ? th : (__u16)(nh + ihl);
    } else {
        __u8 h[40];
        if (bpf_probe_read_kernel(h, sizeof(h), head + nh))
            return 0;
        pkt.is_v6 = 1;
        l4 = h[6];
        __builtin_memcpy(pkt.ip6, &h[24], 16);
        l4_off = (th != 0xffffu && th > nh) ? th : (__u16)(nh + 40u);
    }
    if (l4 == 6u || l4 == 17u) {
        __u16 ports[2];
        if (!bpf_probe_read_kernel(ports, sizeof(ports), head + l4_off)) {
            pkt.lport = bpf_ntohs(ports[0]);
            pkt.rport = bpf_ntohs(ports[1]);
        }
    }
    if (excl_match(cand, cfg->rule_count, &pkt))
        excl_add((__u32)ifi, len, 1);
    return 0;
}

SEC("kprobe/tcp_cleanup_rbuf")
int BPF_KPROBE(excl_tcp_rx, struct sock *sk, int copied)
{
    if (!sk || copied <= 0)
        return 0;
    record_sock(sk);
    __u32 z = 0;
    struct excl_cfg *cfg = bpf_map_lookup_elem(&excl_cfg, &z);
    if (!cfg || cfg->rule_count == 0)
        return 0;
    __u32 tgid = bpf_get_current_pid_tgid() >> 32;
    __u64 *pm = bpf_map_lookup_elem(&excl_pids, &tgid);
    __u64 cand = cfg->any_pid_mask | (pm ? *pm : 0);
    if (!cand)
        return 0;
    int ifi = BPF_CORE_READ(sk, sk_rx_dst_ifindex);
    if (ifi <= 0) {
        struct dst_entry *dst = BPF_CORE_READ(sk, sk_dst_cache);
        if (dst)
            ifi = BPF_CORE_READ(dst, dev, ifindex);
    }
    if (ifi <= 0 || (__u32)ifi == cfg->lo_ifindex)
        return 0;
    unsigned short fam = BPF_CORE_READ(sk, __sk_common.skc_family);
    struct excl_pkt pkt = {};
    if (fam == 2u) {
        pkt.ip4 = BPF_CORE_READ(sk, __sk_common.skc_daddr);
    } else if (fam == 10u) {
        struct in6_addr v6 = BPF_CORE_READ(sk, __sk_common.skc_v6_daddr);
        if (v6.in6_u.u6_addr32[0] == 0 && v6.in6_u.u6_addr32[1] == 0 &&
            v6.in6_u.u6_addr32[2] == bpf_htonl(0x0000ffffu)) {
            pkt.ip4 = v6.in6_u.u6_addr32[3];
        } else {
            pkt.is_v6 = 1;
            __builtin_memcpy(pkt.ip6, v6.in6_u.u6_addr32, 16);
        }
    } else {
        return 0;
    }
    __u64 segs = ((__u64)copied + 1447ULL) / 1448ULL;
    __u64 wire = (__u64)copied + segs * (pkt.is_v6 ? 74ULL : 54ULL);
    if (cand & cfg->pid_only_mask) {
        excl_add((__u32)ifi, wire, 0);
        return 0;
    }
    pkt.lport = BPF_CORE_READ(sk, __sk_common.skc_num);
    pkt.rport = bpf_ntohs(BPF_CORE_READ(sk, __sk_common.skc_dport));
    if (excl_match(cand, cfg->rule_count, &pkt))
        excl_add((__u32)ifi, wire, 0);
    return 0;
}

SEC("kprobe/skb_consume_udp")
int BPF_KPROBE(excl_udp_rx, struct sock *sk, struct sk_buff *skb, int len)
{
    if (!sk || !skb)
        return 0;
    record_sock(sk);
    __u32 z = 0;
    struct excl_cfg *cfg = bpf_map_lookup_elem(&excl_cfg, &z);
    if (!cfg || cfg->rule_count == 0)
        return 0;
    __u32 tgid = bpf_get_current_pid_tgid() >> 32;
    __u64 *pm = bpf_map_lookup_elem(&excl_pids, &tgid);
    __u64 cand = cfg->any_pid_mask | (pm ? *pm : 0);
    if (!cand)
        return 0;
    int ifi = BPF_CORE_READ(skb, skb_iif);
    if (ifi <= 0)
        ifi = BPF_CORE_READ(sk, sk_rx_dst_ifindex);
    if (ifi <= 0 || (__u32)ifi == cfg->lo_ifindex)
        return 0;
    unsigned char *head = BPF_CORE_READ(skb, head);
    __u16 nh = BPF_CORE_READ(skb, network_header);
    __u16 th = BPF_CORE_READ(skb, transport_header);
    __u16 mh = BPF_CORE_READ(skb, mac_header);
    if (!head || nh == 0xffffu)
        return 0;
    __u8 ver = 0;
    if (bpf_probe_read_kernel(&ver, 1, head + nh))
        return 0;
    ver >>= 4;
    struct excl_pkt pkt = {};
    __u64 ip_len = 0;
    __u16 l4_off = 0;
    if (ver == 4u) {
        __u8 h[20];
        if (bpf_probe_read_kernel(h, sizeof(h), head + nh))
            return 0;
        __u8 ihl = (h[0] & 0x0fu) * 4u;
        if (ihl < 20u)
            return 0;
        __u16 tot = 0;
        __builtin_memcpy(&tot, &h[2], 2);
        ip_len = bpf_ntohs(tot);
        __builtin_memcpy(&pkt.ip4, &h[12], 4); // saddr = remote peer
        l4_off = (th != 0xffffu && th > nh) ? th : (__u16)(nh + ihl);
    } else if (ver == 6u) {
        __u8 h[40];
        if (bpf_probe_read_kernel(h, sizeof(h), head + nh))
            return 0;
        pkt.is_v6 = 1;
        __u16 plen = 0;
        __builtin_memcpy(&plen, &h[4], 2);
        ip_len = 40ULL + bpf_ntohs(plen);
        __builtin_memcpy(pkt.ip6, &h[8], 16); // saddr = remote peer
        l4_off = (th != 0xffffu && th > nh) ? th : (__u16)(nh + 40u);
    } else {
        return 0;
    }
    __u64 l2 = (mh != 0xffffu && nh >= mh && (nh - mh) <= 64u) ? (__u64)(nh - mh) : 0ULL;
    __u64 wire = ip_len + l2;
    if (!wire && len > 0)
        wire = (__u64)len;
    if (cand & cfg->pid_only_mask) {
        excl_add((__u32)ifi, wire, 0);
        return 0;
    }
    __u16 ports[2];
    if (!bpf_probe_read_kernel(ports, sizeof(ports), head + l4_off)) {
        pkt.rport = bpf_ntohs(ports[0]); // UDP source = remote port
        pkt.lport = bpf_ntohs(ports[1]); // UDP dest = local port
    }
    if (excl_match(cand, cfg->rule_count, &pkt))
        excl_add((__u32)ifi, wire, 0);
    return 0;
}

struct bpf_iter_task {
    __u64 opaque[3];
} __attribute__((aligned(8)));
extern int bpf_iter_task_new(struct bpf_iter_task *it, struct task_struct *task, unsigned int flags) __weak __ksym;
extern struct task_struct *bpf_iter_task_next(struct bpf_iter_task *it) __weak __ksym;
extern void bpf_iter_task_destroy(struct bpf_iter_task *it) __weak __ksym;
extern struct task_struct *bpf_task_from_pid(int pid) __weak __ksym;
extern void bpf_task_release(struct task_struct *task) __weak __ksym;
extern void bpf_rcu_read_lock(void) __weak __ksym;
extern void bpf_rcu_read_unlock(void) __weak __ksym;

#define ALL_THREADS 1 /* BPF_TASK_ITER_ALL_THREADS: every process, its leader first, then its other threads */
#define KTHREAD 0x00200000 /* PF_KTHREAD */

// One process: src/tasks.rs `Raw`, member for member.
struct row {
    __u32 pid;
    __u32 ppid;
    __u32 uid;
    __u32 threads;
    __u64 ran_ns;   // on a CPU, all its threads, the ended ones too
    __u64 start_ns; // since boot
    __u64 rss;      // pages
    __u64 read;     // bytes from and to the disks
    __u64 written;
    __u64 rx; // bytes from and to the network
    __u64 tx;
    __u64 fds; // which file descriptors are open, as one number: another number, others are
    signed char nice;
    char state;
    __u8 kernel;
    __u8 net; // rx and tx count for something
    __u8 io;  // read and written too
    __u8 pad[3];
    char comm[16];
};

struct {
    __uint(type, BPF_MAP_TYPE_ARRAY);
    __uint(map_flags, BPF_F_MMAPABLE);
    __uint(max_entries, 8192);
    __type(key, __u32);
    __type(value, struct row);
} rows SEC(".maps");

// /proc/<pid>/stat's letter (fs/proc/array.c get_task_state).
static __always_inline char letter(__u32 state, __u32 exit)
{
    __u32 s = state | exit;
    if ((state & 0x402) == 0x402)
        return 'I';
    if (state & 0x9000) // waiting for a lock, frozen
        return 'D';
    return s & 0x40 ? 'P' : s & 0x20 ? 'Z' : s & 0x10 ? 'X' : s & 8 ? 't' : s & 4 ? 'T' : s & 2 ? 'D' : s & 1 ? 'S' : 'R';
}

static __always_inline __u64 open_fds(struct files_struct *files)
{
    struct fdtable *fdt = files ? files->fdt : 0;
    if (!fdt)
        return 0;
    // the first 2048: a process that has more is seen when any of those changes, and by the walk now and then
    unsigned long w[32];
    __u32 n = fdt->max_fds / 64;
    if (n > 32)
        n = 32;
    if (bpf_probe_read_kernel(w, n * 8, fdt->open_fds))
        return 0;
    __u64 h = n;
    for (__u32 i = 0; i < 32; i++) {
        if (i >= n)
            break;
        h = (h ^ w[i]) * 0x9E3779B97F4A7C15ull;
    }
    return h;
}

// What ltopd asks, and how many there were. The count lives there, not in a variable: a number the verifier can follow is another state on
// every turn of the loop, and it gives up.
struct ask {
    __u32 io;
    __u32 net;
    __u32 fds;
    __u32 n;
};

// Every process into `rows`. `n` may come out over the room there is: ltopd reads /proc then.
SEC("syscall")
int scan(struct ask *ask)
{
    struct bpf_iter_task it;
    struct task_struct *t;
    struct row *r = 0;
    __u32 io = ask->io, net = ask->net, fds = ask->fds;
    ask->n = 0;

    bpf_rcu_read_lock();
    bpf_iter_task_new(&it, 0, ALL_THREADS);
    while ((t = bpf_iter_task_next(&it))) {
        if (t->pid == 0)
            continue; // the idle task
        if (t->pid == t->tgid) {
            struct signal_struct *sig = t->signal;
            struct mm_struct *mm = t->mm;
            __u32 at = ask->n++;
            r = bpf_map_lookup_elem(&rows, &at);
            if (!r)
                continue;
            r->pid = t->tgid;
            r->ppid = t->real_parent->tgid;
            r->uid = t->real_cred->uid.val;
            r->threads = sig->nr_threads;
            r->ran_ns = sig->sum_sched_runtime;
            r->start_ns = t->start_boottime;
            r->nice = t->static_prio - 120;
            r->state = letter(t->__state, t->exit_state);
            r->kernel = !!(t->flags & KTHREAD);
            __builtin_memcpy(r->comm, t->comm, sizeof(r->comm));
            r->rss = 0;
            if (mm) {
                // file pages, anonymous pages, shared memory (2 is what is in swap)
                __s64 file = mm->rss_stat[0].count, anon = mm->rss_stat[1].count, shmem = mm->rss_stat[3].count;
                r->rss = (file > 0 ? file : 0) + (anon > 0 ? anon : 0) + (shmem > 0 ? shmem : 0);
            }
            r->read = r->written = 0;
            r->io = io != 0;
            if (io) {
                r->read = sig->ioac.read_bytes;
                r->written = sig->ioac.write_bytes;
            }
            r->net = 0;
            if (net) {
                __u32 tgid = r->pid;
                struct counts *c = bpf_map_lookup_elem(&bytes, &tgid);
                if (c) {
                    r->net = 1;
                    r->rx = c->rx;
                    r->tx = c->tx;
                }
            }
            r->fds = fds ? open_fds(t->files) : 0;
        }
        if (!r)
            continue;
        r->ran_ns += t->se.sum_exec_runtime;
        if (io) {
            r->read += t->ioac.read_bytes;
            r->written += t->ioac.write_bytes;
        }
    }
    bpf_iter_task_destroy(&it);
    bpf_rcu_read_unlock();
    return 0;
}

// The GPU nodes a process holds: its descriptors on a DRM device (major 226) or an NVIDIA one (195).
struct held {
    __u32 fd;
    __u32 rdev; // major << 20 | minor
};

struct {
    __uint(type, BPF_MAP_TYPE_ARRAY);
    __uint(map_flags, BPF_F_MMAPABLE);
    __uint(max_entries, 1024);
    __type(key, __u32);
    __type(value, struct held);
} held SEC(".maps");

struct whose {
    int pid;
    __u32 n;
};

// Those of one process into `held`.
SEC("syscall")
int nodes(struct whose *of)
{
    struct task_struct *t = bpf_task_from_pid(of->pid);
    __u32 fd;
    of->n = 0;
    if (!t)
        return 0;
    bpf_rcu_read_lock();
    struct files_struct *files = t->files;
    struct fdtable *fdt = files ? files->fdt : 0;
    if (fdt) {
        __u32 max = fdt->max_fds;
        struct file **open = fdt->fd;
        bpf_for(fd, 0, max) {
            struct file *f = 0;
            struct inode *inode = 0;
            __u32 rdev = 0;
            bpf_probe_read_kernel(&f, sizeof(f), open + fd);
            if (!f || bpf_core_read(&inode, sizeof(inode), &f->f_inode) || bpf_core_read(&rdev, sizeof(rdev), &inode->i_rdev))
                continue;
            if (rdev >> 20 != 226 && rdev >> 20 != 195)
                continue;
            __u32 at = of->n;
            struct held *h = bpf_map_lookup_elem(&held, &at);
            if (!h)
                break;
            h->fd = fd;
            h->rdev = rdev;
            of->n = at + 1;
        }
    }
    bpf_rcu_read_unlock();
    bpf_task_release(t);
    return 0;
}

char LICENSE[] SEC("license") = "GPL";
