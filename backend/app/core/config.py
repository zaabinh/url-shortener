from pathlib import Path
from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict

# Xác định đường dẫn tới file .env ở thư mục gốc của dự án
ENV_FILE = Path(__file__).resolve().parents[2] / ".env"


class Settings(BaseSettings):
    app_name: str = "URL Shortener API"

    DATABASE_URL: str
    BASE_URL: str = "http://127.0.0.1:8000"
    REDIS_URL: str
    cache_ttl_seconds: int = Field(default=3600, ge=0)
    owner_cookie_secure: bool = True
    owner_cookie_max_age_seconds: int = Field(default=180 * 24 * 3600, ge=60)

    # Danh sách các origin được phép cấu hình qua biến môi trường (phân cách bằng dấu phẩy)
    cors_origins: str = "http://localhost:3000,http://127.0.0.1:3000"
    short_code_length: int = Field(default=7, ge=1, le=32)

    @property
    def cors_origin_list(self) -> list[str]:
        """Tự động chuyển chuỗi cors_origins thành list các domain sạch."""
        return [
            origin.strip()
            for origin in self.cors_origins.split(",")
            if origin.strip()
        ]

    model_config = SettingsConfigDict(
        env_file=ENV_FILE,
        extra="allow",
    )

settings = Settings()
