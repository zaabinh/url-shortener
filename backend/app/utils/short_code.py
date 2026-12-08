import random
import string
import secrets

SHORT_CODE_LENGTH = 7


def generate_public_code() -> str:
    return "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(8))

def generate_short_code(length: int = SHORT_CODE_LENGTH) -> str:
    """Sinh mã short_code ngẫu nhiên gồm các ký tự chữ và số với độ dài chuẩn."""
    characters = string.ascii_letters + string.digits
    return "".join(random.choice(characters) for _ in range(length))
