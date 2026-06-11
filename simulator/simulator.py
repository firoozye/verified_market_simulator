from datetime import datetime

from simulator.decorators import pure
from simulator.market import Market, MarketState
from simulator.algo_order_book import AlgoOrderBook
from simulator.models import Snapshot, PartialMessage, Message
from simulator.matching import MatchingEngine



class Simulator:
    @staticmethod
    @pure
    def process_snapshot(market: Market, _: datetime, snapshot: Snapshot) -> Market:   
        return Market(
            market_state=MarketState(
                algo_orders=market.market_state.algo_orders,
                algo_waiting_messages=market.market_state.algo_waiting_messages,
                latest_market_snapshot=snapshot,
            ),
            algo_latency=market.algo_latency,
            running=market.running,
        )
    
    @staticmethod
    @pure
    def schedule_algorithm_event(
        market: Market, events: list[PartialMessage], now: datetime
    ) -> "Market":
        return Market(
            market_state=MarketState(
                algo_orders=market.market_state.algo_orders,
                algo_waiting_messages=tuple(partial_message.to_message(now + market.algo_latency) for partial_message in events),
                latest_market_snapshot=market.market_state.latest_market_snapshot,
            ),
            algo_latency=market.algo_latency,
            running=market.running,
        )
    
    @staticmethod
    @pure
    def process_due_algorithm_events(market:Market, now: datetime) -> tuple["Market", list[int]]:
        remaining_messages: list[Message] = []
        current_algo_orders = market.market_state.algo_orders
        for message in market.market_state.algo_waiting_messages:
            if message.time <= now:
                current_algo_orders = current_algo_orders.add_new_message(message)
            else:
                remaining_messages.append(message)
       

        
        current_algo_orders, filled_orders, pnl = MatchingEngine.cross_with_market_snapshot(current_algo_orders, market.market_state.latest_market_snapshot)
        return tuple(
            Market(
                market_state=MarketState(
                    algo_orders=current_algo_orders,
                    algo_waiting_messages=tuple(remaining_messages),
                    latest_market_snapshot=market.market_state.latest_market_snapshot,
                ),
                algo_latency=market.algo_latency,
                running=market.running,
            ),
            filled_orders,
        )
