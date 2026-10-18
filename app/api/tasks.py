from fastapi import APIRouter, HTTPException, Request

from app.store.db import get_develop_task

router = APIRouter()


@router.get("/api/tasks/{task_id}")
def get_task(request: Request, task_id: str):
    task = get_develop_task(request.app.state.db, task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="task not found")
    return task
