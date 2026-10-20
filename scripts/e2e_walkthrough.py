"""计划 D · Task D6 端到端走查脚本。

对照计划 C10 的 5 条端到端流程 + 计划 D 的主题/语言/横屏/删除核查点，
用真实 HTTP 请求打一份临时数据目录的完整实例（APP_DATA_DIR 指向 tmp，不碰真实 data/）。

用法：.venv/bin/python scripts/e2e_walkthrough.py
退出码：全部通过 0，任一失败 1。
"""
import io
import json
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import httpx
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
PORT = 8123
BASE = f"http://127.0.0.1:{PORT}"

_passed: list[str] = []
_failed: list[str] = []


def check(name: str, cond: bool, evidence: str = "") -> None:
    (_passed if cond else _failed).append(name)
    print(f"{'✅' if cond else '❌'} {name}" + (f" —— {evidence}" if evidence else ""))


def make_png(w: int = 640, h: int = 480, seed: int = 0) -> bytes:
    rng = np.random.default_rng(seed)
    arr = (rng.random((h, w, 3)) * 255).astype(np.uint8)
    buf = io.BytesIO()
    Image.fromarray(arr).save(buf, "PNG")
    return buf.getvalue()


def identity_cube(size: int = 17) -> bytes:
    lines = ["TITLE \"identity\"", f"LUT_3D_SIZE {size}",
             "DOMAIN_MIN 0.0 0.0 0.0", "DOMAIN_MAX 1.0 1.0 1.0"]
    for b in range(size):
        for g in range(size):
            for r in range(size):
                lines.append(f"{r / (size - 1):.6f} {g / (size - 1):.6f} {b / (size - 1):.6f}")
    return ("\n".join(lines) + "\n").encode()


def wait_up(timeout: float = 25) -> bool:
    t0 = time.time()
    while time.time() - t0 < timeout:
        try:
            if httpx.get(f"{BASE}/api/films", timeout=2).status_code == 200:
                return True
        except httpx.TransportError:
            time.sleep(0.3)
    return False


def main() -> int:
    tmp = tempfile.TemporaryDirectory(prefix="filmcam-e2e-")
    env = dict(**__import__("os").environ, APP_DATA_DIR=tmp.name)
    server = subprocess.Popen(
        [sys.executable, "-m", "uvicorn", "app.main:app", "--port", str(PORT)],
        cwd=ROOT, env=env,
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    try:
        if not wait_up():
            check("服务启动", False, "uvicorn 25 秒未就绪")
            return 1
        check("服务启动（临时数据目录冷启动 + 种子播种）", True, tmp.name)
        c = httpx.Client(base_url=BASE, timeout=30)

        # ---- 静态站与安全基线（计划 A 修正 #7 / 禁缓存修复） ----
        r = c.get("/")
        check("静态站首页可访问", r.status_code == 200)
        check("静态站禁启发式缓存", "no-cache" in r.headers.get("Cache-Control", ""),
              r.headers.get("Cache-Control", ""))
        check("数据库不可经 HTTP 访问（/media/app.db）", c.get("/media/app.db").status_code == 404)
        check("LUT 目录不挂载（/media/luts/…）",
              c.get("/media/luts/nuanyang400.cube").status_code == 404)

        # ---- 走查 1：普通模式（晴日 100 拍一张 + 随手记文字 + 相册图文） ----
        films = {f["id"]: f for f in c.get("/api/films").json()}
        check("内置 3 款原创胶卷播种", {"nuanyang400", "qingri100", "moji400"} <= set(films),
              ", ".join(f["name"] for f in films.values()))
        r = c.post("/api/photos",
                   files={"file": ("a.png", make_png(seed=1), "image/png")},
                   data={"film_id": "qingri100"})
        p1 = r.json()
        check("普通模式拍照（晴日 100 调色落盘）", r.status_code == 200 and p1.get("rendered_url"),
              f"render_status={p1.get('render_status')}")
        r = c.post("/api/photos",
                   files={"file": ("b.png", make_png(480, 640, 2), "image/png")},
                   data={"film_id": "qingri100"})
        p2 = r.json()
        check("竖拍识别 portrait", p2.get("orientation") == "portrait")
        r = c.patch(f"/api/photos/{p2['id']}/note", json={"note": "测试"})
        check("随拍随记文字写入", r.status_code == 200 and r.json().get("note") == "测试")
        r = c.get("/api/photos", params={"group_by": "day"})
        days = r.json().get("days", [])
        today_photos = days[0]["photos"] if days else []
        check("相册按天分组且图文可见",
              bool(days) and any(p.get("note") == "测试" for p in today_photos),
              f"{len(days)} 天 / 今天 {len(today_photos)} 张")
        r = c.get(f"/api/photos/{p1['id']}")
        check("缩略图惰性生成（thumb_url）", bool(r.json().get("thumb_url")),
              r.json().get("thumb_url") or "")

        # ---- 走查 2：胶片模式全流程（暖阳 400 随手记 → 过片 → 冲洗 → 拉卷） ----
        r = c.post("/api/rolls", json={"film_id": "nuanyang400", "half_mode": "note"})
        roll = r.json()
        rid = roll["id"]
        check("装入相机（暖阳 400 · 随手记）", r.status_code == 201 and roll["status"] == "shooting",
              roll["display"])
        frame_ids = []
        for i in range(3):
            r = c.post(f"/api/rolls/{rid}/shoot",
                       files={"file": (f"f{i}.png", make_png(seed=10 + i), "image/png")})
            check(f"拍第 {i + 1} 张", r.status_code == 201, r.json().get("display", ""))
            frame_ids.append(r.json()["frame_id"])
            r = c.post(f"/api/rolls/{rid}/advance")
            if i < 2:
                check(f"过片 {i + 1}", r.status_code == 200 and not r.json()["roll_full"],
                      r.json().get("display", ""))
        r = c.patch(f"/api/frames/{frame_ids[0]}/note", json={"note": "这一刻"})
        check("随手记帧写文字", r.status_code == 200 and r.json().get("note") == "这一刻",
              f"note_status={r.json().get('note_status')}")
        # 决策 #30：拍摄中所有入口不暴露照片
        d = c.get(f"/api/rolls/{rid}").json()
        check("拍摄中底片严格隐藏（详情页无 URL）",
              all(f["photo_url"] is None for f in d["frames"]))
        pv = c.get(f"/api/rolls/{rid}/preview")
        check("「提前看底片」主动入口可用且仅它可见原图",
              pv.status_code == 200 and all(f["photo_url"] for f in pv.json()["frames"]))
        # 冲洗：确认弹窗数据（张数/空白/未写文字）前端取自详情，这里核对后端数据源
        blanks = sum(1 for f in d["frames"] if f["note_status"] == "blank")
        check("冲洗确认统计可算（张数/空白半格/未写文字）",
              d["shot_count"] == 3 and blanks == 2, f"3 张 / 未写 {blanks} 条")
        r = c.post(f"/api/rolls/{rid}/develop")
        task_id = r.json()["task_id"]
        check("冲洗任务入库", r.status_code == 200 and task_id is not None)
        task = {}
        for _ in range(120):
            task = c.get(f"/api/tasks/{task_id}").json()
            if task["status"] in ("done", "failed"):
                break
            time.sleep(0.5)
        check("冲扫进度到 100%（真实处理无人工延时）",
              task["status"] == "done" and task["total"] == 3 and task["failed_count"] == 0,
              json.dumps(task, ensure_ascii=False))
        d = c.get(f"/api/rolls/{rid}").json()
        check("拉卷页数据：3 帧有序号 + 成片 URL + 文字保留",
              d["status"] == "developed"
              and [f["seq"] for f in d["frames"]] == [1, 2, 3]
              and all(f["rendered_url"] for f in d["frames"])
              and d["frames"][0]["note"] == "这一刻")

        # ---- 走查 3：胶卷架（继续拍摄 / 新卷片头 / 导入真实胶卷） ----
        r = c.post("/api/rolls", json={"film_id": "qingri100", "half_mode": "full"})
        rid2 = r.json()["id"]
        c.post(f"/api/rolls/{rid2}/shoot",
               files={"file": ("x.png", make_png(seed=20), "image/png")})
        rolls = c.get("/api/rolls").json()["rolls"]
        shooting = [x for x in rolls if x["status"] == "shooting"]
        check("胶卷架列出拍摄中卷（前端点按 = 继续拍摄）",
              any(x["id"] == rid2 for x in shooting),
              f"拍摄中 {len(shooting)} 卷 / 共 {len(rolls)} 卷")
        r = c.post("/api/rolls/import",
                   files=[("files", ("p1.png", make_png(seed=21), "image/png")),
                          ("files", ("p2.png", make_png(seed=22), "image/png"))],
                   data={"name": "导入测试卷", "camera": "测试机身"})
        imp = r.json()
        check("导入真实胶卷（导入即封卷、不调色）",
              r.status_code == 201 and imp["kind"] == "imported" and imp["status"] == "developed")
        d = c.get(f"/api/rolls/{imp['id']}").json()
        check("导入卷拉卷序号 1·2 且可见原图",
              [f["seq"] for f in d["frames"]] == [1, 2]
              and all(f["photo_url"] for f in d["frames"]))

        # ---- 走查 4：相册（时间流 / 换滤镜还原 / 旅行归入 / 地图） ----
        r = c.post(f"/api/photos/{p1['id']}/film", json={"film_id": "moji400"})
        changed = r.json()
        r2 = c.post(f"/api/photos/{p1['id']}/film", json={"film_id": None})
        check("详情换滤镜即时生效且可还原（非破坏性，决策 #8）",
              r.status_code == 200 and r2.status_code == 200
              and changed.get("film_id") == "moji400" and r2.json().get("film_id") is None)
        r = c.post(f"/api/photos/{p1['id']}/film", json={"film_id": None})  # 最终保持无滤镜
        r = c.post("/api/trips", json={"name": "测试之旅"})
        trip = r.json()
        c.post(f"/api/trips/{trip['id']}/assign", json={"photo_ids": [p1["id"]]})
        t = c.get(f"/api/trips/{trip['id']}").json()
        check("新建旅行并归入照片", any(p["id"] == p1["id"] for p in t.get("photos", [])),
              trip.get("name", ""))
        geo = c.get("/api/photos/geo").json()
        check("地图页数据接口可用（points 结构）", isinstance(geo.get("points"), list),
              f"{len(geo.get('points', []))} 个定位点（本批照片无 GPS，预期为空）")

        # ---- 走查 5：自定义 .cube（恒等 →「我的」分组；非法 LUT 严格拒绝） ----
        r = c.post("/api/films/custom",
                   files={"file": ("identity.cube", identity_cube(), "application/octet-stream")},
                   data={"name": "恒等测试卷", "mode": "direct"})
        custom = r.json()
        check("上传恒等 .cube 入库", r.status_code == 201 and custom["kind"] == "custom",
              custom.get("id", ""))
        films2 = c.get("/api/films").json()
        check("「我的」分组出现且与滤镜选择器同源（GET /api/films）",
              any(f["id"] == custom["id"] for f in films2))
        bad = c.post("/api/films/custom",
                     files={"file": ("bad.cube", b"LUT_1D_SIZE 4\n0 0 0\n1 1 1\n", "text/plain")},
                     data={"name": "坏卷"})
        check("1D LUT 严格拒绝且中文原因", bad.status_code == 400 and "无法解析" in bad.json()["detail"])

        # ---- 计划 D 增量：删除照片（决策 #24） ----
        r = c.delete(f"/api/photos/{p2['id']}")
        gone = c.get(f"/api/photos/{p2['id']}")
        check("删除照片（原图+成片回收语义）", r.status_code == 200 and gone.status_code == 404)
        check("删除 404 语义", c.delete("/api/photos/999999").status_code == 404)

        # ---- 计划 D 前端核查：i18n 五语言 key 对齐 ----
        # 字典允许多个 key 同行：先抹掉字符串字面量（值里可能含 ASCII 冒号），再全局取 key
        # 单双引号都要抹：en.js 等存在 'Flash: Auto' 这类单引号值，不抹会把值里的词误当 key
        def extract_keys(text: str) -> set[str]:
            stripped = re.sub(r'"(?:[^"\\]|\\.)*"', '""', text)
            stripped = re.sub(r"'(?:[^'\\]|\\.)*'", "''", stripped)
            return set(re.findall(r"([A-Za-z0-9_]+)\s*:", stripped))

        loc_dir = ROOT / "app/static/js/locales"
        keysets = {}
        for code in ("zhCN", "zhTW", "en", "ja", "ko"):
            text = (loc_dir / f"{code}.js").read_text(encoding="utf-8")
            keysets[code] = extract_keys(text)
        base = keysets["zhCN"]
        missing = {k: sorted(base - v) for k, v in keysets.items() if base - v}
        extra = {k: sorted(v - base) for k, v in keysets.items() if v - base}
        check("五语言字典 key 完全对齐（英文兜底外的零漏译）",
              not missing and not extra,
              f"各 {len(base)} key" if not (missing or extra) else f"missing={missing} extra={extra}")

        # ---- 计划 D 前端核查：主题 / 横屏 / 动效 / 音效 / 删除弹窗 接线 ----
        def has(path: str, *needles: str) -> bool:
            text = (ROOT / path).read_text(encoding="utf-8")
            return all(n in text for n in needles)

        check("主题三态 + 跟随系统 + 自定义强调色",
              has("app/static/js/theme.js", "prefers-color-scheme", "darkroom", "--user-accent")
              and has("app/static/css/theme.css", '[data-theme="darkroom"]', "--accent"))
        check("横屏适配（拍摄页底栏转侧边 + safe-area）",
              has("app/static/css/camera.css", "orientation: landscape", "shoot-page",
                  "safe-area-inset"))
        check("动效（页面过渡 + 齿孔走格）",
              has("app/static/css/theme.css", "pageIn", "stripTravel"))
        check("音效模块（快门/棘轮/成功）",
              has("app/static/js/sound.js", "shutter", "ratchet", "success"))
        check("Web 删除仅处理本地照片，不误称会删除系统相册",
              has("app/static/js/pages/album.js", "deleteConfirm", "api.deletePhoto")
              and not has("app/static/js/pages/album.js", "deleteAlsoSystem"))
        check("冲洗确认弹窗列出统计文案",
              has("app/static/js/pages/film.js", "developWarn", "developStatBlank", "developStatNote"))
        check("「提前看底片」前端确认入口",
              has("app/static/js/pages/shelf.js", "preview") or
              has("app/static/js/pages/strip.js", "preview"))

        print(f"\n===== 走查结果：{len(_passed)} 通过 / {len(_failed)} 失败 =====")
        for name in _failed:
            print(f"  失败: {name}")
        return 0 if not _failed else 1
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()
        tmp.cleanup()


if __name__ == "__main__":
    sys.exit(main())
