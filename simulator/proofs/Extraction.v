From Coq Require Export Extraction.
From Coq Require Export ExtrOcamlBasic.
From Coq Require Export ExtrOcamlZInt.
From Coq Require Export ExtrOcamlNatInt.

Require Import proofs.Models.
Require Import proofs.SizeAugmentedQueue.
Require Import proofs.MarketBook.
Require Import proofs.Provenance.

Extraction Language OCaml.




Extract Inductive Models.side => "Models.side" [ "Models.Buy" "Models.Sell" ].
Extract Inductive Models.event_type => "Models.event_type" [
  "Models.Unknown" "Models.Submit" "Models.Cancel" "Models.Delete"
  "Models.ExecuteVisible" "Models.ExecuteHidden" "Models.CrossTrade" "Models.TradingHalt"
].

Extract Inductive Models.order => "Models.order" [ "(fun (id, size, price) -> ({ Models.id = id; size = size; price = price } : Models.order))" ].
Extract Inlined Constant Models.id => "(fun (r : Models.order) -> r.id)".
Extract Inlined Constant Models.size => "(fun (r : Models.order) -> r.size)".
Extract Inlined Constant Models.price => "(fun (r : Models.order) -> r.price)".

Extract Inductive Models.message => "Models.message" [ "(fun (event_type, direction, time_ns, order) -> ({ Models.event_type = event_type; direction = direction; time_ns = time_ns; order = order } : Models.message))" ].
Extract Inlined Constant Models.event_type_val => "(fun (r : Models.message) -> r.event_type)".
Extract Inlined Constant Models.direction => "(fun (r : Models.message) -> r.direction)".
Extract Inlined Constant Models.time_ns => "(fun (r : Models.message) -> r.time_ns)".
Extract Inlined Constant Models.order_val => "(fun (r : Models.message) -> r.order)".

Extract Inductive Models.queue_position_delta => "Models.queue_position_delta" [ "(fun (side, price, delta, start_queue_position) -> ({ Models.side = side; price = price; delta = delta; start_queue_position = start_queue_position } : Models.queue_position_delta))" ].
Extract Inlined Constant Models.delta_side => "(fun (r : Models.queue_position_delta) -> r.side)".
Extract Inlined Constant Models.delta_price => "(fun (r : Models.queue_position_delta) -> r.price)".
Extract Inlined Constant Models.delta_val => "(fun (r : Models.queue_position_delta) -> r.delta)".
Extract Inlined Constant Models.start_queue_position => "(fun (r : Models.queue_position_delta) -> r.start_queue_position)".

Extract Inlined Constant Z.add => "(+)".
Extract Inlined Constant Z.sub => "(-)".
Extract Inlined Constant Z.mul => "( * )".
Extract Inlined Constant Z.max => "Int.max".
Extract Inlined Constant Z.min => "Int.min".
Extract Inlined Constant Z.opp => "(~-)".
Extract Inlined Constant Z.eqb => "(=)".
Extract Inlined Constant Z.leb => "(<=)".
Extract Inlined Constant Z.ltb => "(<)".
Extract Inlined Constant Z.geb => "(>=)".
Extract Inlined Constant Z.gtb => "(>)".

Extract Inductive comparison => "int" [ "0" "(-1)" "1" ].
Extract Inlined Constant Z.compare => "(fun x y -> if x = y then 0 else if x < y then -1 else 1)".
Extract Inlined Constant Pos.compare => "(fun x y -> if x = y then 0 else if x < y then -1 else 1)".
Extract Inlined Constant Pos.compare_cont => "(fun c x y -> if x = y then c else if x < y then -1 else 1)".

Extract Inlined Constant MarketBook.OrderMap.find => "Models.OrderMap.find_opt".
Extract Inlined Constant MarketBook.OrderMap.add => "Models.OrderMap.add".
Extract Inlined Constant MarketBook.OrderMap.remove => "Models.OrderMap.remove".
Extract Inlined Constant MarketBook.OrderMap.empty => "Models.OrderMap.empty".
Extract Constant MarketBook.OrderMap.t "'a" => "Models.OrderMap.t".

Extract Inlined Constant MarketBook.PriceMap.find => "Models.PriceMap.find_opt".
Extract Inlined Constant MarketBook.PriceMap.add => "Models.PriceMap.add".
Extract Inlined Constant MarketBook.PriceMap.remove => "Models.PriceMap.remove".
Extract Inlined Constant MarketBook.PriceMap.empty => "Models.PriceMap.empty".
Extract Inlined Constant MarketBook.PriceMap.elements => "Models.PriceMap.bindings".
Extract Constant MarketBook.PriceMap.t "'a" => "Models.PriceMap.t".

Extract Inlined Constant rev => "List.rev".
Extract Inlined Constant app => "List.append".
Extract Inlined Constant map => "List.map".

Extract Inductive MarketBook.price_level => "Models.price_level" [ "(fun (total_volume, queue_rev) -> { Models.total_volume = total_volume; queue_rev = queue_rev })" ].
Extract Constant MarketBook.total_volume => "(fun (r : Models.price_level) -> r.total_volume)".
Extract Constant MarketBook.queue_rev => "(fun (r : Models.price_level) -> r.queue_rev)".

Extract Inductive MarketBook.t => "Models.book" [ "(fun (orders, bids, asks) -> { Models.orders = orders; bids = bids; asks = asks })" ].
Extract Constant MarketBook.orders => "(fun (r : Models.book) -> r.orders)".
Extract Constant MarketBook.bids => "(fun (r : Models.book) -> r.bids)".
Extract Constant MarketBook.asks => "(fun (r : Models.book) -> r.asks)".

Extract Constant MarketBook.empty => "Models.empty_book".

Extract Constant MarketBook.empty_queue => "Size_augmented_queue.empty0".
Extract Constant MarketBook.queue_is_empty => "Size_augmented_queue.is_empty0".
Extract Constant MarketBook.enqueue => "(fun oid pos sz q -> Size_augmented_queue.enqueue oid sz q)".
Extract Constant MarketBook.cancel_queue => "(fun oid remove_qty is_full_remove q -> let ((q', d), s) = Size_augmented_queue.cancel oid remove_qty is_full_remove q in ((q', d), s))".


Extract Inlined Constant SizeAugmentedQueue.OrderMap.find => "Int_map.find_opt".
Extract Inlined Constant SizeAugmentedQueue.OrderMap.add => "Int_map.add".
Extract Inlined Constant SizeAugmentedQueue.OrderMap.remove => "Int_map.remove".
Extract Inlined Constant SizeAugmentedQueue.OrderMap.empty => "Int_map.empty".
Extract Constant SizeAugmentedQueue.seq_map => "int Int_map.t".

Set Extraction Output Directory ".".
Extraction "size_augmented_queue.ml" SizeAugmentedQueue.empty SizeAugmentedQueue.is_empty SizeAugmentedQueue.enqueue SizeAugmentedQueue.cancel SizeAugmentedQueue.get_position SizeAugmentedQueue.queue_rev_list.
Extraction "market_book_extracted.ml" empty get_next_queue_position process_message process_initial_order get_top_n_levels.
Extraction "provenance_extracted.ml" Provenance.create_initial_chain Provenance.append_record.
