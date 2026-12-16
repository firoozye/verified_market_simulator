Require Export proofs.ListBook.
Require Export proofs.MarketBookProofs.

Module OrderMap := ListBook.OrderMap.
Module OrderMapFacts := ListBook.OrderMapFacts.
Module PriceMap := ListBook.PriceMap.
Module PriceMapFacts := MarketBookProofs.PriceMapFacts.

Notation order_queue := ListBook.order_queue.
Notation price_level := ListBook.price_level.
Notation total_volume := ListBook.total_volume.
Notation queue_rev := ListBook.queue_rev.
Notation t := ListBook.t.
Notation orders := ListBook.orders.
Notation bids := ListBook.bids.
Notation asks := ListBook.asks.
Notation empty := ListBook.empty.
Notation get_next_queue_position := ListBook.get_next_queue_position.
Notation filter_and_shift := ListBook.filter_and_shift.
Notation empty_queue := ListBook.empty_queue.
Notation queue_is_empty := ListBook.queue_is_empty.
Notation enqueue := ListBook.enqueue.
Notation cancel_queue := ListBook.cancel_queue.
Notation apply_queue_reduction := ListBook.apply_queue_reduction.
Notation get_target_order_details := ListBook.get_target_order_details.
Notation reduce_liquidity := ListBook.reduce_liquidity.
Notation process_initial_order := ListBook.process_initial_order.
Notation process_message := ListBook.process_message.
Notation take_n := ListBook.take_n.
Notation combine_levels := ListBook.combine_levels.
Notation get_top_n_levels := ListBook.get_top_n_levels.
Notation queue_volume := MarketBookProofs.queue_volume.
Notation filter_and_shift_spec := MarketBookProofs.filter_and_shift_spec.
Notation filter_and_shift_equiv := MarketBookProofs.filter_and_shift_equiv.
Notation ValidQueue := MarketBookProofs.ValidQueue.
