from fastapi import APIRouter, Request

router = APIRouter()


@router.get("/api/films")
def list_films(request: Request):
    profiles = request.app.state.profiles
    return [
        {"id": p.id, "name": p.name, "iso": p.iso, "kind": p.kind, "description": p.description}
        for p in profiles.values()
    ]
