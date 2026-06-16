def usd_to_market_representation(x: float | int) -> int:
    return int(x * 10_000)


def market_representation_to_usd(x: int) -> float:
    return x / 10_000


def format_usd(val: float) -> str:
    return f"{'-' if val < 0 else ''}${abs(val):,.2f}"
