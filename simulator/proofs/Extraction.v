From Coq Require Export Extraction.
From Coq Require Export ExtrOcamlBasic.
From Coq Require Export ExtrOcamlZInt.
From Coq Require Export ExtrOcamlNatInt.

Require Import proofs.Models.
Require Import proofs.MachineInt.
Require Import proofs.SizeAugmentedQueue.
Require Import proofs.ListBook.
Require Import proofs.TreeBook.
Require Import proofs.TotalEngine.
Require Import proofs.Provenance.
Require Import proofs.AlgoBook.
Require Import proofs.CausalScheduler.
Require Import proofs.CausalReplay.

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

Extract Inlined Constant MachineInt.max_int => "Stdlib.max_int".
Extract Inlined Constant MachineInt.min_int => "Stdlib.min_int".

Extract Inductive comparison => "int" [ "0" "(-1)" "1" ].
Extract Inlined Constant Z.compare => "(fun x y -> if x = y then 0 else if x < y then -1 else 1)".
Extract Inlined Constant Pos.compare => "(fun x y -> if x = y then 0 else if x < y then -1 else 1)".
Extract Inlined Constant Pos.compare_cont => "(fun c x y -> if x = y then c else if x < y then -1 else 1)".

Extract Inlined Constant ListBook.OrderMap.find => "Models.OrderMap.find_opt".
Extract Inlined Constant ListBook.OrderMap.add => "Models.OrderMap.add".
Extract Inlined Constant ListBook.OrderMap.remove => "Models.OrderMap.remove".
Extract Inlined Constant ListBook.OrderMap.empty => "Models.OrderMap.empty".
Extract Constant ListBook.OrderMap.t "'a" => "Models.OrderMap.t".

Extract Inlined Constant ListBook.PriceMap.find => "Models.PriceMap.find_opt".
Extract Inlined Constant ListBook.PriceMap.add => "Models.PriceMap.add".
Extract Inlined Constant ListBook.PriceMap.remove => "Models.PriceMap.remove".
Extract Inlined Constant ListBook.PriceMap.empty => "Models.PriceMap.empty".
Extract Inlined Constant ListBook.PriceMap.elements => "Models.PriceMap.bindings".
Extract Constant ListBook.PriceMap.t "'a" => "Models.PriceMap.t".

Extract Inlined Constant rev => "List.rev".
Extract Inlined Constant app => "List.append".
Extract Inlined Constant map => "List.map".

Extract Inlined Constant SizeAugmentedQueue.OrderMap.find => "Int_map.find_opt".
Extract Inlined Constant SizeAugmentedQueue.OrderMap.add => "Int_map.add".
Extract Inlined Constant SizeAugmentedQueue.OrderMap.remove => "Int_map.remove".
Extract Inlined Constant SizeAugmentedQueue.OrderMap.empty => "Int_map.empty".
Extract Constant SizeAugmentedQueue.seq_map => "int Int_map.t".

Set Extraction Output Directory ".".
Extraction "size_augmented_queue.ml" SizeAugmentedQueue.empty SizeAugmentedQueue.is_empty SizeAugmentedQueue.enqueue SizeAugmentedQueue.cancel SizeAugmentedQueue.get_position SizeAugmentedQueue.queue_rev_list.

(* The engine below is TreeBook.tree_process_message: the queue operations are the
   verified SizeAugmentedQueue definitions themselves, not constants swapped in at
   extraction time. The directives that follow only identify data types with the
   OCaml declarations that already exist for them (the queue types as extracted
   just above, and the book records in Models). *)
Extract Inductive SizeAugmentedQueue.tree => "Size_augmented_queue.tree0" [ "Size_augmented_queue.Leaf0" "Size_augmented_queue.Node0" ].
Extract Inductive SizeAugmentedQueue.queue_t => "Size_augmented_queue.queue_t"
  [ "(fun (q_tree, id_to_seq, next_seq) -> { Size_augmented_queue.q_tree = q_tree; id_to_seq = id_to_seq; next_seq = next_seq })" ]
  "(fun f q -> f q.Size_augmented_queue.q_tree q.Size_augmented_queue.id_to_seq q.Size_augmented_queue.next_seq)".
Extract Inlined Constant SizeAugmentedQueue.q_tree => "(fun (q : Size_augmented_queue.queue_t) -> q.q_tree)".
Extract Inlined Constant SizeAugmentedQueue.id_to_seq => "(fun (q : Size_augmented_queue.queue_t) -> q.id_to_seq)".
Extract Inlined Constant SizeAugmentedQueue.next_seq => "(fun (q : Size_augmented_queue.queue_t) -> q.next_seq)".

Extract Inductive TreeBook.tree_level => "Models.price_level"
  [ "(fun (total_volume, queue_rev) -> { Models.total_volume = total_volume; queue_rev = queue_rev })" ]
  "(fun f l -> f l.Models.total_volume l.Models.queue_rev)".
Extract Inductive TreeBook.tree_book => "Models.book"
  [ "(fun (orders, bids, asks) -> { Models.orders = orders; bids = bids; asks = asks })" ]
  "(fun f b -> f b.Models.orders b.Models.bids b.Models.asks)".
Extract Inlined Constant TreeBook.tl_volume => "(fun (r : Models.price_level) -> r.total_volume)".
Extract Inlined Constant TreeBook.tl_queue => "(fun (r : Models.price_level) -> r.queue_rev)".
Extract Inlined Constant TreeBook.tb_orders => "(fun (r : Models.book) -> r.orders)".
Extract Inlined Constant TreeBook.tb_bids => "(fun (r : Models.book) -> r.bids)".
Extract Inlined Constant TreeBook.tb_asks => "(fun (r : Models.book) -> r.asks)".

Extraction "market_book_extracted.ml" TreeBook.tree_empty TreeBook.tree_get_next_queue_position TreeBook.tree_process_message TreeBook.tree_process_initial_order TreeBook.tree_get_top_n_levels TreeBook.tree_check_valid_message TreeBook.tree_check_cheap TotalEngine.tree_safe_process_message.
Extraction "provenance_extracted.ml" Provenance.create_initial_chain Provenance.append_record.
Extraction "algo_book_extracted.ml" AlgoBook.canonical_apply_delta AlgoBook.match_execution_single AlgoBook.match_execution_level.
Extraction "causal_scheduler_extracted.ml"
  CausalScheduler.safe_add_ns
  CausalScheduler.create_sched
  CausalScheduler.schedule_feed_at
  CausalScheduler.schedule_feed_delay
  CausalScheduler.ack_feed_delivery
  CausalScheduler.schedule_action_at
  CausalScheduler.schedule_action_delay
  CausalScheduler.pop_ready_feeds
  CausalScheduler.pop_ready_actions
  CausalScheduler.next_feed_deliver_ns
  CausalScheduler.next_action_deliver_ns
  CausalScheduler.next_due
  CausalReplay.is_cancel_event
  CausalReplay.classify_action_conflict
  CausalReplay.audit_action_step
  CausalReplay.replay_step_audit
  CausalReplay.causal_market_step.
