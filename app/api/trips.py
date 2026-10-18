from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel

from app.store.db import (
    get_trip, insert_trip, list_photos, list_trips, trip_photo_count,
    update_photo_trip,
)

router = APIRouter()


class TripBody(BaseModel):
    name: str
    start_date: str | None = None
    end_date: str | None = None


class AssignBody(BaseModel):
    photo_ids: list[int]
    remove: bool = False


@router.post("/api/trips", status_code=201)
def create_trip(request: Request, body: TripBody):
    tid = insert_trip(request.app.state.db, {
        "name": body.name, "start_date": body.start_date,
        "end_date": body.end_date, "cover_photo_id": None,
        "created_by": "manual",
    })
    return get_trip(request.app.state.db, tid)


@router.get("/api/trips")
def trips_index(request: Request):
    conn = request.app.state.db
    return {"trips": [
        {**t, "photo_count": trip_photo_count(conn, t["id"])} for t in list_trips(conn)
    ]}


# 注意：suggest 必须声明在 /api/trips/{trip_id} 之前，
# 否则 "suggest" 会被 int 路径参数吃掉（422）
@router.get("/api/trips/suggest")
def suggest(request: Request):
    """占位级智能建议（决策 #6）：近 30 天、同地点、≥3 张、未归组。"""
    conn = request.app.state.db
    rows = conn.execute(
        "SELECT * FROM photos WHERE location_name IS NOT NULL "
        "AND trip_id IS NULL AND created_at >= datetime('now', '-30 day') "
        # 决策 #30：拍摄中卷的照片不参与旅拍建议
        "AND id NOT IN (SELECT f.photo_id FROM frames f JOIN rolls r ON f.roll_id = r.id "
        "WHERE r.status = 'shooting' AND f.photo_id IS NOT NULL)"
    ).fetchall()
    by_loc: dict[str, list] = {}
    for r in rows:
        by_loc.setdefault(r["location_name"], []).append(dict(r))
    out = []
    for loc, ps in by_loc.items():
        if len(ps) >= 3:
            dates = sorted(p["created_at"][:10] for p in ps)
            out.append({"name": f"{loc}之行", "location_name": loc,
                        "start_date": dates[0], "end_date": dates[-1],
                        "photo_count": len(ps)})
    return {"suggestions": out}


@router.get("/api/trips/{trip_id}")
def trip_detail(request: Request, trip_id: int):
    conn = request.app.state.db
    t = get_trip(conn, trip_id)
    if t is None:
        raise HTTPException(status_code=404, detail="trip not found")
    from app.api.photos import _photo_dict
    t["photos"] = [_photo_dict(p) for p in list_photos(conn, trip_id=trip_id)]
    return t


@router.post("/api/trips/{trip_id}/assign")
def assign(request: Request, trip_id: int, body: AssignBody):
    conn = request.app.state.db
    if get_trip(conn, trip_id) is None:
        raise HTTPException(status_code=404, detail="trip not found")
    for pid in body.photo_ids:
        update_photo_trip(conn, pid, None if body.remove else trip_id)
    return {"ok": True}
