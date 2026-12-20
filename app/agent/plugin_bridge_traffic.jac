"""Absorbs plugin bridge traffic payloads into messages, entries, providers, shortcuts, and labels, and lists them."""

def _absorb_payload(bridge: any, payload: dict[str, any]);
def list_shortcuts(bridge: any | None) -> dict[str, any];
def list_labels(bridge: any | None) -> dict[str, any];
def drain_model_requests(bridge: any | None) -> dict[str, any];
def _absorb_pending_fake(bridge: any, h: FakePluginHost);
