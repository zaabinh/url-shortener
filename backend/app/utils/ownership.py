from hashlib import sha256


def public_owner_id(owner_token_hash: str) -> str:
    # Domain separation keeps public namespaces distinct from credential hashes.
    return sha256(f"public-owner:{owner_token_hash}".encode("ascii")).hexdigest()[:32]
