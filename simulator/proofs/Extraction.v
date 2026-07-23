Require Coq.extraction.Extraction.
Require Coq.extraction.ExtrOcamlBasic.
Require Coq.extraction.ExtrOcamlZInt.

Require Import Models.

Extraction Language OCaml.
Extract Inductive Z => "int64" [ "0L" "Int64.succ" ] "Int64.pred".

Extraction "extracted_models.ml" Models.
