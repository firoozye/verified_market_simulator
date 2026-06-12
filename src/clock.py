from dataclasses import dataclass
from datetime import datetime, timedelta


@dataclass(frozen=True, slots=True)
class Clock:
    time: datetime

    def now(self) -> datetime:
        return self.time

    
