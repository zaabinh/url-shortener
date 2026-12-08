from fastapi import APIRouter, Depends, HTTPException, Path, Query, Request, Response, status
from sqlalchemy.orm import Session

from app.db.database import get_db
from app.schemas.url import UrlCreate, UrlResponse
from app.services import url_service
from app.api.ownership import owner_hash, require_owner, verify_write_origin

router = APIRouter(prefix="/api/urls", tags=["urls"])


@router.post(
    "", response_model=UrlResponse, status_code=status.HTTP_201_CREATED,
    responses={
        401: {"description": "Initialize a browser session and allow cookies first"},
        403: {"description": "Origin is not allowed"},
        409: {"description": "Short code already exists or database constraint conflict"},
        503: {"description": "Database unavailable or short code allocation exhausted"},
    },
)
def create_url(payload: UrlCreate, request: Request, response: Response, db: Session = Depends(get_db)):
    response.headers["Cache-Control"] = "no-store"
    verify_write_origin(request)
    owner = require_owner(request)
    try:
        return url_service.create_short_url(db, payload, owner)
    except url_service.ShortCodeTaken:
        raise HTTPException(
            status_code=409,
            detail="Public short code already exists",
            headers={"Cache-Control": "no-store"},
        ) from None


@router.get(
    "", response_model=list[UrlResponse],
    responses={503: {"description": "Database temporarily unavailable"}},
)
def list_urls(
    request: Request,
    response: Response,
    limit: int = Query(default=20, ge=1, le=100),
    offset: int = Query(default=0, ge=0),
    db: Session = Depends(get_db),
):
    response.headers["Cache-Control"] = "no-store"
    owner = owner_hash(request)
    return url_service.list_urls(db, owner, limit, offset) if owner else []


@router.delete(
    "/{short_code}", status_code=status.HTTP_204_NO_CONTENT,
    responses={
        404: {"description": "URL not found"},
        503: {"description": "Database temporarily unavailable"},
    },
)
def delete_url(request: Request, short_code: str = Path(min_length=1, max_length=32), db: Session = Depends(get_db)):
    verify_write_origin(request)
    owner = owner_hash(request)
    if not owner or not url_service.delete_url(db, short_code, owner):
        raise HTTPException(404, "URL not found", headers={"Cache-Control": "no-store"})
    return Response(status_code=204, headers={"Cache-Control": "no-store"})
