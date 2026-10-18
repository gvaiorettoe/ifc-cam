"""胶卷拍摄状态机（纯逻辑，不碰 IO/DB）。规则见决策 #29 / spec §5.2 / §5.3。

半格三模式（装卷预设，格间可切换）：
- full 整格：一张照片一个画格
- twin 双影：两张照片拼一个画格，拍完 A 必须拍 B
- note 随手记：一张照片配文字；文字不阻塞过片，封卷前可补写，
  封卷后追加存 archive_note（不改原 note）
"""
from dataclasses import dataclass

FULL = "full"      # 整格
TWIN = "twin"      # 双影（一张底片两个半格照片）
NOTE = "note"      # 随手记（一半照片一半文字）


class RollError(Exception):
    """业务规则冲突，API 层转成 HTTP 409。"""


@dataclass
class RollState:
    capacity: int = 36
    half_mode: str = "full"        # "full" | "twin" | "note"
    shot_count: int = 0
    current_seq: int = 1
    current_slot: str = "A"
    pending_advance: bool = False   # 已拍未过片
    last_frame: dict | None = None  # 最近一次 shoot 产出的 frame（DB 行格式）
    closed: bool = False            # 已冲洗封卷

    @property
    def display(self) -> str:
        base = f"第 {min(self.current_seq, self.capacity)} 格"
        if self.half_mode == TWIN or self.current_slot == "B":
            base += f"·{self.current_slot}"
        return base

    @property
    def full(self) -> bool:
        return self.current_seq > self.capacity


def _check_open(state: RollState) -> None:
    if state.closed:
        raise RollError("胶卷已封卷")


def shoot(state: RollState) -> dict:
    """按快门。返回新 frame 记录（id/photo_id 由调用方补）。
    调用方必须在照片成功落库后才调用本函数（shot_count 语义，技术修正 #8）。"""
    _check_open(state)
    if state.pending_advance:
        raise RollError("未过片：请先拨动过片扳手")
    if state.current_seq > state.capacity:
        raise RollError("胶卷已拍满")
    if state.half_mode == TWIN:
        frame = {"seq": state.current_seq, "half_slot": state.current_slot,
                 "half_type": TWIN, "note": None, "note_status": "blank"}
    elif state.half_mode == NOTE:
        frame = {"seq": state.current_seq, "half_slot": "A",
                 "half_type": NOTE, "note": None, "note_status": "blank"}
    else:
        frame = {"seq": state.current_seq, "half_slot": None,
                 "half_type": FULL, "note": None, "note_status": "blank"}
    state.shot_count += 1
    state.pending_advance = True
    state.last_frame = frame
    return frame


def advance(state: RollState) -> str:
    """过片。返回行程 "full"（整格）或 "half"（半格），供前端齿孔动画用。"""
    _check_open(state)
    if not state.pending_advance:
        raise RollError("尚未拍摄，无需过片")
    f = state.last_frame or {}
    if f.get("half_type") == TWIN and f.get("half_slot") == "A":
        travel = "half"
        state.current_slot = "B"            # 12A → 12B
    elif f.get("half_slot") == "B":
        travel = "half"
        state.current_seq += 1              # 12B → 13A
        state.current_slot = "A"
    else:
        travel = "full"                     # 整格 / 随手记
        state.current_seq += 1
        state.current_slot = "A"
    state.pending_advance = False
    return travel


def set_mode(state: RollState, mode: str) -> None:
    """切换半格模式。仅允许在两张之间（未过片且不在双影 B 格）。"""
    _check_open(state)
    if mode not in (FULL, TWIN, NOTE):
        raise RollError(f"未知半格模式: {mode}")
    if state.pending_advance:
        raise RollError("请先过片再切换模式")
    if state.current_slot == "B":
        raise RollError("双影第二格未拍完，不能切换模式")
    state.half_mode = mode


def set_note(state: RollState, frame: dict, text: str) -> dict:
    """封卷前写/补写/清空随手记文字。空文本 = 暂存空白。"""
    _check_open(state)
    if frame.get("half_type") != NOTE:
        raise RollError("只有随手记画格可以记录文字")
    clean = (text or "").strip()
    frame["note"] = clean or None
    frame["note_status"] = "written" if clean else "blank"
    return frame


def set_archive_note(state: RollState, frame: dict, text: str) -> dict:
    """封卷后追加档案备注：写 archive_note，原 note 与成片不动。"""
    if not state.closed:
        raise RollError("未封卷：请直接修改文字")
    if frame.get("half_type") != NOTE:
        raise RollError("只有随手记画格可以记录文字")
    frame["archive_note"] = (text or "").strip() or None
    return frame
