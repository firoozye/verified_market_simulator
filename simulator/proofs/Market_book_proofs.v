Require Import Market_book.

(* A valid book is one where prices in the bids are always strictly less than prices in the asks *)
(* Definition is_valid_book (b : Market_book.t) : Prop := ... *)

(* Theorem no_crossed_book : 
  forall (book : Market_book.t) (msg : Market_book.message),
  is_valid_book book -> 
  best_bid(process_message book msg) < best_ask(process_message book msg).
*)

(* Theorem volume_conservation :
  forall (book : Market_book.t) (msg : Market_book.message),
  total_volume(book) + msg.volume = total_volume(process_message book msg) + executed_volume(process_message book msg).
*)

(* Theorem price_time_priority :
  forall (book : Market_book.t) (msg : Market_book.message) (executed_order : Market_book.order),
  executed(book, msg, executed_order) ->
  ~exists (better_order : Market_book.order), 
    in_book(book, better_order) /\ 
    (better_price(better_order, executed_order) \/ 
    (equal_price(better_order, executed_order) /\ older_timestamp(better_order, executed_order))).
*)
