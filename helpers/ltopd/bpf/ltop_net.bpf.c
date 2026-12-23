// SPDX-License-Identifier: GPL-2.0-only (the kernel takes only GPL-compatible programs; the rest of ltopd is Apache-2.0)
// ltop's per-process network: bytes each process hands to / takes from TCP and UDP sockets, keyed by its tgid.
// kretprobes on the socket layer's send and receive (their return value is the byte count), so the attribution is
// the calling process's (an io_uring worker's tgid is its owner's). QUIC is UDP and counts; raw and packet sockets
// do not. Attached only while a client watches processes (ltopd's netbpf.rs); the map is read and diffed there.
#include <linux/types.h>
#include <linux/ptrace.h>
#include <linux/bpf.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_tracing.h>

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
    if (ret <= 0)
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
        __sync_fetch_and_add(&c->tx, ret);
    else
        __sync_fetch_and_add(&c->rx, ret);
}

SEC("kretprobe/tcp_sendmsg") int BPF_KRETPROBE(tcp_send, long ret) { add(ret, 1); return 0; }
SEC("kretprobe/tcp_recvmsg") int BPF_KRETPROBE(tcp_recv, long ret) { add(ret, 0); return 0; }
SEC("kretprobe/udp_sendmsg") int BPF_KRETPROBE(udp_send, long ret) { add(ret, 1); return 0; }
SEC("kretprobe/udp_recvmsg") int BPF_KRETPROBE(udp_recv, long ret) { add(ret, 0); return 0; }
SEC("kretprobe/udpv6_sendmsg") int BPF_KRETPROBE(udp6_send, long ret) { add(ret, 1); return 0; }
SEC("kretprobe/udpv6_recvmsg") int BPF_KRETPROBE(udp6_recv, long ret) { add(ret, 0); return 0; }

char LICENSE[] SEC("license") = "GPL";
