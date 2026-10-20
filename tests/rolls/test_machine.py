import pytest

from app.rolls.machine import (
    FULL, NOTE, TWIN, RollError, RollState, advance, set_archive_note,
    set_mode, set_note, shoot,
)


def test_full_frame_cycle():
    s = RollState(half_mode="full")
    f = shoot(s)
    assert f == {"seq": 1, "half_slot": None, "half_type": FULL,
                 "note": None, "note_status": "blank"}
    assert s.shot_count == 1 and s.pending_advance and s.display == "第 1 格"
    assert advance(s) == "full"
    assert s.current_seq == 2 and not s.pending_advance


def test_shoot_blocked_until_advance():
    s = RollState()
    shoot(s)
    with pytest.raises(RollError, match="未过片"):
        shoot(s)


def test_advance_blocked_before_shoot():
    s = RollState()
    with pytest.raises(RollError, match="无需过片"):
        advance(s)


def test_note_mode_advance_without_writing():
    """随手记允许暂存空白：不写字也能过片（决策 #29）。"""
    s = RollState(half_mode="note")
    f = shoot(s)
    assert f["half_type"] == NOTE and f["note_status"] == "blank"
    assert advance(s) == "full"  # 不阻塞
    assert s.current_seq == 2


def test_note_write_and_rewrite_before_seal():
    s = RollState(half_mode="note")
    f = shoot(s)
    f = set_note(s, f, "  海边的下午  ")
    assert f["note"] == "海边的下午" and f["note_status"] == "written"
    f = set_note(s, f, "")  # 清空回到暂存空白
    assert f["note"] is None and f["note_status"] == "blank"


def test_note_locked_after_seal_archive_note_instead():
    s = RollState(half_mode="note", closed=True)
    f = {"seq": 1, "half_slot": "A", "half_type": NOTE,
         "note": "原文字", "note_status": "written"}
    with pytest.raises(RollError, match="封卷"):
        set_note(s, f, "改字")
    f = set_archive_note(s, f, "补记：那天风很大")
    assert f["archive_note"] == "补记：那天风很大"
    assert f["note"] == "原文字"  # 原成片文字不动


def test_twin_pair_note_belongs_to_a_only():
    s = RollState(half_mode="twin")
    first = shoot(s)
    assert set_note(s, first, "两张照片的旁注")["note"] == "两张照片的旁注"
    advance(s)
    second = shoot(s)
    with pytest.raises(RollError, match="B 张不能单独记录"):
        set_note(s, second, "只写第二张")
    with pytest.raises(RollError, match="B 张不能单独记录"):
        set_archive_note(RollState(closed=True), second, "只写第二张")
    full = {"half_type": FULL, "half_slot": None}
    with pytest.raises(RollError):
        set_note(s, full, "整格文字")


def test_twin_path_half_travels():
    s = RollState(half_mode="twin")
    fa = shoot(s)
    assert fa["half_type"] == TWIN and fa["half_slot"] == "A"
    assert advance(s) == "half"
    assert (s.current_seq, s.current_slot) == (1, "B")
    assert s.display == "第 1 格·B"
    fb = shoot(s)
    assert fb["half_type"] == TWIN and fb["half_slot"] == "B"
    assert advance(s) == "half"
    assert (s.current_seq, s.current_slot) == (2, "A")


def test_mode_switch_rules():
    s = RollState(half_mode="twin")
    shoot(s)
    with pytest.raises(RollError, match="过片"):
        set_mode(s, "note")  # 已拍未过片不能切
    advance(s)  # 到 B 格
    with pytest.raises(RollError, match="半格相机"):
        set_mode(s, "note")  # B 未拍完不能切
    shoot(s)
    advance(s)  # 完成这张底片
    set_mode(s, "note")  # 现在可以
    assert s.half_mode == "note"


def test_capacity_full_frame():
    s = RollState(capacity=2)
    shoot(s); advance(s)
    shoot(s); advance(s)
    assert s.full and s.current_seq == 3
    with pytest.raises(RollError, match="拍满"):
        shoot(s)


def test_twin_last_frame_b_still_shootable():
    """36A 拍完过片后仍可拍 36B；B 过片后即满（GPT 验收项）。"""
    s = RollState(capacity=1, half_mode="twin")
    shoot(s); advance(s)          # 1A 完，到 1B
    assert not s.full             # seq 仍 1，可拍 B
    shoot(s); advance(s)          # 1B 完
    assert s.full and s.shot_count == 2


def test_closed_roll_rejects_everything():
    s = RollState(closed=True)
    with pytest.raises(RollError, match="封卷"):
        shoot(s)
    with pytest.raises(RollError, match="封卷"):
        advance(s)
    with pytest.raises(RollError, match="封卷"):
        set_mode(s, "note")
