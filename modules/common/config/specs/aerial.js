.pragma library

// The spec of config/aerial.jsonc (the grammar: ../ConfigCheck.js). Its words are .examples/aerial.jsonc's; the gate tools/dev/config_spec_check.js holds the two together.

var SPEC = {
    autoTunnel: ["bool", true],
    autoTunnelTo: ["text", "fastest", { re: "^(fastest|[A-Z]{2}|vpn:.+)$", like: "fastest, BE or vpn:Office" }],
    autoTunnelOn: ["word", "any", ["any", "wifi"]],
    newNetworks: ["word", "public", ["public", "trusted"]],
    searchSeconds: ["int", 30, 5, 600],
    visibleSeconds: ["int", 180, 10, 3600],
    speedTest: { capMB: ["num", 200, 1, 5000] },
    portalCheckUrl: ["text", "http://ping.archlinux.org/nm-check.txt", { re: "^https?://", like: "http://..." }],
    usage: { enabled: ["bool", true] },
    bar: { traffic: ["bool", true], trafficFromMbps: ["num", 10, 1, 999] },
    trafficExclude: ["list", [], ["either", undefined,
        ["text", undefined, { re: "\\S", like: "a process name" }],
        ["obj", undefined, {
            process: ["text", undefined, { re: "\\S", like: "sunshine" }],
            cmd: ["text", undefined, { re: "\\S", like: "fluxcast" }],
            dest: ["text", undefined, { re: "^(lan|[0-9a-fA-F:.]+(/[0-9]{1,3})?)$", like: "lan, 192.168.0.50 or 192.168.0.0/24" }],
            port: ["either", undefined, ["int", undefined, 1, 65535], ["text", undefined, { re: "^[0-9]{1,5}-[0-9]{1,5}$", like: "47998-48000" }]]
        }]
    ], { max: 64 }],
    btLow: ["list", [20, 10], ["int", undefined, 1, 50], { max: 4 }],
    sounds: ["bool", true],
    watch: {
        publicResolvers: ["list", ["1.1.1.1", "9.9.9.9"], ["text", "", { re: "^[0-9a-fA-F:.]+$", like: "an IP address" }], { max: 4 }],
        thresholds: { gatewayMs: ["int", 100, 5, 5000], dnsMs: ["int", 1000, 20, 10000], tcpMs: ["int", 500, 20, 10000] },
        keepDays: ["int", 30, 1, 365]
    },
    look: { secondarySide: ["word", "start", ["start", "end", "far"]] }
};
