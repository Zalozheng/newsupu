#!/bin/bash
# Shadowrocket 配置一键编译 / 全量更新 / 仅更新脚本 / 去重清理工具（macOS 单命令交互版）
# 模式说明：
#   [1] 仅编译（优先用本地 Rules/Scripts 缓存，缺失自动补下载）
#   [2] 更新规则并编译（不替换定位脚本）
#   [3] 仅更新 JS 脚本（只拉取模板中远程脚本并同步到 iCloud Script/）
#   [4] 清理重复规则（排在前面的规则优先保留，自动删除后面重复及被前序 DOMAIN-SUFFIX 覆盖的冗余域名/IP，并同步到 localize 与 iCloud）

set -eu

LOCAL_DIR="$(cd "$(dirname "$0")" && pwd)"
LOCAL_SCRIPTS="$LOCAL_DIR/Scripts"
LOCAL_RULES="$LOCAL_DIR/Rules"
TEMPLATE_CONF="$LOCAL_DIR/template.conf"
OUT_NAME="autossr_local.conf"
OUT_CONF="$LOCAL_DIR/$OUT_NAME"

PROFILE_NAME="autossr_Siri.conf"
ICLOUD_SR_DIR="$HOME/Library/Mobile Documents/iCloud~com~liguangming~Shadowrocket/Documents"
ICLOUD_SCRIPT_DIR="$ICLOUD_SR_DIR/Script"

mkdir -p "$LOCAL_SCRIPTS" "$LOCAL_RULES"

echo "=================================================="
echo "  Shadowrocket 本地化配置编译 & 更新 & 去重工具"
echo "  时间: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=================================================="
echo ""

if [[ ! -f "$TEMPLATE_CONF" ]]; then
  echo "  [错误] 未找到模板文件: $TEMPLATE_CONF"
  exit 1
fi

MODE="${1:-}"
if [[ -z "$MODE" ]]; then
  echo "请选择执行模式："
  echo "  [1] 仅编译（检查本地 Rules/Scripts，已有就不下载，缺失自动补下）"
  echo "  [2] 更新规则并编译（保留本地地图与定位脚本）"
  echo "  [3] 仅更新 JS 脚本（只拉取远程脚本并同步到 iCloud Script/）"
  echo "  [4] 清理重复域名/IP 等冗余规则（顶部优先保留，自动删除后方重复项并同步）"
  echo ""
  read -r -p "请输入 1、2、3 或 4（默认 1，直接回车即可）: " CHOICE
  case "${CHOICE:-1}" in
    2) MODE="update" ;;
    3) MODE="scripts" ;;
    4) MODE="dedup" ;;
    *) MODE="build" ;;
  esac
fi

echo ""
case "$MODE" in
  update)  echo "▶ 当前模式：[2] 仅更新规则并编译，保留 JS" ;;
  scripts) echo "▶ 当前模式：[3] 仅更新 JS 脚本" ;;
  dedup)   echo "▶ 当前模式：[4] 清理重复域名/IP 等冗余规则（顶部优先保留）" ;;
  *)       echo "▶ 当前模式：[1] 仅编译（本地已有缓存将跳过下载）" ;;
esac
echo ""

python3 - "$LOCAL_DIR" "$TEMPLATE_CONF" "$OUT_CONF" "$MODE" "$ICLOUD_SR_DIR" "$PROFILE_NAME" <<'PYEOF'
import hashlib, ipaddress, os, re, subprocess, sys, tempfile
from datetime import datetime
from pathlib import Path
import stat
from urllib.parse import urlparse

local_dir = sys.argv[1]
tpl_path = sys.argv[2]
out_conf = sys.argv[3]
mode = sys.argv[4]  # "build" | "update" | "scripts" | "dedup"

scripts_dir = os.path.join(local_dir, "Scripts")
rules_dir = os.path.join(local_dir, "Rules")

QX_TYPE_MAP = {
    "HOST": "DOMAIN",
    "HOST-SUFFIX": "DOMAIN-SUFFIX",
    "HOST-KEYWORD": "DOMAIN-KEYWORD",
    "HOST-WILDCARD": "DOMAIN-WILDCARD",
    "IP6-CIDR": "IP-CIDR",
}
VALID_SR_TYPES = {
    "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "DOMAIN-WILDCARD",
    "IP-CIDR", "IP-ASN", "USER-AGENT", "URL-REGEX", "GEOIP", "DST-PORT", "PROTOCOL"
}

cloud = Path(sys.argv[5])
profile = sys.argv[6]
ca = re.compile(r"(?im)^[ \t]*(ca-passphrase|ca-p12)[ \t]*=[ \t]*([^\r\n]*)$")
def atomic(path, data, private=False):
    path = Path(path)
    if path.is_symlink():
        sys.exit(f"拒绝覆盖符号链接: {path}")
    if path.exists() and path.read_bytes()==data:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        tmp.write(data)
        os.fchmod(tmp.fileno(), 0o600 if private else (stat.S_IMODE(path.stat().st_mode) if path.exists() else 0o644))
    try:
        os.replace(tmp.name,path)
    finally:
        if os.path.exists(tmp.name): os.unlink(tmp.name)

def validate(lines):
    text="\n".join(lines)
    if any(v.strip() for k,v in ca.findall(text)):
        sys.exit("项目模板和编译产物不能包含 CA 密钥，停止写入。")
    groups={}
    for line in text.split("[Proxy Group]")[-1].split("[Rule]")[0].splitlines():
        k,_,v=line.partition("=")
        groups[k.strip()]=[a.strip() for a in v.split(",")]
    for k,sel in {"applemap":"VLESS-美国08","APPE":"applemap","AI":"PROXY"}.items():
        opts=groups.get(k,[])
        if sel not in opts or [x for x in opts if x.startswith("policy-select-name=")]!=["policy-select-name="+sel]:
            sys.exit(f"分组 {k} 应选 {sel}，已中止。")
    must=["[Rule]","[MITM]","enable = true","hostname = gs-loc.apple.com, gsp-ssl.ls.apple.com, gspe35-ssl.ls.apple.com",
          "country_code=US","script-path=Script/geo_manifest.js","script-path=Script/wloc.js",
          "DOMAIN-SUFFIX,chatgpt.com,PROXY","DOMAIN-SUFFIX,openai.com,PROXY","DOMAIN-SUFFIX,apple.news,applemap",
          "DOMAIN-WILDCARD,news-*.apple.com,applemap","DOMAIN-SUFFIX,ls.apple.com,applemap","DOMAIN,gateway.icloud.com,applemap",
          "DOMAIN,guzzoni.apple.com,APPE","DOMAIN-SUFFIX,smoot.apple.com,APPE","DOMAIN-KEYWORD,siri,APPE",
          "DOMAIN-SUFFIX,apple-relay.cloudflare.com,APPE","DOMAIN-SUFFIX,apple-relay.fastly-edge.com,APPE"]
    for entry in must:
        if entry not in text: sys.exit(f"缺少固定配置 {entry}，已中止。")

def publish(lines):
    validate(lines)
    data=("\n".join(lines)+"\n").encode()
    local=Path(out_conf)
    if local.exists() and any(v.strip() for k,v in ca.findall(local.read_text())):
        sys.exit("项目输出中已有私有证书，停止覆盖。")
    outputs=[(local,data,False)]
    if cloud.is_dir():
        # 旧文件兼容原有订阅。对用户导出的已签名 Siri 配置只更新规则段，
        # 不复制 CA 到项目，不修改应用数据库、节点、MITM、脚本或证书。
        for dst in (cloud/local.name,cloud/profile):
            old=dst.read_text() if dst.exists() else ""
            keys={k.lower() for k,v in ca.findall(old) if v.strip()}
            if keys and len(keys)!=2: sys.exit(f"{dst.name} 证书不完整，停止同步。")
            if dst.name==profile and not keys:
                print(f"  [保留] 未发现带 CA 的 {profile}，不生成空证书同名文件。需要时请从小火箭导出一次到 iCloud 的 Shadowrocket 文件夹。")
                continue
            if keys:
                rule=re.compile(r"(?ims)^\[Rule\][ \t]*\r?\n.*?(?=^\[[^\]\r\n]+\][ \t]*\r?$|\Z)")
                if len(rule.findall(old))!=1 or len(rule.findall(data.decode()))!=1:
                    sys.exit(f"{dst.name} 规则段异常，保留原件。")
                if dst.name==profile and "[proxy group]" not in old.lower():
                    sys.exit("缺少分组，停止更新。")
                merged=rule.sub(lambda _: rule.search(data.decode()).group(),old)
                if ca.findall(old)!=ca.findall(merged):sys.exit("证书校验失败，停止同步。")
                if dst.name==profile:
                    # 只合并规则；导出文件中用户自己的分组顺序、默认选择和脚本格式原样保留。
                    for group in ("applemap","APPE","AI"):
                        if not re.search(r"(?im)^\s*"+group+r"\s*=",merged):
                            sys.exit(f"导出配置缺少分组 {group}，停止更新。")
                outputs.append((dst,merged.encode(),True))
            else:
                outputs.append((dst,data,False))
    for dest,contents,private in outputs:
        atomic(dest,contents,private)
        print("  [OK]",dest,"（仅更新规则，保留证书及其他设置）" if private else "")
    if cloud.is_dir() and mode!="dedup":sync_scripts(False)

def sync_scripts(replace):
    for fname in sorted(set(script_name_map.values())):
        src=Path(scripts_dir)/fname
        dst=cloud/"Script"/fname
        if replace or not dst.exists():
            atomic(dst,src.read_bytes())

def deduplicate_conf_lines(lines):
    """在 [Rule] 段中执行严格顶部优先去重：
    1. 相同 (规则类型, 规范化匹配目标) 只保留最先出现的一条；
    2. 若前面已出现 DOMAIN-SUFFIX,example.com，则后面所有等于 example.com 或以 .example.com 结尾的 DOMAIN / DOMAIN-SUFFIX 均视为冗余并删除；
    3. IP-CIDR 按标准网络格式规范化后再比对去重；
    4. 非 [Rule] 段、注释、空行、GEOIP、FINAL 原样保留。
    """
    in_rule = False
    seen_exact = set()
    seen_suffixes = set()  # lowercased suffix without leading dot
    cleaned = []
    removed_exact = 0
    removed_covered = 0
    kept_rules = 0

    def is_covered_by_prev_suffix(domain):
        # 检查 domain 本身及其所有父级后缀是否已在前序 DOMAIN-SUFFIX 中出现
        d = domain.lower().lstrip(".")
        parts = d.split(".")
        for i in range(len(parts)):
            cand = ".".join(parts[i:])
            if cand in seen_suffixes:
                return True
        return False

    for line in lines:
        s = line.strip()
        if re.match(r"^\[.+\]$", s):
            in_rule = (s.lower() == "[rule]")
            cleaned.append(line)
            continue

        if not in_rule or not s or s.startswith("#") or s.startswith(";"):
            cleaned.append(line)
            continue

        parts = [p.strip() for p in s.split(",")]
        rtype = parts[0].upper()

        # 兜底或逻辑组合规则不去重，原样保留
        if rtype in ("FINAL", "GEOIP", "AND", "OR", "NOT") or len(parts) < 2:
            cleaned.append(line)
            kept_rules += 1
            continue

        val = parts[1].strip()
        norm_val = val.lower()

        if rtype == "IP-CIDR":
            try:
                norm_val = str(ipaddress.ip_network(val, strict=False))
            except ValueError:
                pass
        elif rtype in ("DOMAIN", "DOMAIN-SUFFIX"):
            norm_val = norm_val.lstrip(".")
            # 如果前面已有更宽泛或相同的 DOMAIN-SUFFIX，则当前规则永远不会被命中，直接删除
            if is_covered_by_prev_suffix(norm_val):
                removed_covered += 1
                continue

        key = (rtype, norm_val)
        if key in seen_exact:
            removed_exact += 1
            continue

        seen_exact.add(key)
        if rtype == "DOMAIN-SUFFIX":
            seen_suffixes.add(norm_val)

        cleaned.append(line)
        kept_rules += 1

    return cleaned, kept_rules, removed_exact, removed_covered

# 模式 4：直接对现有 autossr_local.conf 执行去重（若不存在则提示先编译）
if mode == "dedup":
    if not os.path.exists(out_conf):
        print(f"  [提示] 尚未生成 {os.path.basename(out_conf)}，请先运行模式 [1] 编译后再去重。")
        sys.exit(1)
    with open(out_conf, "r", encoding="utf-8") as f:
        orig_lines = [l.rstrip("\r\n") for l in f]
    cleaned, kept, rm_exact, rm_cov = deduplicate_conf_lines(orig_lines)
    total_rm = rm_exact + rm_cov
    publish(cleaned)
    print(f"  [OK] 去重完成！保留有效规则: {kept} 条")
    print(f"       ↳ 共删除冗余规则: {total_rm} 条（完全重复: {rm_exact} 条 | 被前序 DOMAIN-SUFFIX 覆盖: {rm_cov} 条）")
    sys.exit(0)

with open(tpl_path, "r", encoding="utf-8") as f:
    tpl_lines = [line.rstrip("\r\n") for line in f]

script_re = re.compile(r"(script-path\s*=\s*)(https?://[^,\s]+)")
script_urls = []
rule_urls = []

for line in tpl_lines:
    s = line.strip()
    if not s or s.startswith("#") or s.startswith(";"):
        continue
    m = script_re.search(line)
    if m:
        url = m.group(2)
        if url not in script_urls:
            script_urls.append(url)
    if s.upper().startswith("RULE-SET,"):
        parts = [p.strip() for p in s.split(",")]
        if len(parts) >= 3 and re.match(r"^https?://", parts[1], re.I):
            url = parts[1]
            if url not in rule_urls:
                rule_urls.append(url)

def make_cache_names(urls):
    base_counts = {}
    bases = []
    for u in urls:
        b = os.path.basename(urlparse(u).path) or "unnamed.list"
        bases.append(b)
        base_counts[b] = base_counts.get(b, 0) + 1
    mapping = {}
    for u, b in zip(urls, bases):
        if base_counts[b] > 1:
            stem, ext = os.path.splitext(b)
            h = hashlib.md5(u.encode("utf-8")).hexdigest()[:6]
            mapping[u] = f"{stem}_{h}{ext}"
        else:
            mapping[u] = b
    return mapping

script_name_map = make_cache_names(script_urls)
rule_name_map = make_cache_names(rule_urls)

dl_ok = 0
dl_skip = 0
dl_fail = 0

def ensure_file(url, dest, label, force_download):
    global dl_ok, dl_skip, dl_fail
    if not force_download and os.path.exists(dest) and os.path.getsize(dest) > 0:
        dl_skip += 1
        return True
    with tempfile.NamedTemporaryFile(dir=os.path.dirname(dest),delete=False) as tf:
        tmp_path = tf.name
    try:
        res = subprocess.run(
            ["curl", "-sSL", "-w", "%{http_code}", "--connect-timeout", "15", "--max-time", "60", "-o", tmp_path, url],
            capture_output=True, text=True
        )
        code = res.stdout.strip()
        if res.returncode==0 and code=="200" and os.path.getsize(tmp_path)>0:
            payload=Path(tmp_path).read_text(encoding="utf-8-sig")
            if payload.lstrip().startswith("<"): raise ValueError("不是有效的规则或脚本")
            if dest.endswith(".js"):
                if "$done" not in payload: raise ValueError("非 Shadowrocket 脚本")
            elif not any(x.split(",")[0].strip().upper() in VALID_SR_TYPES.union(QX_TYPE_MAP) and "," in x for x in payload.splitlines()):
                raise ValueError("未找到有效规则")
            os.replace(tmp_path, dest)
            with open(dest, "r", encoding="utf-8", errors="replace") as f:
                cnt = sum(1 for _ in f)
            tag = "更新" if force_download else "补下载"
            print(f"  [{tag} OK] {label} ({cnt} 行)")
            dl_ok += 1
            return True
        else:
            print(f"  [下载失败] {label} (HTTP {code}，保留本地旧缓存)")
            dl_fail += 1
            return False
    except Exception as e:
        print(f"  [下载失败] {label} ({e}，保留本地旧缓存)")
        dl_fail += 1
        return False
    finally:
        if os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass

force_scripts = mode == "scripts"
print(f"【1/3】检查/更新 JS 脚本（模板共引用 {len(script_urls)} 个）...")
for u in script_urls:
    fname = script_name_map[u]
    path=os.path.join(scripts_dir,fname)
    if not force_scripts and not (os.path.isfile(path) and os.path.getsize(path)):
        sys.exit(f"缺少本地脚本 {fname}，请先选 [3]，不覆盖工作配置。")
    ensure_file(u, path, fname, force_scripts)
if not force_scripts and dl_ok == 0 and dl_fail == 0:
    print("  [跳过] 全部脚本本地已存在，无需下载")

if mode == "scripts":
    if dl_fail:sys.exit("脚本更新不完整，未同步至 iCloud。")
    if cloud.is_dir():sync_scripts(True)
    print(f"\n  [脚本统计] 更新成功: {dl_ok} | 失败: {dl_fail}")
    sys.exit(0)

prev_ok, prev_fail = dl_ok, dl_fail
force_rules = mode == "update"
print("")
print(f"【2/3】检查/更新规则集（模板共引用 {len(rule_urls)} 份）...")
for u in rule_urls:
    fname = rule_name_map[u]
    path=os.path.join(rules_dir,fname)
    if not ensure_file(u,path,fname,force_rules) and not (os.path.isfile(path) and os.path.getsize(path)):
        sys.exit(f"规则 {fname} 缺失且无缓存，保留上次配置。")
if not force_rules and dl_ok == prev_ok and dl_fail == prev_fail:
    print("  [跳过] 全部规则集本地已存在，无需下载")

def expand_rule_file(path, policy):
    if not os.path.exists(path):
        print(f"  [警告] 缺少本地规则文件: {os.path.basename(path)}（已跳过）")
        return []
    converted = []
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#") or line.startswith(";"):
                continue
            parts = [p.strip() for p in line.split(",")]
            if len(parts) < 2:
                continue
            raw_type = parts[0].upper()
            is_qx = raw_type in QX_TYPE_MAP
            rtype = QX_TYPE_MAP.get(raw_type, raw_type)
            if rtype not in VALID_SR_TYPES:
                continue
            val = parts[1]
            rest = [p.lower() for p in parts[2:]]
            has_no_resolve = "no-resolve" in rest
            if rtype in ("IP-CIDR", "IP-ASN") and (has_no_resolve or is_qx or len(parts) >= 3):
                converted.append(f"{rtype},{val},{policy},no-resolve")
            else:
                converted.append(f"{rtype},{val},{policy}")
    return converted

print("")
print("【3/3】按 template.conf 内联展开规则并本地化脚本路径...")
now_str = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
out_lines = [
    "# Shadowrocket 自动编译生成的最终离线配置（请勿直接编辑本文件，修改请编辑 template.conf）",
    f"# 编译时间: {now_str}",
    "",
]

total_rules = 0
expanded_sets = 0
localized_scripts = 0

for line in tpl_lines:
    s = line.strip()
    if s and not s.startswith("#") and not s.startswith(";"):
        if s.upper().startswith("RULE-SET,"):
            parts = [p.strip() for p in s.split(",")]
            if len(parts) >= 3 and re.match(r"^https?://", parts[1], re.I):
                url, policy = parts[1], parts[2]
                fname = rule_name_map[url]
                rules = expand_rule_file(os.path.join(rules_dir, fname), policy)
                expanded_sets += 1
                total_rules += len(rules)
                out_lines.append(f"# --- 展开自 {fname} | 策略: {policy} | 共 {len(rules)} 条 ---")
                if not rules:sys.exit("空规则集，停止发布："+os.path.basename(parts[1]))
                out_lines.extend(rules)
                continue
        elif s.upper().startswith("LOCAL-RULE-SET,"):
            parts = [p.strip() for p in s.split(",")]
            if len(parts) >= 3:
                rel_path, policy = parts[1], parts[2]
                rules = expand_rule_file(os.path.join(local_dir, rel_path), policy)
                expanded_sets += 1
                total_rules += len(rules)
                out_lines.append(f"# --- 展开自 {os.path.basename(rel_path)} | 策略: {policy} | 共 {len(rules)} 条 ---")
                if not rules:sys.exit("空规则集，停止发布："+os.path.basename(parts[1]))
                out_lines.extend(rules)
                continue
        m = script_re.search(line)
        if m:
            url = m.group(2)
            fname = script_name_map[url]
            line = script_re.sub(rf"\1Script/{fname}", line)
            localized_scripts += 1
    out_lines.append(line)

publish(out_lines)

print(f"  [OK] 已展开 {expanded_sets} 份规则集（共 {total_rules} 条规则），已本地化 {localized_scripts} 条脚本规则")
print(f"  [缓存统计] 下载: {dl_ok} | 复用本地缓存: {dl_skip} | 失败: {dl_fail}")
PYEOF

echo "完成：日常更新选 [2]，仅 [3] 替换 JS。小火箭内已导入的配置不会自动重载。"
if [[ -z "${1:-}" && -t 0 ]]; then
  read -n 1 -s -r -p "按任意键关闭窗口..." || true
  echo ""
fi
