from datetime import datetime, time
from zoneinfo import ZoneInfo


def usd_to_market_representation(x: float | int) -> int:
    return int(x * 10_000)


def market_representation_to_usd(x: int) -> float:
    return x / 10_000


def format_usd(val: float) -> str:
    return f"{'-' if val < 0 else ''}${abs(val):,.2f}"


def is_regular_trading_hours(dt: datetime) -> bool:
    dt_ny = dt.astimezone(ZoneInfo("America/New_York"))
    if dt_ny.weekday() >= 5:
        return False

    market_open = time(9, 30)
    market_close = time(16, 0)

    return market_open <= dt_ny.time() < market_close


def is_extended_trading_hours(dt: datetime) -> bool:
    dt_ny = dt.astimezone(ZoneInfo("America/New_York"))
    if dt_ny.weekday() >= 5:
        return False

    extended_open = time(4, 0)
    extended_close = time(20, 0)

    return extended_open <= dt_ny.time() < extended_close
