"""Network-free OAuth login and token refresh stubs that defer HTTP work to the runtime loop with structured errors."""

def oauth_refresh_credentials(provider_id: str, credentials: dict[str, any]) -> dict[str, any];
def oauth_start_login(provider_id: str) -> dict[str, any];
