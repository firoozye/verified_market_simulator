From Stdlib Require Export Extraction.
From Stdlib Require Export ExtrOcamlBasic.
From Stdlib Require Export ExtrOcamlZInt.
From Stdlib Require Export ExtrOcamlNatInt.

Require Import Models.
Require Import MarketBook.

Extraction Language OCaml.
Extract Inlined Constant Z.add => "(+)".
Extract Inlined Constant Z.sub => "(-)".
Extract Inlined Constant Z.mul => "( * )".
Extract Inlined Constant Z.max => "max".
Extract Inlined Constant Z.min => "min".
Extract Inlined Constant Z.opp => "(~-)".
Extract Inlined Constant Z.eqb => "(=)".
Extract Inlined Constant Z.leb => "(<=)".
Extract Inlined Constant Z.ltb => "(<)".
Extract Inlined Constant Z.geb => "(>=)".
Extract Inlined Constant Z.gtb => "(>)".
Extract Inlined Constant Z.compare => "(fun x y -> if x = y then Eq else if x < y then Lt else Gt)".
Extraction "market_book_extracted.ml" empty get_next_queue_position process_message get_top_n_levels.
