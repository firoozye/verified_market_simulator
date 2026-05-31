from datetime import datetime, timedelta

class Clock:
    def __init__(self, initial: datetime):
        self.time: datetime = initial

    def now(self) -> datetime:
        return self.time

    def advance(self, delta: timedelta):
        self.time += delta
    