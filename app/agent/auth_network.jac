"""OAuth stubs that leave HTTP work to the runtime loop."""

def oauth_refresh_credentials(provider_id: str, credentials: dict[str, any]) -> dict[str, any];
def oauth_start_login(provider_id: str) -> dict[str, any];
