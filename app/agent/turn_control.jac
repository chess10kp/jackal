"""Cancellation shared by turns and jobs; only turns take steering."""

obj TurnCancel {
    has turn_id: str = "",
        cancelled: bool = False,
        reason: str = "user",
        steer: any = None;
}
