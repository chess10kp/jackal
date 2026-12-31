"""Run the Jackal loop over a private JSON-lines pipe inside the experiment sandbox."""

import json;
import sys;

obj PipeTransport(Transport) {
    override def stream(
        messages: list[dict[str, any]], tool_defs: list[dict[str, any]]
    ) -> Iterator[dict[str, any]];
}

def read_packet -> dict[str, any];
def run_branch;

with entry:__main__ {
    run_branch();
}
