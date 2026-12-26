"""Cancellation shared by model turns and jobs. Only foreground turns consume steering input."""

obj TurnCancel {
    has turn_id: str = "",
        cancelled: bool = False,
        reason: str = "user",
        steer: any = None;
}
