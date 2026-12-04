
from sqlalchemy import Column, DateTime, Index, Integer, String, func, UUID

from app.db.database import Base
import uuid


class Url(Base):
    __tablename__ = "urls"

    id = Column(UUID(as_uuid=True), primary_key=True, default=uuid.uuid4)

    original_url = Column(
        String(2048),
        nullable=False,
    )

    short_code = Column(
        String(32),
        unique=True,
        index=True,
        nullable=False,
    )

    click_count = Column(
        Integer,
        default=0,
        nullable=False,
    )

    created_at = Column(
        DateTime(timezone=True),
        server_default=func.now(),
        nullable=True,
    )

    expires_at = Column(
        DateTime(timezone=True),
        nullable=False,
    )

    # NULL belongs to legacy data; it is never visible in a browser's management list.
    owner_token_hash = Column(String(64), nullable=True)
    __table_args__ = (Index("ix_urls_owner_created_id", owner_token_hash, created_at.desc(), id.desc()),)
