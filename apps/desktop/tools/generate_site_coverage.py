#!/usr/bin/env python3
"""生成 Downie 站点覆盖矩阵（文档 + 应用内 JSON）。

输入（已入库，不依赖 ~/re）：
  docs/data/downie-site-matrix.csv   REA 从 DownieCore 提取的 786 个下载器
  docs/data/yt-dlp-extractors.txt    当前内置 yt-dlp 的提取器名

输出：
  docs/site-coverage.csv             全量机器可读表
  docs/site-coverage.md              按状态分组的全量 Markdown 表
  apps/desktop/assets/site_coverage.json   偏好设置 → 支持站点

状态定义：
  native          我们自己的原生插件（已实现）
  native_partial  原生插件部分支持（如 B 站番剧单集）
  ytdlp           由 yt-dlp 负责（功能可用，但代码不是 Downie 原生复刻）
  generic         仅能用通用 HTML/WebView 资源检测尝试（未逐站验证）
  drm             DRM 内容，Downie 自身也拒绝下载
"""
from __future__ import annotations

import csv
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
MATRIX = ROOT / "docs/data/downie-site-matrix.csv"
EXTRACTORS = ROOT / "docs/data/yt-dlp-extractors.txt"
OUT_CSV = ROOT / "docs/site-coverage.csv"
OUT_MD = ROOT / "docs/site-coverage.md"
OUT_JSON = ROOT / "apps/desktop/assets/site_coverage.json"
VERIFICATION = ROOT / "docs/site-verification.csv"

NATIVE = {
    "DouyinDownloader",
    "IesdouyinDownloader",
    "BilibiliDownloader",
    "BilibiliEmbedDownloader",
    "TikTokDownloader",
    "KuaishouDownloader",
    "WeiboDownloader",
    "WeiboHTML5Downloader",
    "BilibiliBangumiDownloader",
    "XiaohongshuDownloader",
}
NATIVE_PARTIAL = {
    # 原生插件覆盖 v.qq.com 的 cover/page 链接；ke.qq.com 课程页尚未验证。
    "QQDownloader",
}
NATIVE_PARTIAL_NOTES = {
    "QQDownloader": "腾讯视频原生插件（v.qq.com）；2026-12-23 实测 720P 下载通过；ke.qq.com 待验证",
}
NATIVE_NOTES = {
    "XiaohongshuDownloader": "小红书笔记原生插件（og:video 直链，含 xhslink 短链）",
}

# Downie 类名与 yt-dlp 提取器名不同、但确认由 yt-dlp 同名/同族提取器覆盖的站点。
# 只做显式映射，避免 BBC → Bandcamp 这类子串误报。
EXTRACTOR_ALIASES = {
    "OdyseeDownloader": "lbry",
    "AcFunDownloader": "AcFunVideo",
    "AcFunBangumiDownloader": "AcFunBangumi",
    "ARDDownloader": "ARDMediathek",
    "AreenaDownloader": "YleAreena",
    "BaiduDownloader": "BaiduVideo",
    "BrightcoveConcreteDownloader": "brightcove",
    "BrightcoveEdgeDownloader": "brightcove",
    "DouyuDownloader": "DouyuTV",
    "FranceTVBaseDownloader": "francetv",
    "FranceTVEmbedDownloader": "francetv",
    "GetCourseDownloader": "GetCourseRu",
    "HGTVDownloader": "HGTVUsa",
    "IGNDownloader": "IGNVideo",
    "IndavideoDownloader": "IndavideoEmbed",
    "IqDownloader": "iqiyi",
    "JWPlayerBaseDownloader": "JWPlatform",
    "JWPlayerDownloader": "JWPlatform",
    "KalturaBaseDownloader": "Kaltura",
    "KalturaConcreteDownloader": "Kaltura",
    "KalturaEmbedFrameDownloader": "Kaltura",
    "La7Downloader": "la7.it",
    "MelonDownloader": "MelonVOD",
    "MTVEmbeddedDownloader": "mtv",
    "NationalGeographicDownloader": "NationalGeographicTV",
    "NickDownloader": "nick.com",
    "NFLDownloader": "nfl.com",
    "OmnyDownloader": "Omnyfm",
    "OnetDownloader": "onet.tv",
    "PRXDownloader": "PRXSeries",
    "RadioCanadaConfigurationDownloader": "radiocanada",
    "RoyaDownloader": "RoyaLive",
    "RTVEDownloader": "rtve.es:television",
    "RTVSloDownloader": "rtvslo.si",
    "SinaHTML5Downloader": "Sina",
    "SinaLiveDownloader": "Sina",
    "TEDDownloader": "TedTalk",
    "ThePlatformBaseDownloader": "ThePlatform",
    "ThePlatformEmbeddedDownloader": "ThePlatform",
    "VimeoEmbeddedDownloader": "vimeo",
    "VKDownloader": "vk",
    "VoxDownloader": "VoxMedia",
    "WeatherDownloader": "TheWeatherChannel",
    "WikimediaDownloader": "wikimedia.org",
    "YoukuCOOPDownloader": "youku",
    "ZingDownloader": "zingmp3",
    "DRDownloader": "drtv",
}
VERIFIED_NATIVE = {
    "DouyinDownloader",
    "IesdouyinDownloader",
    "BilibiliDownloader",
}
VERIFIED_NATIVE_PARTIAL = {"QQDownloader"}

# CSV 里只标了 Disney/Apple；这些服务即使被 yt-dlp 识别，正片仍是 DRM。
DRM_PREFIXES = (
    "disney",
    "watchdisney",
    "netflix",
    "primevideo",
    "amazonprimevideo",
    "hulu",
    "hbomax",
    "peacock",
    "paramountplus",
    "appletv",
)
DRM_EXACT = {"apple", "max"}

CLASS_SUFFIXES = (
    "downloader",
    "base",
    "new",
    "live",
    "clip",
    "clips",
    "embed",
    "embedded",
    "configuration",
    "audio",
    "music",
    "movie",
    "bangumi",
    "international",
    "cool",
    "html5",
    "show",
    "shows",
    "sports",
    "coop",
    "alt",
    "video",
    "videos",
)

STATUS_ORDER = ["native", "native_partial", "ytdlp", "generic", "drm"]
STATUS_LABEL = {
    "native": "原生插件",
    "native_partial": "原生插件（部分）",
    "ytdlp": "yt-dlp（待验证）",
    "generic": "通用资源检测（未复刻）",
    "drm": "DRM（不支持）",
}


def norm(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", (value or "").lower())


def load_verification() -> tuple[dict[str, str], list[dict[str, str]]]:
    if not VERIFICATION.exists():
        return {}, []
    with VERIFICATION.open(encoding="utf-8", newline="") as f:
        rows = list(csv.DictReader(f))
    passed = {
        r.get("site", ""): (r.get("verified_at") or "")
        for r in rows
        if r.get("ok") == "yes" and r.get("site")
    }
    return passed, rows


def load_extractors() -> list[str]:
    return [
        line.strip()
        for line in EXTRACTORS.read_text(encoding="utf-8").splitlines()
        if line.strip() and "(CURRENTLY BROKEN)" not in line
    ]


def strip_suffix(value: str) -> str:
    value = norm(value)
    for suffix in CLASS_SUFFIXES:
        if len(value) > len(suffix) and value.endswith(suffix):
            value = value[: -len(suffix)]
    return value


def extractor_matches(row: dict[str, str], extractors: list[str]) -> list[str]:
    """严格匹配：只认归一化后的完全相等，避免 BBC→Bandcamp 这类子串误报。"""
    by_name: dict[str, list[str]] = {}
    for full in extractors:
        base = full.split(":")[0]
        key = norm(base)
        if len(key) >= 3:
            by_name.setdefault(key, []).append(full)

    tokens: set[str] = set()
    for value in (row.get("site", ""), row.get("class", "")):
        if not value:
            continue
        raw = norm(value)
        if len(raw) >= 3:
            tokens.add(raw)
        stripped = strip_suffix(value)
        if len(stripped) >= 3:
            tokens.add(stripped)


    candidates: list[str] = []
    for token in tokens:
        candidates.extend(by_name.get(token, []))
    return sorted(set(candidates))[:8]


def is_drm(row: dict[str, str]) -> bool:
    if row.get("drm") == "yes":
        return True
    site = norm(row.get("site", ""))
    cls = strip_suffix(row.get("class", ""))
    for value in (site, cls):
        if value in DRM_EXACT or value.startswith(DRM_PREFIXES):
            return True
    return False


def classify(
    row: dict[str, str],
    extractors: list[str],
    verified_sites: dict[str, str],
) -> dict[str, object]:
    cls = row.get("class", "")
    site = row.get("site", "")
    matches = extractor_matches(row, extractors)
    alias = EXTRACTOR_ALIASES.get(cls)
    if alias:
        alias_base = norm(alias)
        matches = sorted({
            full
            for full in extractors
            if norm(full.split(":")[0]) == alias_base
        })

    if cls in NATIVE:
        status = "native"
    elif cls in NATIVE_PARTIAL:
        status = "native_partial"
    elif is_drm(row):
        status = "drm"
    elif matches:
        # 必须有真实的 yt-dlp 提取器命中才算 yt-dlp 覆盖；仅凭矩阵标记
        # 会把 Letv、CBS 这类没有可用提取器的站点误报成“yt-dlp 可下”。
        status = "ytdlp"
    else:
        status = "generic"

    notes = (row.get("notes") or "").strip()
    sample_verified = site in verified_sites
    if sample_verified:
        stamp = verified_sites.get(site) or "已"
        note = f"{stamp} 样本解析通过"
        notes = f"{notes}；{note}" if notes else note
    if status == "drm" and "drm" not in notes.lower():
        notes = (notes + "；DRM 正片不支持" if notes else "DRM 正片不支持")
    if status == "native" and cls in NATIVE_NOTES:
        note = NATIVE_NOTES[cls]
        notes = f"{notes}；{note}" if notes else note
    if status == "native_partial" and cls in NATIVE_PARTIAL_NOTES:
        note = NATIVE_PARTIAL_NOTES[cls]
        notes = f"{notes}；{note}" if notes else note
    if status == "generic":
        reason = (
            "yt-dlp 无专用提取器（或提取器已失效），仅通用提取/UGE 兜底"
            if row.get("ytdlp") == "yes"
            else "未原生复刻，需通用资源检测/自定义集成验证"
        )
        notes = f"{notes}；{reason}" if notes else reason

    return {
        "site": site,
        "className": cls,
        "domains": [
            d.strip()
            for d in (row.get("domains") or "").split(";")
            if d.strip()
        ],
        "status": status,
        "statusLabel": STATUS_LABEL[status],
        "verified": (status == "native" and cls in VERIFIED_NATIVE)
        or (status == "native_partial" and cls in VERIFIED_NATIVE_PARTIAL)
        or sample_verified,
        "priority": row.get("priority") or "P1",
        "ytdlpExtractors": matches,
        "notes": notes,
    }


def md_escape(value: object) -> str:
    return str(value).replace("|", "\\|").replace("\n", " ")


def md_table(rows: list[dict[str, object]], include_method: bool = True) -> str:
    if include_method:
        head = "| 站点 | Downie 类 | 域名 | 状态 | 已验证 | 优先级 | 备注 |\n|---|---|---|---|---|---|---|\n"
    else:
        head = "| 站点 | Downie 类 | 状态 | 备注 |\n|---|---|---|---|\n"
    out = [head]
    for r in rows:
        domains = ", ".join(r["domains"][:3]) if r["domains"] else ""
        if include_method:
            out.append(
                "| {site} | {cls} | {domains} | {status} | {verified} | {priority} | {notes} |\n".format(
                    site=md_escape(r["site"]),
                    cls=md_escape(r["className"]),
                    domains=md_escape(domains),
                    status=md_escape(r["statusLabel"]),
                    verified="是" if r["verified"] else "否",
                    priority=md_escape(r["priority"]),
                    notes=md_escape(r["notes"]),
                )
            )
        else:
            out.append(
                "| {site} | {cls} | {status} | {notes} |\n".format(
                    site=md_escape(r["site"]),
                    cls=md_escape(r["className"]),
                    status=md_escape(r["statusLabel"]),
                    notes=md_escape(r["notes"]),
                )
            )
    return "".join(out)


def main() -> None:
    with MATRIX.open(encoding="utf-8", newline="") as f:
        rows = list(csv.DictReader(f))
    extractors = load_extractors()
    verified_sites, verification_rows = load_verification()
    coverage = [classify(r, extractors, verified_sites) for r in rows]
    coverage.sort(
        key=lambda r: (
            STATUS_ORDER.index(r["status"]),
            r["priority"],
            r["site"].lower(),
        )
    )

    # CSV：全量机器可读
    fields = [
        "site",
        "className",
        "domains",
        "status",
        "statusLabel",
        "verified",
        "priority",
        "ytdlpExtractors",
        "notes",
    ]
    with OUT_CSV.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fields, lineterminator="\n")
        writer.writeheader()
        for r in coverage:
            writer.writerow(
                {
                    **r,
                    "domains": ";".join(r["domains"]),
                    "ytdlpExtractors": ";".join(r["ytdlpExtractors"]),
                    "verified": "yes" if r["verified"] else "no",
                }
            )

    # JSON：应用内站点列表
    OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(
        json.dumps(
            {
                "generatedFrom": "Downie 4 v4.13.3 + yt-dlp 2026.07.04",
                "total": len(coverage),
                "counts": {
                    s: sum(1 for r in coverage if r["status"] == s)
                    for s in STATUS_ORDER
                },
                "sites": coverage,
            },
            ensure_ascii=False,
            indent=1,
        )
        + "\n",
        encoding="utf-8",
    )

    # Markdown：摘要 + 按状态分组的全量表
    counts = {s: sum(1 for r in coverage if r["status"] == s) for s in STATUS_ORDER}
    status_by_site = {r["site"]: r["statusLabel"] for r in coverage}
    top = [r for r in coverage if r["priority"] == "P0"]
    lines = [
        "# Downie 4 站点覆盖矩阵\n\n",
        f"- 基线：Downie 4 v4.13.3；yt-dlp latest（构建时下载；{len(extractors)} 个提取器）\n",
        f"- 总数：{len(coverage)} 个 Downie 下载器/站点变体\n",
        "- 生成：`python3 apps/desktop/tools/generate_site_coverage.py`\n\n",
        "## 统计\n\n",
        "| 状态 | 数量 | 含义 |\n|---|---:|---|\n",
        f"| 原生插件 | {counts['native']} | 我们自己的解析/下载实现 |\n",
        f"| 原生插件（部分） | {counts['native_partial']} | 原生实现只覆盖部分链接形态 |\n",
        f"| yt-dlp | {counts['ytdlp']} | 功能可用（由 yt-dlp 负责），但不是 Downie 代码复刻；仍需逐站验证 |\n",
        f"| 通用资源检测（未复刻） | {counts['generic']} | 没有原生/已知提取器，只能靠通用 HTML/WebView 嗅探；未逐站验证 |\n",
        f"| DRM（不支持） | {counts['drm']} | Downie 自身也拒绝的 DRM 正片 |\n\n",
        "> 重要：`yt-dlp` 不等于“原生复刻”。本表把“能下载”和“代码复刻”分开标注，避免把 yt-dlp 覆盖误报成已完成站点。\n\n",
        "## 怎么复验\n\n",
        "- 样本：`docs/data/site-samples.csv`（`site,url,note`）\n",
        "- 验证：`python3 apps/desktop/tools/verify_site_samples.py "
        "--samples docs/data/site-samples.csv --out docs/site-verification.csv --ytdlp <latest yt-dlp>`\n",
        "- 该脚本只验证 **yt-dlp 路径**；Bilibili、抖音、TikTok、Weibo 等原生插件站点"
        "必须在 App 内做真实下载回归，yt-dlp 失败不代表 App 不支持。\n",
        "- 失败先分类：样本失效、需要登录、地区限制、DRM、yt-dlp 真解析失败。"
        "只有最后一类才需要补原生插件或 UGE 规则。\n",
        "- 最近一次 P0 实测结论：`docs/site-verification-report-2026-10-31.md`\n\n",
        "## 最近样本验证\n\n",
        "来源：`docs/site-verification.csv`（`tools/verify_site_samples.py` 生成）。"
        "失败不等于站点不支持，需区分样本失效、地区限制、登录/风控和引擎缺陷。\n\n",
        f"共 {len(verification_rows)} 个样本，通过 "
        f"{sum(1 for r in verification_rows if r.get('ok') == 'yes')} 个。\n\n",
        "| 站点 | 覆盖状态 | 结果 | 详情/错误 | 耗时 |\n|---|---|---|---|---:|\n",
        *[
            "| {site} | {status} | {ok} | {detail} | {secs}s |\n".format(
                site=md_escape(r.get("site", "")),
                status=md_escape(
                    r.get("coverage_status")
                    or status_by_site.get(r.get("site", ""), "")
                ),
                ok="通过" if r.get("ok") == "yes" else "失败",
                detail=md_escape(
                    (r.get("detail") or r.get("error") or "").replace("|", "/")[:180]
                ),
                secs=md_escape(r.get("seconds", "")),
            )
            for r in verification_rows
        ],
        "> 说明：失败不等于站点不支持。原生插件站点（抖音/B站/TikTok/微博）"
        "走 App 内插件，yt-dlp 直跑结果仅供参考；需要登录/地区限制/DRM 的站点"
        "即使 Downie 也依赖账号或地区。\n\n",
        "\n## P0 站点（35 个）\n\n",
        md_table(top),
        "\n## 已原生复刻\n\n",
        md_table([r for r in coverage if r["status"] == "native"]),
        *(
            [
                "\n## 原生部分支持\n\n",
                md_table([r for r in coverage if r["status"] == "native_partial"]),
            ]
            if counts["native_partial"]
            else []
        ),
        "\n## yt-dlp 功能覆盖（代码未复刻，待逐站验证）\n\n",
        md_table([r for r in coverage if r["status"] == "ytdlp"]),
        "\n## 通用资源检测/未复刻（需逐站验证）\n\n",
        md_table([r for r in coverage if r["status"] == "generic"]),
        "\n## DRM（不支持）\n\n",
        md_table([r for r in coverage if r["status"] == "drm"]),
        "\n## 说明\n\n",
        "- 786 个类是 Downie 的下载器/变体数量，不完全等于 786 个独立站点；其中有基类、直播/音频/番剧等变体。\n",
        "- `yt-dlp` 覆盖来自 Downie 矩阵的启发式标注 + 当前 yt-dlp 提取器名/域名匹配，实际能否下载必须以样本链接测试为准。\n",
        "- 通用资源检测是兜底，不是逐站复刻；失败率需要按站点记录后再决定是否写原生插件。\n",
    ]
    OUT_MD.write_text("".join(lines), encoding="utf-8")

    print(
        f"wrote {OUT_CSV.relative_to(ROOT)} ({len(coverage)} rows), "
        f"{OUT_MD.relative_to(ROOT)}, {OUT_JSON.relative_to(ROOT)}"
    )
    print("counts:", counts)


if __name__ == "__main__":
    main()
