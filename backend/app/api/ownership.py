"""Anonymous browser credentials. Only the token hash is stored with a URL."""
from hashlib import sha256
import re
import secrets
from urllib.parse import urlsplit

from fastapi import APIRouter, HTTPException, Request, Response

from app.core.config import settings

router = APIRouter(tags=["session"])


def cookie_name() -> str:
    return "__Host-urlshortener_owner" if settings.owner_cookie_secure else "urlshortener_owner"


def owner_hash(request: Request) -> str | None:
    token = request.cookies.get(cookie_name(), "")
    if not re.fullmatch(r"[A-Za-z0-9_-]{43}", token):
        return None
    return sha256(token.encode("ascii")).hexdigest()


def require_owner(request: Request) -> str:
    owner = owner_hash(request)
    if owner is None:
        raise HTTPException(401, "Enable cookies and initialize an anonymous session", headers={"Cache-Control": "no-store"})
    return owner


def verify_write_origin(request: Request) -> None:
    # SameSite does not isolate sibling subdomains on the shared Cloudflare zone.
    origin = request.headers.get("origin")
    base = urlsplit(settings.BASE_URL)
    allowed = {*settings.cors_origin_list, f"{base.scheme}://{base.netloc}"}
    if origin is not None and origin not in allowed:
        raise HTTPException(403, "Origin is not allowed", headers={"Cache-Control": "no-store"})


@router.post("/api/session", status_code=204)
def initialize_session(request: Request, response: Response):
    verify_write_origin(request)
    token = request.cookies.get(cookie_name()) if owner_hash(request) else secrets.token_urlsafe(32)
    response.set_cookie(
        cookie_name(), token, max_age=settings.owner_cookie_max_age_seconds,
        secure=settings.owner_cookie_secure, httponly=True, samesite="lax", path="/",
    )
    response.headers["Cache-Control"] = "no-store"
