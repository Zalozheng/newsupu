function main(config) {
  const re = /香港|\bHK\b|HKG|Hong\s?Kong|🇭🇰|韩国|韓國|\bKR\b|Korea|Seoul|🇰🇷|剩余|流量|到期|套餐|重置|官网|订阅|Expire|Traffic|Reset/i;

  const kept = (config.proxies || []).filter((p) => !re.test(p.name));
  config.proxies = kept;

  config["proxy-groups"] = kept.length
    ? [{
        name: "🚀 节点选择",
        type: "url-test",
        url: "https://cp.cloudflare.com/generate_204",
        interval: 600,
        tolerance: 500,
        timeout: 5000,
        lazy: true,
        proxies: kept.map((p) => p.name),
      }]
    : [{ name: "🚀 节点选择", type: "select", proxies: ["DIRECT"] }];

  config.ipv6 = true;

  // 允许局域网设备(热点上的电脑)连接代理
  config["allow-lan"] = true;
  config["lan-allowed-ips"] = ["0.0.0.0/0", "::/0"];

  config.dns = {
    enable: true,
    ipv6: true,
    "enhanced-mode": "fake-ip",
    "fake-ip-range": "198.18.0.1/16",
    "fake-ip-filter": [
      "*.lan",
      "*.local",
      "+.msftconnecttest.com",
      "+.msftncsi.com",
      "localhost.ptlogin2.qq.com",
      "+.weixin.qq.com",
      "+.cmbchina.com",
      "+.icbc.com.cn",
      "+.ccb.com",
      "+.abchina.com",
      "+.boc.cn",
      "+.bankcomm.com",
      "+.psbc.com",
      "+.pingan.com",
      "+.alipay.com",
    ],
    "default-nameserver": [
      "223.5.5.5",
      "119.29.29.29",
    ],
    // 纯 UDP 指定阿里/腾讯解析节点域名，避免 IP-DoH 兼容性问题
    "proxy-server-nameserver": [
      "223.5.5.5",
      "119.29.29.29",
    ],
    nameserver: [
      "https://dns.alidns.com/dns-query",
      "https://doh.pub/dns-query",
    ],
    "nameserver-policy": {
      "geosite:cn,private": [
        "https://dns.alidns.com/dns-query",
        "https://doh.pub/dns-query",
      ],
    },
  };

  config.rules = [
    "AND,((GEOSITE,tiktok),(NETWORK,UDP),(DST-PORT,443)),REJECT",
    "AND,((GEOSITE,google-gemini),(NETWORK,UDP),(DST-PORT,443)),REJECT",
    "GEOSITE,github,🚀 节点选择",
    "GEOSITE,google-gemini,🚀 节点选择",
    "GEOSITE,tiktok,🚀 节点选择",
    "GEOSITE,youtube,🚀 节点选择",
    "GEOSITE,private,DIRECT",
    "GEOIP,private,DIRECT,no-resolve",
    "GEOSITE,cn,DIRECT",
    "GEOIP,CN,DIRECT,no-resolve",
    "MATCH,🚀 节点选择",
  ];

  return config;
}