"""Deterministic memories from photo dates, places, albums and trips."""

import json
from collections import defaultdict
from datetime import datetime, timezone
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageFilter, ImageStat

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.photos import _photo_dict, _ensure_thumbnail
from app.store.db import list_photos

router = APIRouter()


class Sticker(BaseModel):
    emoji: str = Field(min_length=1, max_length=12)
    x: float = Field(ge=0, le=1)
    y: float = Field(ge=0, le=1)


class StickersBody(BaseModel):
    stickers: list[Sticker] = Field(max_length=20)


@lru_cache(maxsize=1024)
def _signature_for_path(path: Path) -> tuple[int, tuple[float, ...]] | None:
    """A small local perceptual fingerprint for finding similar looking frames."""
    try:
        with Image.open(path) as source:
            rgb = source.convert("RGB")
            pixels = rgb.resize((9, 8), Image.Resampling.BILINEAR).convert("L").tobytes()
            dhash = sum(1 << (row * 8 + col)
                        for row in range(8) for col in range(8)
                        if pixels[row * 9 + col] > pixels[row * 9 + col + 1])
            colors = rgb.resize((8, 8), Image.Resampling.BILINEAR).tobytes()
            mean = tuple(sum(colors[channel::3]) / (64 * 255) for channel in range(3))
            return dhash, mean
    except (OSError, ValueError):
        return None


def _visual_signature(data_dir: Path, photo: dict) -> tuple[int, tuple[float, ...]] | None:
    rel = photo["rendered_path"] or photo["file_path"]
    return _signature_for_path(data_dir / rel) if rel else None


@lru_cache(maxsize=2048)
def _quality_for_path(path: Path) -> float:
    """Lightweight local quality estimate; this does not claim to judge aesthetics."""
    try:
        with Image.open(path) as source:
            gray = source.convert("L")
            gray.thumbnail((160, 160))
            stats = ImageStat.Stat(gray)
            light = stats.mean[0]
            contrast = min(1.0, stats.stddev[0] / 55)
            edges = min(1.0, ImageStat.Stat(gray.filter(ImageFilter.FIND_EDGES)).stddev[0] / 32)
            exposure = max(0.0, 1.0 - abs(light - 128) / 128)
            return .45 * contrast + .4 * edges + .15 * exposure
    except (OSError, ValueError):
        return 0.0


def _highlight_score(data_dir: Path, photo: dict) -> float:
    rel = photo["rendered_path"] or photo["file_path"]
    quality = _quality_for_path(data_dir / rel) if rel else 0.0
    return (4.0 if photo["is_favorite"] else 0.0) + min(photo["view_count"], 12) * .22 + quality * 2


def _select_highlights(data_dir: Path, members: list[dict]) -> list[dict]:
    """Keep a small mix of favorites, viewed photos, and good under-seen frames."""
    ranked = sorted(members, key=lambda p: (_highlight_score(data_dir, p), p["created_at"], p["id"]),
                    reverse=True)
    if len(ranked) <= 12:
        return ranked
    signatures = {p["id"]: _visual_signature(data_dir, p) for p in ranked}
    selected = []
    for photo in ranked:
        if not any(_similar(signatures[photo["id"]], signatures[kept["id"]]) for kept in selected):
            selected.append(photo)
        if len(selected) == 9:
            break
    # A set of similar shots may have fewer than nine distinct frames.
    if len(selected) < 9:
        selected_ids = {p["id"] for p in selected}
        selected.extend(p for p in ranked if p["id"] not in selected_ids)
        selected = selected[:9]
    remaining = [p for p in members if p["id"] not in {item["id"] for item in selected}]
    underseen = sorted(remaining, key=lambda p: (
        p["view_count"], -_highlight_score(data_dir, p), p["id"]))
    selected.extend(underseen[:3])
    return selected


def _similar(a: tuple[int, tuple[float, ...]] | None,
             b: tuple[int, tuple[float, ...]] | None) -> bool:
    if a is None or b is None:
        return False
    shape_distance = (a[0] ^ b[0]).bit_count()
    color_distance = sum((x - y) ** 2 for x, y in zip(a[1], b[1])) ** .5
    return (shape_distance <= 18 and color_distance <= .28) or (
        shape_distance <= 8 and color_distance <= .40)


def _automatic_moments(data_dir: Path, photos: list[dict]) -> list[tuple[str, str, list[dict]]]:
    """Group nearby photos by place, time and approximate visual similarity."""
    dated = []
    for photo in photos:
        try:
            taken = datetime.fromisoformat(photo["created_at"])
        except (TypeError, ValueError):
            continue
        if taken.tzinfo is not None:
            taken = taken.astimezone(timezone.utc).replace(tzinfo=None)
        dated.append((taken, photo))
    dated.sort(key=lambda item: (item[0], item[1]["id"]))
    # Bound image reads when a library grows; older day/place memories remain available.
    dated = dated[-360:]
    signatures = {p["id"]: _visual_signature(data_dir, p) for _, p in dated}
    used: set[int] = set()
    moments = []
    for taken, seed in dated:
        if seed["id"] in used:
            continue
        place = (seed["location_name"] or "").strip().casefold()
        members = [seed]
        for other_taken, other in dated:
            if other["id"] == seed["id"] or other["id"] in used:
                continue
            hours = abs((other_taken - taken).total_seconds()) / 3600
            other_place = (other["location_name"] or "").strip().casefold()
            same_place = bool(place and place == other_place)
            if place and other_place and not same_place:
                continue
            if hours > (24 * 7 if same_place else 48):
                continue
            if _similar(signatures[seed["id"]], signatures[other["id"]]):
                members.append(other)
        if len(members) < 2:
            continue
        used.update(p["id"] for p in members)
        title = f"{seed['location_name'].strip()} · {taken:%Y-%m-%d}" if place else f"{taken:%Y-%m-%d}"
        moments.append((f"moment:{seed['id']}", title, members))
    return moments


def _collect(request: Request) -> list[dict]:
    conn = request.app.state.db
    today = datetime.now().astimezone().date()
    def was_taken_before_today(photo: dict) -> bool:
        try:
            taken = datetime.fromisoformat(photo["created_at"])
            return (taken.astimezone().date() if taken.tzinfo else taken.date()) < today
        except (TypeError, ValueError):
            return False
    photos = [p for p in list_photos(conn) if was_taken_before_today(p)]
    by_id = {p["id"]: p for p in photos}
    grouped: dict[str, dict] = {}

    def add(key: str, title: str, kind: str, members: list[dict]):
        if not members:
            return
        members = _select_highlights(request.app.state.settings.data_dir, members)
        cover = members[0]
        grouped[key] = {
            "id": key, "title": title, "kind": kind,
            "photo_count": len(members), "photo_ids": [p["id"] for p in members],
            "cover_url": _ensure_thumbnail(request, cover) or cover["rendered_path"] or cover["file_path"],
            "latest_at": cover["created_at"],
        }

    by_day: dict[str, list[dict]] = defaultdict(list)
    by_place: dict[str, list[dict]] = defaultdict(list)
    for p in photos:
        by_day[p["created_at"][:10]].append(p)
        if p["location_name"]:
            by_place[p["location_name"].strip()].append(p)
    for day, members in by_day.items():
        add(f"day:{day}", day, "day", members)
    for place, members in by_place.items():
        if len(members) >= 2:
            add(f"place:{place}", place, "place", members)
    for row in conn.execute("SELECT id, name FROM albums"):
        members = [by_id[r["photo_id"]] for r in conn.execute(
            "SELECT photo_id FROM album_photos WHERE album_id = ?", (row["id"],))
            if r["photo_id"] in by_id]
        add(f"album:{row['id']}", row["name"], "album", members)
    for row in conn.execute("SELECT id, name FROM trips"):
        add(f"trip:{row['id']}", row["name"], "trip",
            [p for p in photos if p["trip_id"] == row["id"]])

    for key, title, members in _automatic_moments(request.app.state.settings.data_dir, photos):
        add(key, title, "moment", members)

    for memory in grouped.values():
        row = conn.execute("SELECT stickers_json FROM memory_stickers WHERE memory_id = ?",
                           (memory["id"],)).fetchone()
        memory["stickers"] = json.loads(row["stickers_json"]) if row else []
    # Curated collections lead; every member is from before today.
    rank = {"album": 3, "trip": 3, "moment": 2, "day": 1, "place": 0}
    return sorted(grouped.values(), key=lambda m: (
        rank[m["kind"]],
        m["latest_at"], m["photo_count"], m["id"]), reverse=True)


@router.get("/api/memories")
def memories_index(request: Request):
    return {"memories": _collect(request)}


@router.get("/api/memories/{memory_id}")
def memory_detail(request: Request, memory_id: str):
    memory = next((m for m in _collect(request) if m["id"] == memory_id), None)
    if memory is None:
        raise HTTPException(status_code=404, detail="memory not found")
    visible = {p["id"]: p for p in list_photos(request.app.state.db)}
    memory["photos"] = [
        _photo_dict(visible[pid], _ensure_thumbnail(request, visible[pid]))
        for pid in memory["photo_ids"] if pid in visible
    ]
    return memory


@router.put("/api/memories/{memory_id}/stickers")
def save_memory_stickers(request: Request, memory_id: str, body: StickersBody):
    if not any(m["id"] == memory_id for m in _collect(request)):
        raise HTTPException(status_code=404, detail="memory not found")
    stickers = [item.model_dump() for item in body.stickers]
    conn = request.app.state.db
    conn.execute("INSERT INTO memory_stickers (memory_id, stickers_json) VALUES (?, ?) "
                 "ON CONFLICT(memory_id) DO UPDATE SET stickers_json = excluded.stickers_json",
                 (memory_id, json.dumps(stickers, ensure_ascii=False)))
    conn.commit()
    return {"stickers": stickers}
